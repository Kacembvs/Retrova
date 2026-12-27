import SwiftUI
import UIKit

/// Coordinateur de l'app : pile de navigation, fenêtres, lancement des jeux et aiguillage des
/// commandes de la manette vers l'écran affiché. Les écrans ne s'abonnent pas eux-mêmes à la
/// manette : un seul endroit décide qui reçoit quoi (pas de commande perdue ni reçue deux fois).
@MainActor
final class AppRouter: ObservableObject {
    @Published var path: [Console] = []
    @Published var playing: Game? { didSet { GamePlayback.active = playing != nil } }
    @Published var showSettings = false
    /// Écran ouvert directement à l'affichage des réglages (nil = l'accueil des réglages)
    @Published var settingsStart: SettingsDestination?
    @Published var showSources = false
    @Published var showJITHelp = false
    @Published var showBIOSPicker = false
    @Published var showLinker = false
    @Published var importRequest: ImportRequest?
    /// Fichier ouvert depuis l'app Fichiers dont la console reste à choisir
    @Published var externalFile: URL?
    /// Fiche d'une console ouverte (thème Linear)
    @Published var systemSheet: Console?
    /// Menu principal façon ES-DE ouvert (thème Linear)
    @Published private(set) var mainMenu: LinearMainMenuModel?
    /// Collection ouverte depuis l'accueil Linear (Favoris, Derniers joués, Tous les jeux)
    @Published var collectionModel: CollectionListModel?
    @Published private(set) var jitEnabled = RetrovaIsJITEnabled()
    /// Activation du JIT intégré en cours (fenêtre d'attente), avec le jeu à lancer ensuite s'il y en a un
    @Published private(set) var jitActivation: JITActivation?

    struct JITActivation {
        let game: Game?
    }

    /// Moteurs lourds à JIT (PS2 ; GameCube et Wii ; Dreamcast, Naomi et Atomiswave). Ils se succèdent dans
    /// la même session : chacun a sa zone de code réservée au démarrage de Rétrova, et les gestionnaires de
    /// fautes d'un moteur sont rendus à l'arrêt de sa partie. Aucun redémarrage de l'app.
    enum HeavyEngine: String {
        case ps2, ps3, vita, xbox, x360, dolphin, flycast

        init?(console: Console) {
            switch console.hardware {
            case .ps2 where console.core?.runsInPS2Kit == true: self = .ps2
            case .ps3: self = .ps3
            case .psvita: self = .vita
            case .xbox: self = .xbox
            case .xbox360: self = .x360
            case .gamecube, .wii: self = .dolphin
            case .dreamcast, .naomi: self = .flycast
            default: return nil
            }
        }
    }

    struct RestartRequest {
        let game: Game
        let from: Console
    }

    /// Moteurs lourds déjà démarrés dans ce processus. La PS2 garde sa zone de code préparée : elle n'a plus
    /// besoin du script pour relancer une partie (ARMSX2 le détache exprès). Dolphin et Flycast préparent
    /// leur zone à chaque partie : il leur faut le script à chaque lancement.
    private var startedEngines: Set<HeavyEngine> = []
    /// Ancien chemin de secours (redémarrer l'app) : plus déclenché, gardé pour l'écran existant
    @Published private(set) var restartRequest: RestartRequest?
    private static let pendingLaunchKey = "retrova.pendingLaunch"

    let library: GameLibrary
    let home: HomeViewModel
    private var browsers: [Console: ConsoleBrowserViewModel] = [:]

    struct ImportRequest: Identifiable {
        let console: Console
        let folder: Bool
        var id: String { "\(console.rawValue)-\(folder)" }
    }

    init(library: GameLibrary) {
        self.library = library
        self.home = HomeViewModel(library: library)
        home.router = self
    }

    /// Page d'une console (gardée en mémoire : on y retrouve son dossier et son focus)
    func browser(for console: Console) -> ConsoleBrowserViewModel {
        if let existing = browsers[console] { return existing }
        let model = ConsoleBrowserViewModel(console: console, library: library)
        model.router = self
        browsers[console] = model
        return model
    }

