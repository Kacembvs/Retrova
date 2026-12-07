import SwiftUI

/// Scraping en arrière-plan, sur le modèle d'ES-DE : un jeu à la fois (ScreenScraper n'autorise qu'un fil sans
/// compte), ScreenScraper d'abord, puis TheGamesDB et IGDB pour compléter ; jaquettes libretro en dernier recours
/// (CoverLoader). Une fiche modifiée à la main n'est jamais écrasée ; sans « Écraser », seuls les manques sont
/// complétés.
@MainActor
final class ScraperService: ObservableObject {
    static let shared = ScraperService()

    /// Jeux à scraper (« SCRAPE THESE GAMES » d'ES-DE)
    enum Filter: String, CaseIterable {
        case all, favorites, noMetadata, noVideo, noImage
        var title: String {
            switch self {
            case .all: return "Tous les jeux"
            case .favorites: return "Jeux favoris"
            case .noMetadata: return "Sans fiche"
            case .noVideo: return "Sans vidéo"
            case .noImage: return "Sans jaquette"
            }
        }
        static var current: Filter { Filter(rawValue: ScraperSettings.string(ScraperSettings.filter)) ?? .noMetadata }
    }

    @Published private(set) var running = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var found = 0
    @Published private(set) var currentTitle: String?
    @Published private(set) var lastProblem: String?
    @Published private(set) var lastRunSummary: String?
    /// Demandes ScreenScraper restantes aujourd'hui (si connu)
    @Published private(set) var remainingToday: Int?

    private var task: Task<Void, Never>?

    var progressText: String? {
        guard running else { return nil }
        return "Scraper : \(done) / \(total)" + (currentTitle.map { " · \($0)" } ?? "")
    }

    /// Jeux retenus par le filtre. Les fiches ne sont lues que si le filtre en a besoin (sans vidéo, sans jaquette,
    /// ou au lancement pour écarter celles modifiées à la main) : l'ouverture des réglages reste immédiate
    func selection(from games: [Game], filter: Filter = .current, force: Bool = false, skipEdited: Bool = false) -> [Game] {
        let store = GameMetadataStore.shared
        let stats = GameStatsStore.shared
        return games.filter { game in
            if skipEdited, store.hasMetadata(game), store.metadata(for: game)?.userEdited == true { return false }
            if force { return true }
            switch filter {
            case .all: return true
            case .favorites: return stats.stat(game).favorite
            case .noMetadata: return !store.hasMetadata(game)
            case .noVideo: return !store.hasMetadata(game) || store.metadata(for: game)?.video == nil
            case .noImage: return !store.hasMetadata(game) || store.metadata(for: game)?.cover == nil
            }
        }
    }

    /// Scrape une liste de jeux (toute la bibliothèque, une console, ou un seul jeu avec `force`)
    func scrape(_ games: [Game], force: Bool = false) {
        guard !running else { return }
        let list = selection(from: games, force: force, skipEdited: true)
        guard !list.isEmpty else {
            lastRunSummary = "Aucun jeu ne correspond au filtre « \(Filter.current.title) »"
            return
        }
        running = true
        done = 0
        found = 0
        total = list.count
        lastProblem = nil
        lastRunSummary = nil
        UIApplication.shared.isIdleTimerDisabled = true
        let overwrite = force || ScraperSettings.bool(ScraperSettings.overwrite, false)
        task = Task { [weak self] in
            for game in list {
                guard let self, !Task.isCancelled else { break }
                self.currentTitle = game.title
                let stop = await self.scrapeOne(game, overwrite: overwrite)
                self.done += 1
                if stop { break }
            }
            self?.finish()
        }
    }

    func cancel() {
        task?.cancel()
        finish()
    }

    private func finish() {
        guard running else { return }
        running = false
        currentTitle = nil
        UIApplication.shared.isIdleTimerDisabled = false
        lastRunSummary = "\(found) fiche\(found > 1 ? "s" : "") trouvée\(found > 1 ? "s" : "") sur \(done) jeu\(done > 1 ? "x" : "")"
    }

    private var gamesDBReady: Bool {
        ScraperSettings.bool(ScraperSettings.gamesDBEnabled, true) && !ScraperSettings.gamesDBKey.isEmpty
    }

    private var igdbReady: Bool {
        ScraperSettings.bool(ScraperSettings.igdbEnabled, true)
            && !ScraperSettings.string(ScraperSettings.igdbClientID).isEmpty
            && !Keychain.get(ScraperSettings.igdbSecretAccount).isEmpty
    }

