import SwiftUI

/// Réglages › Scraper, organisés comme le menu scraper d'ES-DE : sources et comptes, jeux à scraper, région et
/// langue, contenu à récupérer, autres réglages, puis lancement (toute la bibliothèque ou une console).
struct ScraperSettingsPage: View {
    @EnvironmentObject private var library: GameLibrary
    @ObservedObject private var scraper = ScraperService.shared
    @ObservedObject private var store = GameMetadataStore.shared
    @AppStorage(KeylessSettings.libretroEnabled) private var libretroEnabled = true
    @AppStorage(KeylessSettings.wikipediaEnabled) private var wikipediaEnabled = true
    @AppStorage(ScraperSettings.screenScraperEnabled) private var ssEnabled = true
    @AppStorage(ScraperSettings.screenScraperUser) private var ssUser = ""
    @AppStorage(ScraperSettings.screenScraperDevID) private var devID = ""
    @AppStorage(ScraperSettings.gamesDBEnabled) private var gamesDBEnabled = true
    @AppStorage(ScraperSettings.igdbEnabled) private var igdbEnabled = true
    @AppStorage(ScraperSettings.igdbClientID) private var igdbClientID = ""
    @AppStorage(ScraperSettings.filter) private var filter = ScraperService.Filter.noMetadata.rawValue
    @AppStorage(ScraperSettings.overwrite) private var overwrite = false
    @AppStorage(ScraperSettings.primarySource) private var primarySource = "ScreenScraper"
    @AppStorage(ScraperSettings.completeWithOthers) private var completeWithOthers = true
    @AppStorage(ScraperSettings.region) private var region = "eu"
    @AppStorage(ScraperSettings.regionFallback) private var regionFallback = true
    @AppStorage(ScraperSettings.language) private var language = "fr"
    @AppStorage(ScraperSettings.hashSearch) private var hashSearch = true
    @AppStorage(ScraperSettings.hashMaxSize) private var hashMaxSize = 160.0
    @AppStorage(ScraperSettings.convertUnderscores) private var convertUnderscores = true
    @AppStorage(ScraperSettings.retries) private var retries = 3.0
    @ObservedObject private var secrets = ScraperSecrets.shared
    /// Compte en cours de saisie : les champs n'existent que dans cette petite fenêtre (un champ de mot de passe
    /// posé dans la page déclenchait le remplissage automatique d'iOS à chaque affichage : page figée, lente)
    @State private var editing: CredentialEditor?
    @State private var draftFirst = ""
    @State private var draftSecond = ""
    @State private var content: [String: Bool] = Dictionary(uniqueKeysWithValues: ScraperSettings.Content.allCases.map { ($0.rawValue, $0.isOn) })
    @State private var confirmErase = false
    @State private var checks: [SourceCheck] = []
    @State private var testing = false