    var importerShown: Binding<Bool> {
        Binding(get: { self.importRequest != nil }, set: { if !$0 { self.importRequest = nil } })
    }

    /// Une fenêtre couvre l'écran : la manette ne pilote plus la bibliothèque
    var modalOpen: Bool {
        playing != nil || showSettings || showSources || showJITHelp || showBIOSPicker || showLinker || jitActivation != nil
            || systemSheet != nil || mainMenu != nil
            || restartRequest != nil
            || importRequest != nil || library.preparing != nil || externalFile != nil
    }

    // MARK: Manette

    func route(_ command: NavCommand) {
        // Écran de veille affiché : le bouton le ferme, sans rien déclencher d'autre
        if Screensaver.shared.consumeWake() { return }
        // Fenêtre de scraping : B la met en arrière-plan (ou la ferme à la fin), A la ferme à la fin
        let scraper = ScraperService.shared
        if scraper.showPanel, playing == nil, !showSettings, !showSources {
            if command == .back || (command == .confirm && !scraper.running) { scraper.showPanel = false }
            return
        }
        // Message affiché : A ou B le ferme
        if library.lastImportMessage != nil {
            if command == .confirm || command == .back { library.lastImportMessage = nil }
            return
        }
        // Réglages ouverts : ils se pilotent entièrement à la manette
        if showSettings || showSources {
            SettingsNavigator.active?.handle(command)
            return
        }
        if command == .back, showJITHelp { showJITHelp = false; return }
        // Fiche de la console : A ou B la ferme
        if systemSheet != nil {
            if command == .back || command == .confirm || command == .options { systemSheet = nil }
            return
        }
        if let menu = mainMenu, playing == nil {
            menu.handle(command)
            return
        }
        // Redémarrage demandé pour changer de moteur lourd : A redémarre, B annule
        if restartRequest != nil {
            switch command {
            case .confirm: restartForPendingGame()
            case .back: restartRequest = nil
            default: break
            }
            return
        }
        // Fenêtre d'activation du JIT : B annule ; après un échec, A réessaie et ☰ ouvre les réglages du JIT
        if jitActivation != nil {
            let failed: Bool = { if case .failed = BuiltInJIT.shared.phase { return true } else { return false } }()
            switch command {
            case .back: cancelJIT()
            case .confirm where failed: retryJIT()
            case .options where failed: openJITSettings()
            default: break
            }
            return
        }
        guard !modalOpen else { return }
        if let console = path.last {
            browser(for: console).handle(command)
        } else if let collection = collectionModel {
            collection.handle(command)
        } else {
            home.handle(command)
        }
    }

    // MARK: Navigation

    func open(_ console: Console) {
        FocusFeedback.shared.confirmed()
        path = [console]
    }

    func goHome() { path.removeAll(); collectionModel = nil }

    func openCollection(_ kind: GameCollection) {
        FocusFeedback.shared.confirmed()
        collectionModel = CollectionListModel(kind: kind, library: library, router: self)
    }

    func closeCollection() { collectionModel = nil }

    // MARK: Ouverture depuis l'app Fichiers

    func openExternal(_ url: URL) {
        // Réponse d'ARMSX2 (liste des jeux qu'il voit)
        if let count = ExternalEmulators.handleCallback(url) {
            library.lastImportMessage = "ARMSX2 voit \(GameAccessibility.count(count)). Les jeux PS2 qu'il ne voit pas sont signalés avant le lancement."
            return
        }
        guard url.isFileURL else { return }
        // Une partie est en cours : on ne la coupe pas sans que le joueur l'ait quittée (sauvegardes)
        guard playing == nil else {
            library.lastImportMessage = "Quitte d'abord la partie en cours, puis touche à nouveau « \(url.lastPathComponent) » dans Fichiers."
            return
        }
        if let console = Console.detect(for: url) {
            openExternal(url, as: console)
        } else if Console.candidates(for: url).isEmpty {
            library.lastImportMessage = "Rétrova ne sait pas encore ouvrir les fichiers .\(url.pathExtension.lowercased())."
        } else {
            externalFile = url
        }
    }