    /// Renvoie true quand il faut tout arrêter (aucune source utilisable)
    private func scrapeOne(_ game: Game, overwrite: Bool) async -> Bool {
        HangDetector.mark("Scraper : \(game.title) · début")
        var merged: GameMetadata?
        var media: [ScrapedMedia] = []
        var screenScraperDown = false
        let retries = Int(ScraperSettings.double(ScraperSettings.retries, 3))

        func absorb(_ result: ScrapeResult) {
            if merged == nil { merged = result.metadata } else { merged?.fill(from: result.metadata) }
            for item in result.media where !media.contains(where: { $0.kind == item.kind }) { media.append(item) }
            if let remaining = result.remainingToday { remainingToday = remaining }
        }

        if ScraperSettings.bool(ScraperSettings.screenScraperEnabled, true), !ScraperSettings.devID.isEmpty {
            let source = ScreenScraperSource(user: ScraperSettings.string(ScraperSettings.screenScraperUser),
                                             password: Keychain.get(ScraperSettings.screenScraperPasswordAccount),
                                             devID: ScraperSettings.devID, devPassword: ScraperSettings.devPassword)
            var attempt = 0
            retry: while attempt <= retries {
                attempt += 1
                do {
                    absorb(try await source.scrape(game))
                    break retry
                } catch let error as ScraperError {
                    switch error {
                    case .busy, .network:
                        // Nouvel essai après une pause (« AUTOMATIC RETRIES ON ERROR » d'ES-DE)
                        if case .network(let text) = error { lastProblem = text }
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        continue retry
                    case .notFound:
                        break retry
                    case .missingDeveloperKeys:
                        // Pas encore de clés développeur : ScreenScraper est sauté sans bruit, les autres sources travaillent
                        screenScraperDown = true
                        break retry
                    case .badLogin, .closed, .quotaReached:
                        lastProblem = error.message
                        screenScraperDown = true
                        break retry
                    }
                } catch {
                    break retry
                }
            }
        }

        let needsMore = merged == nil || merged?.summary == nil || !media.contains(where: { $0.kind == .cover })
        HangDetector.mark("Scraper : \(game.title) · TheGamesDB / IGDB")
        if needsMore, gamesDBReady, let result = try? await TheGamesDBSource.shared.scrape(game, apiKey: ScraperSettings.gamesDBKey) {
            absorb(result)
        }
        let stillMore = merged == nil || merged?.summary == nil || !media.contains(where: { $0.kind == .cover })
        if stillMore, igdbReady,
           let result = try? await IGDBSource.shared.scrape(game, clientID: ScraperSettings.string(ScraperSettings.igdbClientID),
                                                           secret: Keychain.get(ScraperSettings.igdbSecretAccount)) {
            absorb(result)
        }

        // Sources sans clé : libretro (images et informations), puis Wikipédia pour le résumé
        let keylessLibretro = ScraperSettings.bool(KeylessSettings.libretroEnabled, true)
        let keylessWikipedia = ScraperSettings.bool(KeylessSettings.wikipediaEnabled, true)
        let missingInfo = merged == nil || merged?.developer == nil || merged?.genre == nil
            || !media.contains(where: { $0.kind == .cover }) || !media.contains(where: { $0.kind == .screenshot })
        HangDetector.mark("Scraper : \(game.title) · libretro / Wikipédia")
        if missingInfo, keylessLibretro, let result = try? await LibretroSource.shared.scrape(game) {
            absorb(result)
        }
        if merged?.summary == nil, keylessWikipedia, ScraperSettings.Content.descriptions.isOn,
           let found = await WikipediaSource().summary(for: game, languages: ScraperSettings.languages) {
            var wiki = GameMetadata(sources: ["Wikipédia"])
            wiki.summary = found.text
            wiki.summarySource = "Wikipédia"
            absorb(ScrapeResult(metadata: wiki, media: [], remainingToday: nil))
        }

        // ScreenScraper hors service et aucune autre source : inutile de continuer
        let stopAll = screenScraperDown && !gamesDBReady && !igdbReady && !keylessLibretro && !keylessWikipedia
        guard var fresh = merged else { return stopAll }
        Self.keepWantedFields(&fresh)

        // Sans « Écraser » : la fiche existante garde ses valeurs, la nouvelle ne fait que compléter
        let existing = GameMetadataStore.shared.metadata(for: game)
        var meta: GameMetadata
        if let existing, !overwrite {
            meta = existing
            meta.fill(from: fresh)
        } else {
            meta = fresh
        }

        HangDetector.mark("Scraper : \(game.title) · images et enregistrement")
        let folder = GameMetadataStore.folder(for: game.console)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = GameMetadataStore.baseName(for: game)
        for item in media where ScraperSettings.wants(item.kind) {
            if !overwrite, existing?.file(item.kind) != nil { continue }
            let name = "\(base)-\(item.kind.rawValue).\(item.fileExtension)"
            if await Self.download(item.url, to: folder.appendingPathComponent(name)) {
                meta.setFile(item.kind, name)
            }
        }
        meta.updated = Date()
        GameMetadataStore.shared.save(meta, for: game)
        if meta.cover != nil { await CoverLoader.shared.forget(game) }
        found += 1
        return stopAll
    }

    /// Retire les informations que le joueur n'a pas demandées (« CONTENT SETTINGS »)
    private static func keepWantedFields(_ meta: inout GameMetadata) {
        typealias C = ScraperSettings.Content
        if !C.names.isOn { meta.title = nil }
        if !C.ratings.isOn { meta.rating = nil }
        if !C.descriptions.isOn { meta.summary = nil }
        if !C.releaseDates.isOn { meta.releaseDate = nil }
        if !C.developers.isOn { meta.developer = nil }
        if !C.publishers.isOn { meta.publisher = nil }
        if !C.genres.isOn { meta.genre = nil }
        if !C.players.isOn { meta.players = nil }
    }

    private static func download(_ url: URL, to destination: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.timeoutInterval = 90
        guard let (temp, response) = try? await URLSession.shared.download(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        try? FileManager.default.removeItem(at: destination)
        return (try? FileManager.default.moveItem(at: temp, to: destination)) != nil
    }
}
