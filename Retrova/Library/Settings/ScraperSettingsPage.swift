import SwiftUI

/// Réglages › Scraper : sources (ScreenScraper, IGDB, jaquettes libretro), comptes, contenu récupéré, lancement et
/// progression. Comme ES-DE : ScreenScraper marche sans compte (limité) ou avec le compte du joueur (plus de jeux
/// par jour).
struct ScraperSettingsPage: View {
    @EnvironmentObject private var library: GameLibrary
    @ObservedObject private var scraper = ScraperService.shared
    @ObservedObject private var store = GameMetadataStore.shared
    @AppStorage(ScraperSettings.screenScraperEnabled) private var ssEnabled = true
    @AppStorage(ScraperSettings.screenScraperUser) private var ssUser = ""
    @AppStorage(ScraperSettings.screenScraperDevID) private var devID = ""
    @AppStorage(ScraperSettings.igdbEnabled) private var igdbEnabled = true
    @AppStorage(ScraperSettings.igdbClientID) private var igdbClientID = ""
    @AppStorage(ScraperSettings.images) private var images = true
    @AppStorage(ScraperSettings.screenshots) private var screenshots = true
    @AppStorage(ScraperSettings.videos) private var videos = false
    @AppStorage(ScraperSettings.language) private var language = "fr"
    @AppStorage(ScraperSettings.onlyMissing) private var onlyMissing = true
    @State private var ssPassword = Keychain.get(ScraperSettings.screenScraperPasswordAccount)
    @State private var devPassword = Keychain.get(ScraperSettings.screenScraperDevPasswordAccount)
    @State private var igdbSecret = Keychain.get(ScraperSettings.igdbSecretAccount)
    @State private var confirmErase = false

    var body: some View {
        SettingsPage(title: "Scraper", sections: sections)
            .confirmationDialog("Effacer toutes les fiches et leurs images ?", isPresented: $confirmErase, titleVisibility: .visible) {
                Button("Effacer les fiches", role: .destructive) { store.removeAll() }
            }
    }