    func openExternal(_ url: URL, as console: Console) {
        externalFile = nil
        library.openExternal(url, console: console) { [weak self] game in
            guard let self else { return }
            guard let game else {
                self.library.lastImportMessage = "Impossible d'ouvrir « \(url.lastPathComponent) »."
                return
            }
            self.home.remember(game.console)
            self.path = [game.console]
            self.launch(game)
        }
    }

    /// Bouton Menu : le menu principal façon ES-DE avec le thème Linear, les réglages sinon
    func openMenu() {
        HangDetector.mark("Ouverture du menu principal")
        guard DS.Theme.isLinear else {
            openSettings()
            return
        }
        FocusFeedback.shared.confirmed()
        mainMenu = LinearMainMenuModel(console: path.last ?? home.current, router: self)
    }

    func closeMenu() { mainMenu = nil }

    /// Ouvre les réglages, éventuellement directement sur un écran (moteur d'une console…)
    func openSettings(_ start: SettingsDestination? = nil) {
        HangDetector.mark("Ouverture des réglages")
        settingsStart = start
        showSettings = true
    }

    // MARK: Lancement

    func launch(_ game: Game) {
        // Jeu supprimé ou déplacé depuis la dernière analyse : on le dit et on relit les dossiers
        if game.isLinked && !CloudFile.exists(game.url) {
            library.lastImportMessage = "« \(game.title) » n'est plus dans ton dossier (supprimé ou déplacé). La liste est actualisée."
            library.refresh(full: true)
            return
        }
        if !game.missingTracks.isEmpty {
            library.lastImportMessage = "Il manque des pistes pour \(game.title) : \(game.missingTracks.joined(separator: ", ")).\n\nAjoute plutôt le dossier qui contient le .cue et ses .bin."
            return
        }
        if game.console.core?.isExternal == true { launchInARMSX2(game); return }
        if game.console.core?.runsInPS2Kit == true, Storage.biosFiles(for: .ps2).isEmpty {
            library.lastImportMessage = "La PlayStation 2 a besoin du BIOS de ta console (fichier scph….bin de 4 Mo). Touche la pastille « BIOS manquant » de l'écran PlayStation 2 et choisis le fichier ou le dossier qui le contient : Rétrova le reconnaît et le range tout seul."
            return
        }
        if game.console == .ps3 {
            if let problem = PS3Kit.memoryProblem() { library.lastImportMessage = problem; return }
            if PS3Kit.firmwareMissing { findFirmware(.ps3, help: PS3Kit.firmwareHelp, then: game); return }
        }
        if game.console == .xbox, let missing = XboxKit.missingFiles.first {
            findFirmware(missing, help: XboxKit.firmwareHelp, then: game)
            return
        }
        if game.console == .psvita, VitaKit.firmwareMissing { findFirmware(.vita, help: VitaKit.firmwareHelp, then: game); return }
        refreshJIT()
        // JIT utilisable maintenant (script encore actif) : sinon on le (ré)active, puis le jeu se lance
        if game.console.needsJIT {
            // PS2 déjà démarrée : sa zone de code reste préparée, le script n'est plus utile. S'il a été
            // rattaché entre-temps (GameCube, Dreamcast…), on le détache : rattaché, chaque faute mémoire
            // passerait par lui et la PS2 se figerait. Autres moteurs : le script doit répondre maintenant,
            // sinon on le rattache (fenêtre d'attente, l'app reste ouverte).
            // Machine PS2 éteinte à la sortie du jeu précédent : elle repart de zéro et a besoin du script
            if HeavyEngine(console: game.console) == .ps2 { PS2Engine.waitForRelease() }
            let ps2Ready = HeavyEngine(console: game.console) == .ps2 && startedEngines.contains(.ps2)
                && !PS2Engine.shared.machineReleased
            if ps2Ready, RetrovaJITDetachScript() { BuiltInJIT.trace("Script JIT détaché avant la reprise de la PS2") }
            // PS3 déjà chargée : même principe, sa zone JIT est préparée une fois pour toute la session
            let ps3Ready = HeavyEngine(console: game.console) == .ps3 && PS3Kit.isLoaded
            if ps3Ready, RetrovaJITDetachScript() { BuiltInJIT.trace("Script JIT détaché avant la reprise de la PS3") }
            // PS Vita et les deux Xbox : zones de code préparées au premier jeu, gardées ensuite
            let vitaReady = HeavyEngine(console: game.console) == .vita && VitaKit.jitReady
            let x360Ready = HeavyEngine(console: game.console) == .x360 && X360Kit.jitKept
            let xboxReady = HeavyEngine(console: game.console) == .xbox && XboxKit.jitReady
            if vitaReady || xboxReady || x360Ready, RetrovaJITDetachScript() { BuiltInJIT.trace("Script JIT détaché avant la reprise : \(game.console.shortName)") }
            let responds = ps2Ready || ps3Ready || vitaReady || xboxReady || x360Ready ? RetrovaIsJITEnabled() : RetrovaJITScriptResponds()
            BuiltInJIT.trace("Lancement \(game.console.rawValue) « \(game.title) » : JIT \(responds ? "prêt" : "à activer")")
            BuiltInJIT.trace("Mémoire avant lancement : \(RetrovaMemorySnapshot())")
            guard responds else { activateJIT(then: game); return }
        }
        guard library.preparing == nil else { return }
        FocusFeedback.shared.confirmed()
        Task {
            // Source liée : téléchargement iCloud et extraction éventuels avant de lancer
            if let ready = await library.prepareForLaunch(game) {
                // Flycast ou Dolphin avant la PS2 : les 4 Go gardés pour le fastmem de la PS2 leur manqueraient
                if let engine = HeavyEngine(console: ready.console), engine != .ps2, !startedEngines.contains(.ps2) {
                    RetrovaReleasePS2FastmemReserve()
                }
                if let engine = HeavyEngine(console: ready.console), !startedEngines.contains(engine) {
                    startedEngines.insert(engine)
                    BuiltInJIT.trace("Moteur \(engine.rawValue) démarré (déjà actifs : \(startedEngines.map(\.rawValue).sorted().joined(separator: ", ")))")
                }
                playing = ready
            }
        }
    }