    var body: some View {
        SettingsPage(title: "Scraper", sections: runSections + sourceSections + optionSections)
            .onAppear { ScraperKeysFile.importKeys() }
            // Page de saisie (une fenêtre d'alerte ne gardait pas toujours ce qui était tapé)
            .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                if let editor = editing {
                    CredentialSheet(editor: editor, first: draftFirst, second: draftSecond) { first, second in
                        draftFirst = first
                        draftSecond = second
                        save(editor)
                    } onCancel: {
                        editing = nil
                    }
                }
            }
            .confirmationDialog("Effacer toutes les fiches et leurs images ?", isPresented: $confirmErase, titleVisibility: .visible) {
                Button("Effacer les fiches", role: .destructive) { store.removeAll() }
            }
    }

    private func edit(_ editor: CredentialEditor) {
        switch editor {
        case .screenScraper: draftFirst = ssUser; draftSecond = secrets.ssPassword
        case .developer: draftFirst = devID; draftSecond = secrets.devPassword
        case .gamesDB: draftFirst = ""; draftSecond = secrets.gamesDBKey
        case .igdb: draftFirst = igdbClientID; draftSecond = secrets.igdbSecret
        }
        editing = editor
    }

    private func save(_ editor: CredentialEditor) {
        let first = draftFirst.trimmingCharacters(in: .whitespacesAndNewlines)
        let second = draftSecond.trimmingCharacters(in: .whitespacesAndNewlines)
        switch editor {
        case .screenScraper: ssUser = first; secrets.set(second, account: ScraperSettings.screenScraperPasswordAccount)
        case .developer: devID = first; secrets.set(second, account: ScraperSettings.screenScraperDevPasswordAccount)
        case .gamesDB: secrets.set(second, account: ScraperSettings.gamesDBKeyAccount)
        case .igdb: igdbClientID = first; secrets.set(second, account: ScraperSettings.igdbSecretAccount)
        }
        editing = nil
    }

    private func status(_ configured: Bool, _ detail: String? = nil) -> String {
        configured ? (detail.map { "Configuré · \($0)" } ?? "Configuré") : "Non configuré"
    }

    private func contentBinding(_ item: ScraperSettings.Content) -> Binding<Bool> {
        Binding(get: { content[item.rawValue] ?? item.defaultOn },
                set: { content[item.rawValue] = $0; UserDefaults.standard.set($0, forKey: item.key) })
    }

    // MARK: Lancement

    private var runSections: [SettingSection] {
        HangDetector.mark("Réglages › Scraper : calcul des lignes")
        var run: [SettingItem] = []
        if scraper.running {
            run.append(SettingItem(id: "progress", title: "En cours : \(scraper.done) / \(scraper.total)",
                                   subtitle: scraper.currentTitle, icon: "arrow.triangle.2.circlepath",
                                   kind: .info("\(scraper.found) trouvée\(scraper.found > 1 ? "s" : "")")))
            if !scraper.showPanel {
                run.append(SettingItem(id: "panel", title: "Afficher la progression", icon: "rectangle.on.rectangle",
                                       kind: .run { scraper.showPanel = true }))
            }
            run.append(SettingItem(id: "stop", title: "Arrêter", icon: "stop.circle", kind: .destructive { scraper.cancel() }))
        } else {
            let count = scraper.selection(from: library.games).count
            run.append(SettingItem(id: "all", title: "Lancer sur toute la bibliothèque",
                                   subtitle: "\(count) jeu\(count > 1 ? "x" : "") à scraper (« \(ScraperService.Filter.current.title) »)",
                                   icon: "play.circle", kind: .run { scraper.scrape(library.games) }))
        }
        if let remaining = scraper.remainingToday {
            run.append(SettingItem(id: "quota", title: "Demandes ScreenScraper restantes aujourd'hui", icon: "gauge.with.dots.needle.33percent",
                                   kind: .info("\(remaining)")))
        }
        if let summary = scraper.lastRunSummary {
            run.append(SettingItem(id: "summary", title: "Dernier passage", subtitle: summary, icon: "checkmark.circle", kind: .info("")))
        }
        if let problem = scraper.lastProblem {
            run.append(SettingItem(id: "problem", title: "À vérifier", subtitle: problem, icon: "exclamationmark.triangle",
                                   tint: DS.Palette.warning, kind: .info("")))
        }
        let filterOptions = ScraperService.Filter.allCases.map { SettingOption(value: $0.rawValue, label: $0.title) }
        let consoles = library.consolesWithGames.map { console -> SettingItem in
            let games = library.games(for: console)
            let withSheet = games.filter { store.hasMetadata($0) }.count
            return SettingItem(id: "console-" + console.rawValue, title: console.name,
                               subtitle: "\(withSheet) / \(games.count) fiches", icon: console.symbol,
                               tint: console.primaryColor, art: console, enabled: !scraper.running,
                               kind: .run { scraper.scrape(games) })
        }
        return [
            SettingSection(id: "run", footer: "Rangés comme ES-DE : textes dans Fichiers › Rétrova › gamelists, images et vidéos dans downloaded_media (un dossier par type). Tout reste hors ligne. Une fiche modifiée à la main n'est jamais écrasée.", items: run),
            SettingSection(id: "order", title: "Sources utilisées",
                           footer: "Rétrova interroge la source principale ; s'il manque quelque chose (résumé, genre, développeur, date, jaquette), il demande aux suivantes, dans l'ordre : \(ScraperService.sourceOrder.joined(separator: " › "))\(ScraperSettings.bool(KeylessSettings.wikipediaEnabled, true) ? " › Wikipédia (résumé)" : ""). Une source désactivée ou sans clé est sautée. La source de chaque information s'affiche pendant le scraping.",
                           items: [
                SettingItem(id: "primary", title: "Source principale", icon: "star.circle", kind: .choice([
                    SettingOption(value: "ScreenScraper", label: "ScreenScraper"),
                    SettingOption(value: "TheGamesDB", label: "TheGamesDB"),
                    SettingOption(value: "IGDB", label: "IGDB"),
                    SettingOption(value: "libretro", label: "libretro")
                ], $primarySource)),
                SettingItem(id: "complete", title: "Compléter avec les autres sources", subtitle: "Sinon, la source principale seule",
                            icon: "square.stack.3d.up", kind: .toggle($completeWithOthers))
            ]),
            SettingSection(id: "games", title: "Jeux à scraper", items: [
                SettingItem(id: "filter", title: "Scraper ces jeux", icon: "line.3.horizontal.decrease.circle",
                            kind: .choice(filterOptions, $filter)),
                SettingItem(id: "overwrite", title: "Écraser fichiers et données", subtitle: "Sinon, seuls les manques sont complétés",
                            icon: "arrow.triangle.2.circlepath.doc.on.clipboard", kind: .toggle($overwrite))
            ]),
            SettingSection(id: "consoles", title: "Scraper une console", items: consoles)
        ]
    }

    // MARK: Sources et comptes

    private var sourceSections: [SettingSection] {
        let fileItem = SettingItem(id: "keysFile", title: "Fichier de clés",
                                   subtitle: secrets.fromFile.isEmpty
                                       ? "Fichiers › Rétrova › BIOS › cles-scraper.txt (vide pour l'instant)"
                                       : "Lu : " + secrets.fromFile.joined(separator: ", "),
                                   icon: "doc.text", kind: .info(""))
        var diagnostic: [SettingItem] = [
            SettingItem(id: "test", title: testing ? "Test en cours…" : "Tester les sources",
                        subtitle: "Une vraie demande à chaque source, avec la réponse du serveur",
                        icon: "stethoscope", enabled: !testing, kind: .run {
                testing = true
                Task {
                    checks = await ScraperDiagnostics.runAll()
                    testing = false
                }
            })
        ]
        for check in checks {
            diagnostic.append(SettingItem(id: "check-" + check.id, title: "\(check.ok ? "✓" : "✗") \(check.id) : \(check.summary)",
                                          subtitle: check.detail, icon: check.ok ? "checkmark.circle" : "xmark.octagon",
                                          tint: check.ok ? DS.Palette.success : DS.Palette.danger, kind: .info("")))
        }
        return [
            SettingSection(id: "diagnostic", title: "Diagnostic",
                           footer: "Chaque demande et la réponse des serveurs sont notées dans Fichiers › Rétrova › Journaux › scraper.log (sans mot de passe ni clé). Envoie ce fichier si une source ne répond pas.",
                           items: diagnostic),
            SettingSection(id: "keysFile", title: "Clés",
                           footer: "Remplis le fichier cles-scraper.txt du dossier BIOS (un modèle y est déjà) : Rétrova le relit à chaque lancement et à l'ouverture de cette page. Tu peux aussi saisir les clés ci-dessous.",
                           items: [fileItem]),
            SettingSection(id: "keyless", title: "Sans clé (prêt à l'emploi)",
                           footer: "Marchent tout de suite, sans compte. libretro : jaquettes, captures, écrans-titres et informations (développeur, éditeur, genre, année, joueurs) — libretro-thumbnails et libretro-database, licence CC BY-SA 4.0. Wikipédia : résumé du jeu en français, sinon en anglais (textes CC BY-SA, source affichée sous le résumé). Les sources à clé ci-dessous passent en premier quand elles sont configurées.",
                           items: [
                SettingItem(id: "libretroEnabled", title: "libretro (images et informations)", icon: "photo.stack", kind: .toggle($libretroEnabled)),
                SettingItem(id: "wikipediaEnabled", title: "Wikipédia (résumés)", icon: "text.book.closed", kind: .toggle($wikipediaEnabled))
            ]),
            SettingSection(id: "screenscraper", title: "ScreenScraper (source principale)",
                           footer: "Nécessite les identifiants développeur de Rétrova (Avancé, en bas) : tant qu'ils manquent, ScreenScraper est simplement sauté. Sans compte : peu de jeux par jour, un seul à la fois. Avec ton compte screenscraper.fr (pseudo ou e-mail et mot de passe) : bien plus de jeux par jour, comme dans ES-DE. Les mots de passe et clés restent dans un fichier privé de Rétrova, sur l'iPhone.",
                           items: [
                SettingItem(id: "ssEnabled", title: "Utiliser ScreenScraper", icon: "server.rack", kind: .toggle($ssEnabled)),
                SettingItem(id: "ssAccount", title: "Mon compte ScreenScraper",
                            subtitle: status(!ssUser.isEmpty && !secrets.ssPassword.isEmpty, ssUser.isEmpty ? nil : ssUser),
                            icon: "person.crop.circle", enabled: ssEnabled, kind: .run { edit(.screenScraper) })
            ]),
            SettingSection(id: "tgdb", title: "TheGamesDB (deuxième source)",
                           footer: "Deuxième source d'ES-DE : complète ce que ScreenScraper n'a pas. Clé d'API gratuite à demander sur forums.thegamesdb.net.",
                           items: [
                SettingItem(id: "tgdbEnabled", title: "Utiliser TheGamesDB", icon: "books.vertical", kind: .toggle($gamesDBEnabled)),
                SettingItem(id: "tgdbKey", title: "Clé d'API", subtitle: status(!secrets.gamesDBKey.isEmpty), icon: "key",
                            enabled: gamesDBEnabled, kind: .run { edit(.gamesDB) })
            ]),
            SettingSection(id: "igdb", title: "IGDB (troisième source)",
                           footer: "Application Twitch gratuite (dev.twitch.tv › Console › Applications) : copie ici son Client ID et son secret. Les jaquettes libretro restent toujours en dernier recours, sans compte.",
                           items: [
                SettingItem(id: "igdbEnabled", title: "Utiliser IGDB", icon: "globe", kind: .toggle($igdbEnabled)),
                SettingItem(id: "igdbAccount", title: "Application Twitch",
                            subtitle: status(!igdbClientID.isEmpty && !secrets.igdbSecret.isEmpty),
                            icon: "person.badge.key", enabled: igdbEnabled, kind: .run { edit(.igdb) })
            ])
        ]
    }

    // MARK: Contenu et options

    private var optionSections: [SettingSection] {
        let regions = [("eu", "Europe"), ("fr", "France"), ("wor", "Monde"), ("us", "Amérique du Nord"), ("jp", "Japon"),
                       ("uk", "Royaume-Uni"), ("de", "Allemagne"), ("sp", "Espagne"), ("it", "Italie")]
            .map { SettingOption(value: $0.0, label: $0.1) }
        let languages = [("fr", "Français"), ("en", "English"), ("de", "Deutsch"), ("es", "Español"), ("it", "Italiano"),
                         ("pt", "Português"), ("nl", "Nederlands")]
            .map { SettingOption(value: $0.0, label: $0.1) }
        let textItems = ScraperSettings.Content.allCases.filter { $0.media == nil }.map {
            SettingItem(id: "content-" + $0.rawValue, title: $0.title, icon: "text.alignleft", kind: .toggle(contentBinding($0)))
        }
        let mediaItems = ScraperSettings.Content.allCases.filter { $0.media != nil }.map {
            SettingItem(id: "content-" + $0.rawValue, title: $0.title, icon: $0 == .videos ? "film" : "photo",
                        kind: .toggle(contentBinding($0)))
        }
        return [
            SettingSection(id: "region", title: "Région et langue", footer: "Comme ES-DE : la région choisie d'abord, puis monde, États-Unis, Europe, Japon ; la langue choisie, puis l'anglais.", items: [
                SettingItem(id: "region", title: "Région", icon: "globe.europe.africa", kind: .choice(regions, $region)),
                SettingItem(id: "regionFallback", title: "Autres régions en secours", icon: "arrow.triangle.branch", kind: .toggle($regionFallback)),
                SettingItem(id: "language", title: "Langue préférée", icon: "character.bubble", kind: .choice(languages, $language))
            ]),
            SettingSection(id: "text", title: "Informations", items: textItems),
            SettingSection(id: "media", title: "Images et vidéos", footer: "Vidéos : 5 à 10 Mo par jeu. Manuels : plusieurs Mo par jeu.", items: mediaItems),
            SettingSection(id: "other", title: "Autres réglages", items: [
                SettingItem(id: "hash", title: "Recherche par empreinte (MD5)", subtitle: "Reconnaît le jeu même mal nommé",
                            icon: "number", kind: .toggle($hashSearch)),
                SettingItem(id: "hashMax", title: "Taille maximale pour l'empreinte", icon: "scalemass", enabled: hashSearch,
                            kind: .slider($hashMaxSize, range: 16...1024, step: 16, format: { "\(Int($0)) Mo" })),
                SettingItem(id: "underscores", title: "Remplacer « _ » par des espaces", icon: "textformat", kind: .toggle($convertUnderscores)),
                SettingItem(id: "retries", title: "Nouveaux essais en cas d'erreur", icon: "arrow.clockwise",
                            kind: .slider($retries, range: 0...10, step: 1, format: { "\(Int($0))" }))
            ]),
            SettingSection(id: "advanced", title: "Avancé",
                           footer: "Identifiants développeur de Rétrova chez ScreenScraper (demandés sur leur forum). Sans eux, ScreenScraper ne répond pas ; TheGamesDB, IGDB et libretro restent utilisables.",
                           items: [
                SettingItem(id: "developer", title: "Identifiants développeur ScreenScraper",
                            subtitle: status(!ScraperSettings.devID.isEmpty && !secrets.devPassword.isEmpty),
                            icon: "hammer", kind: .run { edit(.developer) }),
                SettingItem(id: "erase", title: "Effacer toutes les fiches", icon: "trash", kind: .destructive { confirmErase = true })
            ])
        ]
    }
}