    private func keychainBinding(_ value: Binding<String>, account: String) -> Binding<String> {
        Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; Keychain.set($0, for: account) })
    }

    private var consolesWithGames: [Console] { library.consolesWithGames }

    private var sections: [SettingSection] {
        var run: [SettingItem] = []
        if scraper.running {
            run.append(SettingItem(id: "progress", title: "En cours : \(scraper.done) / \(scraper.total)",
                                   subtitle: scraper.currentTitle, icon: "arrow.triangle.2.circlepath",
                                   kind: .info("\(scraper.found) trouvée\(scraper.found > 1 ? "s" : "")")))
            run.append(SettingItem(id: "stop", title: "Arrêter", icon: "stop.circle", kind: .destructive { scraper.cancel() }))
        } else {
            run.append(SettingItem(id: "all", title: "Scraper toute la bibliothèque", subtitle: "\(library.games.count) jeux",
                                   icon: "square.and.arrow.down.on.square", kind: .run { scraper.scrape(library.games) }))
        }
        run.append(SettingItem(id: "onlyMissing", title: "Seulement les jeux sans fiche", icon: "line.3.horizontal.decrease.circle",
                               kind: .toggle($onlyMissing)))
        if let summary = scraper.lastRunSummary {
            run.append(SettingItem(id: "summary", title: "Dernier passage", subtitle: summary, icon: "checkmark.circle", kind: .info("")))
        }
        if let problem = scraper.lastProblem {
            run.append(SettingItem(id: "problem", title: "À vérifier", subtitle: problem, icon: "exclamationmark.triangle",
                                   tint: DS.Palette.warning, kind: .info("")))
        }

        let consoles = consolesWithGames.map { console -> SettingItem in
            let games = library.games(for: console)
            let withSheet = games.filter { store.hasMetadata($0) }.count
            return SettingItem(id: "console-" + console.rawValue, title: console.name,
                               subtitle: "\(withSheet) / \(games.count) fiches", icon: console.symbol,
                               tint: console.primaryColor, art: console, enabled: !scraper.running,
                               kind: .run { scraper.scrape(games) })
        }

        return [
            SettingSection(id: "run", footer: "Les fiches (résumé, date, genre, joueurs, développeur, éditeur, note) et les images vont dans Fichiers › Rétrova › Fiches : elles restent hors ligne. Une fiche modifiée à la main n'est jamais écrasée.", items: run),
            SettingSection(id: "consoles", title: "Scraper une console", items: consoles),
            SettingSection(id: "screenscraper", title: "ScreenScraper",
                           footer: "Sans compte : quelques jeux par jour et un seul à la fois. Avec ton compte screenscraper.fr (pseudo ou e-mail et mot de passe) : beaucoup plus de jeux par jour. Le mot de passe est rangé dans le trousseau de l'iPhone.",
                           items: [
                SettingItem(id: "ssEnabled", title: "Utiliser ScreenScraper", icon: "server.rack", kind: .toggle($ssEnabled)),
                SettingItem(id: "ssUser", title: "Pseudo ou e-mail", icon: "person", enabled: ssEnabled,
                            kind: .text($ssUser, placeholder: "Facultatif", secure: false)),
                SettingItem(id: "ssPassword", title: "Mot de passe", icon: "key", enabled: ssEnabled,
                            kind: .text(keychainBinding($ssPassword, account: ScraperSettings.screenScraperPasswordAccount),
                                        placeholder: "Facultatif", secure: true))
            ]),
            SettingSection(id: "igdb", title: "IGDB (deuxième source)",
                           footer: "Complète ce que ScreenScraper n'a pas. Il faut une application Twitch gratuite (dev.twitch.tv › Console › Applications) : copie ici son Client ID et son secret.",
                           items: [
                SettingItem(id: "igdbEnabled", title: "Utiliser IGDB", icon: "globe", kind: .toggle($igdbEnabled)),
                SettingItem(id: "igdbClient", title: "Client ID", icon: "person.badge.key", enabled: igdbEnabled,
                            kind: .text($igdbClientID, placeholder: "Twitch", secure: false)),
                SettingItem(id: "igdbSecret", title: "Secret", icon: "key", enabled: igdbEnabled,
                            kind: .text(keychainBinding($igdbSecret, account: ScraperSettings.igdbSecretAccount),
                                        placeholder: "Twitch", secure: true))
            ]),
            SettingSection(id: "libretro", title: "Jaquettes libretro (troisième source)",
                           footer: "Toujours active, sans compte : quand aucune source n'a de jaquette, Rétrova la cherche dans la base libretro-thumbnails.",
                           items: [
                SettingItem(id: "libretro", title: "Jaquettes libretro", icon: "photo.on.rectangle", kind: .info("Active"))
            ]),
            SettingSection(id: "content", title: "Contenu récupéré", footer: "Vidéos : environ 5 à 10 Mo par jeu.", items: [
                SettingItem(id: "images", title: "Jaquettes et logos", icon: "photo", kind: .toggle($images)),
                SettingItem(id: "screenshots", title: "Captures d'écran", icon: "camera", enabled: images, kind: .toggle($screenshots)),
                SettingItem(id: "videos", title: "Vidéos", icon: "film", kind: .toggle($videos)),
                SettingItem(id: "language", title: "Langue des textes", icon: "character.bubble", kind: .choice([
                    SettingOption(value: "fr", label: "Français puis anglais"),
                    SettingOption(value: "en", label: "Anglais puis français")
                ], $language))
            ]),
            SettingSection(id: "advanced", title: "Avancé",
                           footer: "Identifiants développeur de Rétrova chez ScreenScraper (demandés sur leur forum). Sans eux, ScreenScraper ne répond pas ; IGDB et libretro restent utilisables.",
                           items: [
                SettingItem(id: "devID", title: "Identifiant développeur", icon: "hammer", kind: .text($devID, placeholder: "devid", secure: false)),
                SettingItem(id: "devPassword", title: "Mot de passe développeur", icon: "key",
                            kind: .text(keychainBinding($devPassword, account: ScraperSettings.screenScraperDevPasswordAccount),
                                        placeholder: "devpassword", secure: true)),
                SettingItem(id: "erase", title: "Effacer toutes les fiches", icon: "trash", kind: .destructive { confirmErase = true })
            ])
        ]
    }
}