    /// Logiciel système absent (PS3, PS Vita) : pris dans les dossiers BIOS du joueur, puis le jeu se lance
    private func findFirmware(_ kind: SystemFirmware, help: String, then game: Game) {
        Task {
            switch await library.fetchFirmware(kind) {
            // Copié, mais ce n'est pas le bon fichier : on l'explique au lieu de le reprendre sans fin
            case .ready where kind.storedFile == nil: library.lastImportMessage = help
            case .ready:
                // Polices de la PS Vita : prises au passage si elles sont là, le jeu démarre aussi sans elles
                if kind == .vita, VitaKit.firmwareFile(.vitaFonts) == nil { _ = await library.fetchFirmware(.vitaFonts) }
                library.refresh()
                launch(game)
            case .notFound: library.lastImportMessage = help
            case .failed(let reason): library.lastImportMessage = "Le logiciel système (\(kind.fileName)) a été trouvé, mais sa copie a échoué : \(reason)"
            case .cancelled: break
            }
        }
    }

    func refreshJIT() { jitEnabled = RetrovaIsJITEnabled() }

    // MARK: PS2 dans ARMSX2

    /// Le jeu est téléchargé d'iCloud si besoin, puis confié à l'app ARMSX2 par son lien officiel
    private func launchInARMSX2(_ game: Game) {
        ExternalEmulators.refreshAvailability()
        guard ExternalEmulators.armsx2Installed else {
            library.lastImportMessage = "L'app ARMSX2 n'est pas installée. Installe-la (armsx2.net), ajoute-y ton BIOS PS2 et ton dossier de jeux PS2, puis reviens. Sinon, choisis Play! dans Réglages › PlayStation 2."
            return
        }
        if let known = ExternalEmulators.knownGames, !known.contains(game.fileName) {
            library.lastImportMessage = "ARMSX2 ne voit pas « \(game.fileName) ». Dans ARMSX2, ajoute le dossier qui contient ce jeu (dossiers externes), puis vérifie à nouveau dans Réglages › PlayStation 2."
            return
        }
        guard library.preparing == nil else { return }
        FocusFeedback.shared.confirmed()
        Task {
            guard let ready = await library.prepareForLaunch(game), let url = ExternalEmulators.launchURL(for: ready) else { return }
            GameStatsStore.shared.recordSession(ready, seconds: 0)
            await UIApplication.shared.open(url)
        }
    }

