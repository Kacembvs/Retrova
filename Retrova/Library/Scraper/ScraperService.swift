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
    /// Jeu en cours, pour la fenêtre de progression (jaquette, informations et leur source)
    @Published var current: ScrapeEvent?
    /// Jeux déjà passés (le plus récent en premier)
    @Published private(set) var history: [ScrapeLine] = []
    /// Fenêtre de progression affichée (sinon, seulement la pastille en haut de l'écran)
    @Published var showPanel = false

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
        showPanel = true
        history = []
        current = nil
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
        GameMetadataStore.shared.flush()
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

    /// Sources dans l'ordre choisi : la principale d'abord, puis les autres (si « Compléter » est activé)
    static var sourceOrder: [String] {
        let all = ["ScreenScraper", "TheGamesDB", "IGDB", "libretro"]
        let primary = ScraperSettings.string(ScraperSettings.primarySource)
        let first = all.contains(primary) ? primary : "ScreenScraper"
        guard ScraperSettings.bool(ScraperSettings.completeWithOthers, true) else { return [first] }
        return [first] + all.filter { $0 != first }
    }

    private func ready(_ source: String) -> Bool {
        switch source {
        case "ScreenScraper": return ScraperSettings.bool(ScraperSettings.screenScraperEnabled, true) && !ScraperSettings.devID.isEmpty
        case "TheGamesDB": return gamesDBReady
        case "IGDB": return igdbReady
        case "libretro": return ScraperSettings.bool(KeylessSettings.libretroEnabled, true)
        default: return false
        }
    }

    /// Une source répond pour un jeu (nil si rien) ; ScreenScraper réessaie en cas d'erreur passagère
    private func ask(_ source: String, _ game: Game, retries: Int) async -> (result: ScrapeResult?, stop: Bool) {
        switch source {
        case "ScreenScraper":
            let ss = ScreenScraperSource(user: ScraperSettings.string(ScraperSettings.screenScraperUser),
                                         password: Keychain.get(ScraperSettings.screenScraperPasswordAccount),
                                         devID: ScraperSettings.devID, devPassword: ScraperSettings.devPassword)
            var attempt = 0
            while attempt <= retries {
                attempt += 1
                do { return (try await ss.scrape(game), false) } catch let error as ScraperError {
                    switch error {
                    case .busy, .network:
                        if case .network(let text) = error { lastProblem = text }
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        continue
                    case .notFound: return (nil, false)
                    case .missingDeveloperKeys: return (nil, true)
                    case .badLogin, .closed, .quotaReached:
                        lastProblem = error.message
                        return (nil, true)
                    }
                } catch { return (nil, false) }
            }
            return (nil, false)
        case "TheGamesDB":
            do { return (try await TheGamesDBSource.shared.scrape(game, apiKey: ScraperSettings.gamesDBKey), false) } catch let error as ScraperError {
                if case .network(let text) = error { lastProblem = text }
                return (nil, false)
            } catch { return (nil, false) }
        case "IGDB":
            do {
                return (try await IGDBSource.shared.scrape(game, clientID: ScraperSettings.string(ScraperSettings.igdbClientID),
                                                           secret: Keychain.get(ScraperSettings.igdbSecretAccount)), false)
            } catch let error as ScraperError {
                if case .network(let text) = error { lastProblem = text }
                return (nil, false)
            } catch { return (nil, false) }
        case "libretro":
            return ((try? await LibretroSource.shared.scrape(game)), false)
        default:
            return (nil, false)
        }
    }

    /// Renvoie true quand il faut tout arrêter (aucune source utilisable)
    private func scrapeOne(_ game: Game, overwrite: Bool) async -> Bool {
        HangDetector.mark("Scraper : \(game.title) · début")
        var merged: GameMetadata?
        var media: [ScrapedMedia] = []
        var asked: [String] = []
        var down: Set<String> = []
        let retries = Int(ScraperSettings.double(ScraperSettings.retries, 3))
        current = ScrapeEvent(game: game, metadata: nil, step: "Recherche…", found: false)

        func complete() -> Bool {
            guard let meta = merged else { return false }
            return meta.summary != nil && meta.genre != nil && meta.developer != nil && meta.releaseDate != nil
                && media.contains(where: { $0.kind == .cover })
        }

        func absorb(_ result: ScrapeResult, from source: String) {
            var fresh = result.metadata
            fresh.stamp(source)
            if merged == nil { merged = fresh } else { merged?.fill(from: fresh) }
            for var item in result.media where !media.contains(where: { $0.kind == item.kind }) {
                item.source = source
                media.append(item)
            }
            if let remaining = result.remainingToday { remainingToday = remaining }
        }

        // La source principale, puis les suivantes tant qu'il manque quelque chose
        for source in Self.sourceOrder where ready(source) {
            if merged != nil, complete() { break }
            HangDetector.mark("Scraper : \(game.title) · \(source)")
            current?.step = "Interrogation de \(source)…"
            asked.append(source)
            let answer = await ask(source, game, retries: retries)
            if answer.stop { down.insert(source) }
            if let result = answer.result {
                absorb(result, from: source)
                current?.metadata = merged
            }
        }

        // Wikipédia : le résumé, s'il manque encore
        if merged?.summary == nil, ScraperSettings.bool(KeylessSettings.wikipediaEnabled, true), ScraperSettings.Content.descriptions.isOn {
            current?.step = "Interrogation de Wikipédia…"
            asked.append("Wikipédia")
            if let found = await WikipediaSource().summary(for: game, languages: ScraperSettings.languages) {
                var wiki = GameMetadata(sources: ["Wikipédia"])
                wiki.summary = found.text
                wiki.summarySource = "Wikipédia"
                absorb(ScrapeResult(metadata: wiki, media: [], remainingToday: nil), from: "Wikipédia")
            }
        }

        let stopAll = asked.isEmpty || (!down.isEmpty && Set(asked).subtracting(down).isEmpty && asked.count == down.count)
        let skipped = Self.sourceOrder.compactMap { ScraperDiagnostics.skipReason($0) }
        guard var fresh = merged else {
            if asked.isEmpty {
                // Dire précisément pourquoi aucune source n'a été interrogée
                let reasons = skipped.isEmpty ? "Aucune source active" : skipped.joined(separator: " · ")
                current?.step = "Aucune source utilisable : " + reasons
                lastProblem = reasons
            } else {
                current?.step = "Introuvable (\(asked.joined(separator: ", ")))" + (lastProblem.map { " — \($0)" } ?? "")
            }
            ScraperLog.write("JEU « \(game.title) » : rien trouvé — interrogées : \(asked.joined(separator: ", "))"
                             + (skipped.isEmpty ? "" : " — sautées : " + skipped.joined(separator: " · ")))
            record(game, nil, found: false)
            return stopAll
        }
        ScraperLog.write("JEU « \(game.title) » : trouvé — " + Set((merged?.origins ?? [:]).values).sorted().joined(separator: ", "))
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
        current?.step = "Téléchargement des images…"
        // Rangement d'ES-DE : downloaded_media/<système>/<type>/<nom du jeu>.<extension>
        let folder = ESDE.mediaFolder(game.console)
        let stem = GameMetadataStore.shared.stem(game)
        var origins = meta.origins ?? [:]
        for item in media where ScraperSettings.wants(item.kind) {
            if !overwrite, existing?.file(item.kind) != nil { continue }
            let ext = item.fileExtension.lowercased()
            let relative = ESDE.folder(item.kind) + "/" + stem + "." + ext
            let destination = folder.appendingPathComponent(relative)
            try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if await Self.download(item.url, to: destination) {
                // Une seule version par type : l'ancienne jaquette en .jpg part si la nouvelle est en .png
                for other in ESDE.existingFiles(item.kind, stem: stem, console: game.console)
                where other.lastPathComponent != destination.lastPathComponent {
                    try? FileManager.default.removeItem(at: other)
                }
                meta.setFile(item.kind, relative)
                origins[item.kind.rawValue] = item.source
            }
        }
        meta.origins = origins
        meta.updated = Date()
        GameMetadataStore.shared.save(meta, for: game)
        if meta.cover != nil { await CoverLoader.shared.forget(game) }
        found += 1
        current?.metadata = meta
        current?.step = "Trouvé"
        current?.found = true
        record(game, meta, found: true)
        return stopAll
    }

    /// Ligne de l'historique de la fenêtre de progression
    private func record(_ game: Game, _ meta: GameMetadata?, found: Bool) {
        let sources = meta.map { Set(($0.origins ?? [:]).values).sorted() } ?? []
        history.insert(ScrapeLine(title: game.title, found: found, sources: sources), at: 0)
        if history.count > 40 { history.removeLast() }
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

/// Jeu en cours dans la fenêtre de progression
struct ScrapeEvent {
    let game: Game
    var metadata: GameMetadata?
    var step: String
    var found: Bool
}

/// Jeu déjà passé : trouvé ou non, et par quelles sources
struct ScrapeLine: Identifiable {
    let id = UUID()
    let title: String
    let found: Bool
    let sources: [String]
}