/// Fenêtre de saisie d'un compte ou d'une clé
enum CredentialEditor {
    case screenScraper, developer, gamesDB, igdb

    var title: String {
        switch self {
        case .screenScraper: return "Compte ScreenScraper"
        case .developer: return "Identifiants développeur"
        case .gamesDB: return "Clé TheGamesDB"
        case .igdb: return "Application Twitch (IGDB)"
        }
    }
    var firstLabel: String? {
        switch self {
        case .screenScraper: return "Pseudo ou e-mail"
        case .developer: return "devid"
        case .gamesDB: return nil
        case .igdb: return "Client ID"
        }
    }
    var secondLabel: String {
        switch self {
        case .screenScraper: return "Mot de passe"
        case .developer: return "devpassword"
        case .gamesDB: return "Clé d'API"
        case .igdb: return "Secret"
        }
    }
    var help: String {
        switch self {
        case .screenScraper: return "Ton compte screenscraper.fr : plus de jeux par jour. Le mot de passe reste dans un fichier privé de Rétrova, sur l'iPhone."
        case .developer: return "Identifiants de l'application Rétrova chez ScreenScraper (demandés sur leur forum)."
        case .gamesDB: return "Clé gratuite à demander sur forums.thegamesdb.net."
        case .igdb: return "dev.twitch.tv › Console › Applications : Client ID et secret."
        }
    }
}

