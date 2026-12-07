import SwiftUI

/// Scraping en arrière-plan : un jeu à la fois (ScreenScraper n'autorise qu'un fil sans compte), ScreenScraper
/// d'abord puis IGDB pour compléter, images libretro en dernier recours (déjà gérées par CoverLoader).
/// Une fiche modifiée à la main n'est jamais écrasée.
@MainActor
final class ScraperService: ObservableObject {
    static let shared = ScraperService()

    @Published private(set) var running = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var found = 0
    @Published private(set) var currentTitle: String?
    /// Dernier problème rencontré (compte refusé, quota…), affiché dans Réglages › Scraper
    @Published private(set) var lastProblem: String?
    @Published private(set) var lastRunSummary: String?

    private var task: Task<Void, Never>?

    var progressText: String? {
        guard running else { return nil }
        return "Scraper : \(done) / \(total)" + (currentTitle.map { " · \($0)" } ?? "")
    }

    /// Scrape une liste de jeux (toute la bibliothèque, une console, ou un seul jeu)
    func scrape(_ games: [Game], force: Bool = false) {
        guard !running else { return }
        let store = GameMetadataStore.shared
        let onlyMissing = ScraperSettings.bool(ScraperSettings.onlyMissing, true)
        let list = games.filter { game in
            if let meta = store.metadata(for: game), meta.userEdited { return false }
            return force || !onlyMissing || !store.hasMetadata(game)
        }
        guard !list.isEmpty else {
            lastRunSummary = "Rien à faire : toutes les fiches sont déjà là"
            return
        }
        running = true
        done = 0
        found = 0
        total = list.count
        lastProblem = nil
        lastRunSummary = nil
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task { [weak self] in
            for game in list {
                guard let self, !Task.isCancelled else { break }
                self.currentTitle = game.title
                let stop = await self.scrapeOne(game)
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

    /// Renvoie true quand il faut tout arrêter (identifiants refusés, quota atteint)
    private func scrapeOne(_ game: Game) async -> Bool {
        let languages = ScraperSettings.languages
        let wantImages = ScraperSettings.bool(ScraperSettings.images, true)
        let wantScreenshot = ScraperSettings.bool(ScraperSettings.screenshots, true)
        let wantVideo = ScraperSettings.bool(ScraperSettings.videos, false)
        var merged: GameMetadata?
        var media: [ScrapedMedia] = []
        var stopAll = false

        if ScraperSettings.bool(ScraperSettings.screenScraperEnabled, true) {
            let source = ScreenScraperSource(user: ScraperSettings.string(ScraperSettings.screenScraperUser),
                                             password: Keychain.get(ScraperSettings.screenScraperPasswordAccount),
                                             devID: ScraperSettings.devID, devPassword: ScraperSettings.devPassword,
                                             languages: languages, wantScreenshot: wantScreenshot, wantVideo: wantVideo)
            var attempt = 0
            while attempt < 3 {
                attempt += 1
                do {
                    let result = try await source.scrape(game)
                    merged = result.metadata
                    media = result.media
                    break
                } catch let error as ScraperError {
                    switch error {
                    case .busy:
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        continue
                    case .notFound:
                        break
                    case .missingDeveloperKeys, .badLogin, .closed, .quotaReached:
                        // ScreenScraper indisponible pour la suite : IGDB peut encore servir
                        lastProblem = error.message
                        if !igdbReady { stopAll = true }
                    case .network(let text):
                        lastProblem = text
                    }
                    break
                } catch {
                    lastProblem = "Erreur ScreenScraper"
                    break
                }
            }
        }

        // IGDB : complète ce qui manque (ou prend le relais si ScreenScraper n'a rien)
        if igdbReady, merged == nil || merged?.summary == nil || !media.contains(where: { $0.kind == .cover }) {
            if let result = try? await IGDBSource.shared.scrape(game, clientID: ScraperSettings.string(ScraperSettings.igdbClientID),
                                                               secret: Keychain.get(ScraperSettings.igdbSecretAccount),
                                                               wantScreenshot: wantScreenshot) {
                if merged == nil { merged = result.metadata } else { merged?.fill(from: result.metadata) }
                for item in result.media where !media.contains(where: { $0.kind == item.kind }) { media.append(item) }
            }
        }

        guard var meta = merged else { return stopAll }
        if wantImages || wantVideo {
            let folder = GameMetadataStore.folder(for: game.console)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let base = GameMetadataStore.baseName(for: game)
            for item in media {
                if item.kind == .video ? !wantVideo : !wantImages { continue }
                let name = "\(base)-\(item.kind.rawValue).\(item.fileExtension)"
                if await Self.download(item.url, to: folder.appendingPathComponent(name)) {
                    switch item.kind {
                    case .cover: meta.cover = name
                    case .screenshot: meta.screenshot = name
                    case .logo: meta.logo = name
                    case .video: meta.video = name
                    }
                }
            }
        }
        meta.updated = Date()
        GameMetadataStore.shared.save(meta, for: game)
        if meta.cover != nil { await CoverLoader.shared.forget(game) }
        found += 1
        return stopAll
    }

    private var igdbReady: Bool {
        ScraperSettings.bool(ScraperSettings.igdbEnabled, true)
            && !ScraperSettings.string(ScraperSettings.igdbClientID).isEmpty
            && !Keychain.get(ScraperSettings.igdbSecretAccount).isEmpty
    }

    private static func download(_ url: URL, to destination: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        guard let (temp, response) = try? await URLSession.shared.download(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        try? FileManager.default.removeItem(at: destination)
        return (try? FileManager.default.moveItem(at: temp, to: destination)) != nil
    }
}