    // MARK: Changement de moteur lourd

    /// Retient le jeu, puis ferme Rétrova : à la réouverture, le jeu se lance tout seul dans un processus neuf
    func restartForPendingGame() {
        guard let request = restartRequest else { return }
        UserDefaults.standard.set(request.game.id, forKey: Self.pendingLaunchKey)
        UserDefaults.standard.synchronize()
        BuiltInJIT.trace("Redémarrage pour lancer « \(request.game.title) »")
        // Laisse le journal s'écrire avant de quitter
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { _exit(0) }
    }

    func cancelRestart() { restartRequest = nil }

    /// Au démarrage : relance le jeu retenu avant le redémarrage, dès qu'il est dans la bibliothèque.
    /// Renvoie true quand il n'y a plus rien à attendre.
    @discardableResult
    func resumePendingLaunch(scanning: Bool) -> Bool {
        guard let id = UserDefaults.standard.string(forKey: Self.pendingLaunchKey) else { return true }
        if let game = library.games.first(where: { $0.id == id }) {
            UserDefaults.standard.removeObject(forKey: Self.pendingLaunchKey)
            launch(game)
            return true
        }
        // Bibliothèque encore en lecture : on réessaiera ; sinon le jeu a disparu
        if !scanning { UserDefaults.standard.removeObject(forKey: Self.pendingLaunchKey); return true }
        return false
    }

    // MARK: JIT

    /// Active le JIT avec la méthode choisie : intégré à Rétrova (par défaut) ou par l'app StikDebug.
    /// Intégré : fenêtre d'attente, puis le jeu se lance tout seul dès que le JIT est actif.
    func activateJIT(then game: Game? = nil) {
        let jit = BuiltInJIT.shared
        // Extension JIT retirée à l'installation (AltStore « Remove App Extensions ») ou LiveContainer :
        // on garde l'ancien fonctionnement par StikDebug au lieu d'afficher une erreur
        guard jit.method == .builtIn, BuiltInJIT.helperInstalled, !BuiltInJIT.inLiveContainer else {
            enableJITWithStikDebug()
            return
        }
        jitActivation = JITActivation(game: game)
        jit.enable { [weak self] ok in
            guard let self else { return }
            self.refreshJIT()
            guard ok, let activation = self.jitActivation else { return }
            self.jitActivation = nil
            if let game = activation.game { self.launch(game) }
        }
    }

    func retryJIT() {
        guard let activation = jitActivation else { return }
        jitActivation = nil
        activateJIT(then: activation.game)
    }

    func cancelJIT() {
        jitActivation = nil
        BuiltInJIT.shared.cancel()
    }

    func openJITSettings() {
        cancelJIT()
        openSettings(.jit)
    }

    /// Demande à StikDebug d'activer le JIT sur CETTE instance de Rétrova (pid), avec universal.js,
    /// puis StikDebug nous ramène dans l'app.
    func enableJITWithStikDebug() {
        var components = URLComponents()
        components.scheme = "stikdebug"
        components.host = "enable-jit"
        components.queryItems = [
            URLQueryItem(name: "pid", value: String(ProcessInfo.processInfo.processIdentifier)),
            URLQueryItem(name: "bundle-id", value: HostApp.bundleIdentifier),
            URLQueryItem(name: "script-name", value: "universal.js")
        ]
        guard let url = components.url else { return }
        UIApplication.shared.open(url) { opened in
            if !opened { self.showJITHelp = true }
        }
    }
}