/// Mots de passe et clés du scraper (fichier privé de Rétrova), gardés en mémoire
@MainActor
final class ScraperSecrets: ObservableObject {
    static let shared = ScraperSecrets()
    @Published private(set) var ssPassword = Keychain.get(ScraperSettings.screenScraperPasswordAccount)
    @Published private(set) var devPassword = Keychain.get(ScraperSettings.screenScraperDevPasswordAccount)
    @Published private(set) var gamesDBKey = Keychain.get(ScraperSettings.gamesDBKeyAccount)
    @Published private(set) var igdbSecret = Keychain.get(ScraperSettings.igdbSecretAccount)
    /// Sources configurées par Fichiers › Rétrova › BIOS › cles-scraper.txt
    @Published var fromFile: [String] = []

    func reload() {
        ssPassword = Keychain.get(ScraperSettings.screenScraperPasswordAccount)
        devPassword = Keychain.get(ScraperSettings.screenScraperDevPasswordAccount)
        gamesDBKey = Keychain.get(ScraperSettings.gamesDBKeyAccount)
        igdbSecret = Keychain.get(ScraperSettings.igdbSecretAccount)
    }

    func set(_ value: String, account: String) {
        Keychain.set(value, for: account)
        switch account {
        case ScraperSettings.screenScraperPasswordAccount: ssPassword = value
        case ScraperSettings.screenScraperDevPasswordAccount: devPassword = value
        case ScraperSettings.gamesDBKeyAccount: gamesDBKey = value
        case ScraperSettings.igdbSecretAccount: igdbSecret = value
        default: break
        }
    }
}

/// Saisie d'un compte ou d'une clé : champs normaux, bouton Enregistrer, valeur gardée telle que tapée
private struct CredentialSheet: View {
    let editor: CredentialEditor
    @State var first: String
    @State var second: String
    let onSave: (String, String) -> Void
    let onCancel: () -> Void
    @State private var reveal = false

    init(editor: CredentialEditor, first: String, second: String,
         onSave: @escaping (String, String) -> Void, onCancel: @escaping () -> Void) {
        self.editor = editor
        _first = State(initialValue: first)
        _second = State(initialValue: second)
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let label = editor.firstLabel {
                        TextField(label, text: $first)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.username)
                    }
                    Group {
                        if reveal {
                            TextField(editor.secondLabel, text: $second)
                        } else {
                            SecureField(editor.secondLabel, text: $second)
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    Toggle("Afficher", isOn: $reveal)
                } footer: {
                    Text(editor.help)
                }
            }
            .navigationTitle(editor.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { onSave(first, second) }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
