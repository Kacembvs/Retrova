import Foundation
import SwiftUI
import UIKit

/// Le vrai ES-DE (moteur d'origine, MIT) dans Rétrova : ESDEKit.framework, chargé seulement quand on l'ouvre.
/// ES-DE s'affiche par-dessus Rétrova avec ses thèmes, ses menus et ses réglages ; « Quitter ES-DE » rend la
/// main à Rétrova. Il lit les mêmes dossiers : ROMs, gamelists, downloaded_media et themes.
enum ESDEBridge {
    private typealias Run = @convention(c) () -> Int32
    fileprivate typealias Launcher = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
    private typealias SetLauncher = @convention(c) (Launcher) -> Void
    private typealias GameEnded = @convention(c) (Int32) -> Void
    private typealias SetText = @convention(c) (UnsafePointer<CChar>?) -> Void
    private typealias SetFlag = @convention(c) (Int32) -> Void
    private typealias SetScraper = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?,
                                                  UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
    private typealias Action = @convention(c) () -> Void
    private typealias GetText = @convention(c) () -> UnsafePointer<CChar>?
    fileprivate typealias Home = @convention(c) () -> Void
    private typealias SetHome = @convention(c) (Home) -> Void
    private typealias Wake = @convention(c) (Int32) -> Void

    /// Réglages de Rétrova pour ES-DE
    static let startupKey = "retrova.esde.startup"         // Rétrova s'ouvre sur ES-DE (oui par défaut)
    static let fullscreenKey = "retrova.esde.fullscreen"   // ES-DE jusqu'aux bords de l'écran (non par défaut)
    /// Ouverture d'ES-DE en cours : s'il se ferme brutalement dans les 15 s, Rétrova ne le rouvrira pas toute seule
    private static let pendingKey = "retrova.esde.startupPending"
    private static var hideWindow: Action?
    /// Moteur choisi dans ES-DE pour le jeu demandé (vide = moteur réglé dans Rétrova)
    private static var launchCore: GetText?
    private static var openedAtLaunch = false
    /// Message pour l'accueil de Rétrova quand ES-DE n'a pas été rouvert automatiquement
    static var startupNotice: String?

    /// Routeur de Rétrova (lancement des jeux), donné par la bibliothèque à son affichage
    static weak var router: AppRouter?
    private static var gameEnded: GameEnded?
    private static var watcher: Timer?
    private static var launchStarted = false
    private static var launchIdle = 0.0
    private static var launchPreviousMessage: String?

    static var frameworkURL: URL? {
        guard let url = Bundle.main.privateFrameworksURL?.appendingPathComponent("ESDEKit.framework/ESDEKit"),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// Moteur présent dans cette version de l'appli
    static var available: Bool { frameworkURL != nil }
    private(set) static var running = false
    /// ES-DE en pause (« Retour à Rétrova ») : toujours en mémoire, caché ; « Ouvrir ES-DE » le réveille.
    /// ES-DE ne peut démarrer qu'une fois par lancement de l'appli (un second démarrage plantait).
    private(set) static var asleep = false
    private static var wakeESDE: Wake?
    private static var setCloudGames: SetText?
    private static var setLaunchError: SetText?
    /// Bibliothèque et fiches au moment de la pause : au réveil, ES-DE n'actualise sa liste que si elles ont changé.
    private static var librarySignature = 0
    private static var metadataRevision = 0

    static func open() {
        guard !running else { return }
        if asleep {
            wake()
            return
        }
        func fail(_ message: String) {
            log(message)
            MainActor.assumeIsolated { ESDEStartupCover.shared.hide() }
        }
        guard let url = frameworkURL else { fail("ESDEKit.framework absent de l'appli"); return }
        guard let handle = dlopen(url.path, RTLD_NOW) else {
            fail("Chargement impossible : " + String(cString: dlerror()))
            return
        }
        guard let symbol = dlsym(handle, "retrova_esde_run") else {
            fail("retrova_esde_run introuvable")
            return
        }
        let run = unsafeBitCast(symbol, to: Run.self)
        if let setLauncher = dlsym(handle, "retrova_esde_set_launcher") {
            unsafeBitCast(setLauncher, to: SetLauncher.self)(esdeLauncher)
        }
        gameEnded = dlsym(handle, "retrova_esde_game_ended").map { unsafeBitCast($0, to: GameEnded.self) }
        hideWindow = dlsym(handle, "retrova_esde_hide_window").map { unsafeBitCast($0, to: Action.self) }
        launchCore = dlsym(handle, "retrova_esde_launch_core").map { unsafeBitCast($0, to: GetText.self) }
        wakeESDE = dlsym(handle, "retrova_esde_wake").map { unsafeBitCast($0, to: Wake.self) }
        setLaunchError = dlsym(handle, "retrova_esde_set_launch_error").map { unsafeBitCast($0, to: SetText.self) }
        if let setHome = dlsym(handle, "retrova_esde_set_home"), wakeESDE != nil {
            unsafeBitCast(setHome, to: SetHome.self)(esdeHome)
        }
        if let setFullscreen = dlsym(handle, "retrova_esde_set_fullscreen") {
            unsafeBitCast(setFullscreen, to: SetFlag.self)(UserDefaults.standard.bool(forKey: fullscreenKey) ? 1 : 0)
        }
        // Clés ScreenScraper de Rétrova (cles-scraper.txt) : le scraper d'ES-DE s'en sert.
        if let setScraper = dlsym(handle, "retrova_esde_set_scraper") {
            let user = ScraperSettings.string(ScraperSettings.screenScraperUser)
            let password = Keychain.get(ScraperSettings.screenScraperPasswordAccount)
            ScraperSettings.devID.withCString { devID in
                ScraperSettings.devPassword.withCString { devPassword in
                    user.withCString { userC in
                        password.withCString { passwordC in
                            unsafeBitCast(setScraper, to: SetScraper.self)(devID, devPassword, userC, passwordC)
                        }
                    }
                }
            }
        }
        // Dossier des jeux d'ES-DE : construit à partir de la bibliothèque de Rétrova (dossier local + dossiers
        // liés iCloud), sans rien copier.
        let romRoot = MainActor.assumeIsolated { buildROMRoot() }
        if let setROMs = dlsym(handle, "retrova_esde_set_rom_directory") {
            romRoot.path.withCString { unsafeBitCast(setROMs, to: SetText.self)($0) }
        }
        // Jeux restés dans iCloud : badge « cloud » dans ES-DE. Rétrova le sait déjà (sa bibliothèque).
        setCloudGames = dlsym(handle, "retrova_esde_set_cloud_games").map { unsafeBitCast($0, to: SetText.self) }
        MainActor.assumeIsolated { sendCloudGames() }
        running = true
        MainActor.assumeIsolated {
            MenuTouchController.shared.handOver(true)
            Screensaver.shared.wake()
        }
        // Garde-fou : si ES-DE se ferme brutalement dans les 15 premières secondes, Rétrova ne le rouvrira pas
        // automatiquement au lancement suivant (on retrouve l'interface de Rétrova).
        UserDefaults.standard.set(true, forKey: pendingKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { UserDefaults.standard.set(false, forKey: pendingKey) }
        log("Ouverture d'ES-DE")
        // Lancé par la boucle principale elle-même (et non par la file principale de GCD) : pendant qu'ES-DE
        // tourne, Rétrova continue de recevoir ses tâches de fond. Le menu de Rétrova se referme d'abord.
        // ES-DE s'ouvre toujours en paysage, comme sur Android : on fait d'abord pivoter Rétrova, puis ES-DE
        // mesure l'écran et sa zone sûre dans cette orientation.
        turnToLandscape {
            RunLoop.main.perform {
                let result = run()
                log("ES-DE refermé (code \(result))")
                running = false
                UserDefaults.standard.set(false, forKey: pendingKey)
                MainActor.assumeIsolated {
                    MenuTouchController.shared.handOver(false)
                    Screensaver.shared.wake()
                    ESDEStartupCover.shared.hide()
                    // ES-DE a pu scraper ou modifier des fiches : Rétrova relit gamelist.xml et les médias.
                    GameMetadataStore.shared.reloadFromDisk()
                    if let games = router?.library.games { writeUnscrapedReport(games: games) }
                }
                followDeviceOrientation()
            }
        }
    }

    /// Jeux restés dans iCloud : badge « cloud » dans ES-DE. Rétrova le sait déjà (sa bibliothèque).
    @MainActor
    private static func sendCloudGames() {
        guard let setCloudGames else { return }
        cloudLinkPaths().joined(separator: "\n").withCString { setCloudGames($0) }
    }

    @MainActor
    private static func currentLibrarySignature() -> Int {
        Set(router?.library.games.map(\.key) ?? []).hashValue
    }

    /// « Retour à Rétrova » dans le menu d'ES-DE : ES-DE est en pause et caché, Rétrova reprend l'écran
    /// (comme quand ES-DE se fermait).
    @MainActor
    fileprivate static func wentHome() {
        asleep = true
        running = false
        UserDefaults.standard.set(false, forKey: pendingKey)
        log("ES-DE en pause (Retour à Rétrova)")
        MenuTouchController.shared.handOver(false)
        Screensaver.shared.wake()
        ESDEStartupCover.shared.hide()
        // ES-DE a pu scraper ou modifier des fiches : Rétrova relit gamelist.xml et les médias.
        GameMetadataStore.shared.reloadFromDisk()
        if let games = router?.library.games { writeUnscrapedReport(games: games) }
        librarySignature = currentLibrarySignature()
        metadataRevision = GameMetadataStore.shared.revision
        followDeviceOrientation()
    }

    /// « Ouvrir ES-DE » pendant la pause : ES-DE reprend tout de suite là où il était. Si des jeux ou des fiches
    /// ont changé dans Rétrova (ou s'il y a des noms corrigés), le dossier des jeux est refait et ES-DE actualise
    /// sa liste de jeux.
    private static func wake() {
        guard let wakeESDE else { return }
        turnToLandscape {
            MainActor.assumeIsolated {
                let changed = currentLibrarySignature() != librarySignature
                    || GameMetadataStore.shared.revision != metadataRevision
                    || FileManager.default.fileExists(atPath: correctedNamesURL.path)
                if changed { _ = buildROMRoot() }
                sendCloudGames()
                asleep = false
                running = true
                MenuTouchController.shared.handOver(true)
                Screensaver.shared.wake()
                log("Réveil d'ES-DE" + (changed ? " : bibliothèque changée, liste des jeux actualisée" : ""))
                wakeESDE(changed ? 1 : 0)
            }
        }
    }

    /// Après ES-DE, Rétrova reprend l'orientation dans laquelle le téléphone est tenu.
    private static func followDeviceOrientation() {
        guard UIDevice.current.orientation.isPortrait,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
    }

    /// Au lancement de Rétrova : ouvre ES-DE directement (réglage « Démarrer sur ES-DE », activé par défaut),
    /// sauf si la dernière ouverture s'est mal terminée.
    @MainActor
    static func openAtStartupIfWanted() {
        guard !openedAtLaunch, available else { return }
        openedAtLaunch = true
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: pendingKey) {
            defaults.set(false, forKey: pendingKey)
            startupNotice = "ES-DE s'est fermé au dernier démarrage : Rétrova s'ouvre sur son interface. Menu › Ouvrir ES-DE pour réessayer."
            log("Démarrage sur ES-DE annulé : la dernière ouverture s'est mal terminée")
            ESDEStartupCover.shared.hide()
            return
        }
        guard defaults.object(forKey: startupKey) as? Bool ?? true else {
            ESDEStartupCover.shared.hide()
            return
        }
        // Laisse Rétrova finir de s'afficher (bibliothèque, sources liées) avant d'ouvrir ES-DE ; l'écran reste
        // noir en attendant.
        // Mise à jour qui ajoute une console (ex. Neo Geo Pocket) : la liste des jeux gardée en mémoire ne les connaît
        // pas encore. On attend la fin du premier balayage (20 s au plus), sinon ES-DE démarrerait sans ces consoles.
        let consolesNow = Console.allCases.filter(\.available).map(\.rawValue).sorted()
        let consolesKey = "retrova.esde.consolesAtLastStart"
        guard defaults.stringArray(forKey: consolesKey) != consolesNow else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { open() }
            return
        }
        log("Nouvelles consoles depuis le dernier démarrage : ES-DE attend la fin du balayage de la bibliothèque")
        let started = Date()
        func waitForScan() {
            let elapsed = Date().timeIntervalSince(started)
            let scanning = router?.library.isScanning ?? true
            if (elapsed > 1.0 && !scanning) || elapsed > 20 {
                defaults.set(consolesNow, forKey: consolesKey)
                open()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: waitForScan)
            }
        }
        waitForScan()
    }

    /// Fait pivoter l'écran en paysage (si besoin) et appelle `then` une fois la rotation finie.
    private static func turnToLandscape(then: @escaping () -> Void) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard let scene, !scene.interfaceOrientation.isLandscape else { then(); return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { error in
            log("Passage en paysage refusé : \(error.localizedDescription)")
        }
        var tries = 0
        func check() {
            tries += 1
            let done = scene.interfaceOrientation.isLandscape
                && scene.coordinateSpace.bounds.width > scene.coordinateSpace.bounds.height
            if done || tries >= 30 {
                // Laisse UIKit finir la mise en page (marges de sécurité à jour) avant d'ouvrir ES-DE.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: then)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: check)
            }
        }
        check()
    }

    // MARK: Jeux lancés depuis ES-DE

    /// ES-DE confie un jeu à Rétrova : même lancement que depuis la bibliothèque (JIT, BIOS, iCloud, moteurs).
    /// ES-DE attend sans dessiner ; on le prévient quand le jeu est fini ou n'a pas pu démarrer.
    @MainActor
    fileprivate static func launch(path: String, system: String) {
        log("Jeu demandé par ES-DE : \(system) — \((path as NSString).lastPathComponent)")
        guard let router, let game = findGame(path: path, library: router.library) else {
            log("Jeu introuvable dans la bibliothèque de Rétrova")
            if Console.forFolder(named: system) == nil {
                "PAS ENCORE DE MOTEUR POUR CETTE CONSOLE DANS RÉTROVA".withCString { setLaunchError?($0) }
            }
            finish(1)
            return
        }
        // Moteur choisi dans ES-DE (« émulateurs alternatifs ») : seulement pour cette partie.
        Console.launchOverride = nil
        if let raw = launchCore?().map({ String(cString: $0) }), !raw.isEmpty {
            if let core = EmulatorCore(rawValue: raw) {
                Console.launchOverride = (game.console.hardware, core)
                log("Moteur choisi dans ES-DE : \(core.displayName)")
            } else {
                log("Moteur inconnu demandé par ES-DE : \(raw)")
            }
        }
        MenuTouchController.shared.handOver(false)
        launchPreviousMessage = router.library.lastImportMessage
        launchStarted = false
        launchIdle = 0
        router.launch(game)
        watcher?.invalidate()
        // Vérification régulière (et non abonnement) : la boucle d'ES-DE fait tourner la boucle principale
        // en mode par défaut, où les minuteurs passent.
        watcher = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
            MainActor.assumeIsolated {
                guard let router = ESDEBridge.router else { timer.invalidate(); finish(2); return }
                // Écran de jeu (cassette comprise), téléchargement iCloud ou JIT : ES-DE s'efface.
                if router.playing != nil || router.library.preparing != nil || router.jitActivation != nil
                    || router.showJITHelp {
                    hideWindow?()
                }
                if router.playing != nil {
                    launchStarted = true
                    return
                }
                if launchStarted {
                    timer.invalidate()
                    finish(0)
                    return
                }
                // Préparation (iCloud, extraction) ou activation du JIT : on attend sans limite.
                if router.library.preparing != nil || router.jitActivation != nil || router.showJITHelp {
                    launchIdle = 0
                    return
                }
                let message = router.library.lastImportMessage
                if message != nil && message != launchPreviousMessage {
                    log("Lancement refusé par Rétrova : \(message ?? "")")
                    timer.invalidate()
                    finish(3)
                    return
                }
                launchIdle += 0.1
                if launchIdle > 10 {
                    log("Le jeu n'a pas démarré")
                    timer.invalidate()
                    finish(4)
                }
            }
        }
    }

    @MainActor
    private static func finish(_ code: Int32) {
        watcher = nil
        Console.launchOverride = nil
        log("Retour dans ES-DE (code \(code))")
        MenuTouchController.shared.handOver(true)
        gameEnded?(code)
    }

    // MARK: Dossier des jeux vu par ES-DE

    /// Lien créé pour ES-DE → vrai fichier de jeu (dans Rétrova ou dans iCloud)
    private static var linkTargets: [String: URL] = [:]

    /// Console sous laquelle ES-DE voit un jeu. Neo Geo Pocket et Pocket Color partagent l'extension : l'octet 0x23
    /// de l'en-tête dit si le jeu est en couleur (0x10) ou monochrome (0x00). ScreenScraper les classe séparément,
    /// donc un jeu couleur rangé dans « ngp » n'était pas trouvé. Les fichiers de l'utilisateur ne bougent pas :
    /// seul le lien montré à ES-DE change. Fichier absent, dans iCloud, archive ou octet inconnu : sa console d'origine.
    nonisolated static func esdeConsole(for game: Game) -> Console {
        // Console trouvée par « Identifier les jeux » (jumelles seulement : mêmes moteurs, le lancement ne change pas)
        if let record = IdentificationStore.shared.record(forKey: game.key), let found = Console(rawValue: record.console),
           found != game.console, found.available {
            return found
        }
        guard game.console == .ngp || game.console == .ngpc, !game.inCloud,
              ["ngp", "ngc", "ngpc", "npc"].contains(game.url.pathExtension.lowercased()),
              let handle = try? FileHandle(forReadingFrom: CloudFile.realURL(game.url)) else { return game.console }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: 0x23)) != nil, let byte = (try? handle.read(upToCount: 1))?.first else {
            return game.console
        }
        switch byte {
        case 0x10: return .ngpc
        case 0x00: return .ngp
        default: return game.console
        }
    }

    /// ES-DE ne lit qu'un seul dossier de jeux, avec un sous-dossier par console (psx, snes…). Il est construit
    /// à partir de la BIBLIOTHÈQUE de Rétrova (Application Support/ESDE-ROMs, invisible dans Fichiers) : un lien par
    /// jeu reconnu par Rétrova, au même chemin que dans ses gamelist.xml (« Sous-dossier/Jeu.chd »). ES-DE ne voit
    /// donc que les jeux (rien d'autre des dossiers), avec les mêmes fiches et médias que Rétrova. Rien n'est copié ;
    /// les jeux restés dans iCloud apparaissent aussi (Rétrova les télécharge au lancement).
    @MainActor
    private static func buildROMRoot() -> URL {
        let fm = FileManager.default
        let root = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ESDE-ROMs", isDirectory: true)
        // Ne supprime que des liens et des dossiers créés ici (removeItem ne suit pas les liens).
        try? fm.removeItem(at: root)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        linkTargets = [:]
        guard let library = router?.library else {
            log("Bibliothèque de Rétrova pas encore prête : dossier des jeux vide")
            return root
        }
        removeImportedGamelistsOnce()
        // Fiches de Rétrova écrites avant qu'ES-DE les lise
        GameMetadataStore.shared.flushNow()
        // Noms corrigés (noms_corriges.txt) : appliqués une fois, avant que Rétrova n'ajoute les siens.
        let corrections = readCorrectedNames()
        var corrected = 0
        var linked = 0
        for (console, games) in Dictionary(grouping: library.games, by: { esdeConsole(for: $0) }) {
            if let names = corrections[console.folderName] {
                corrected += applyCorrectedNames(names, console: console, known: Set(games.map(ESDE.relativePath)))
            }
            let dir = root.appendingPathComponent(console.folderName, isDirectory: true)
            for game in games {
                let link = dir.appendingPathComponent(ESDE.relativePath(game))
                try? fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard !fm.fileExists(atPath: link.path),
                      (try? fm.destinationOfSymbolicLink(atPath: link.path)) == nil else { continue }
                if (try? fm.createSymbolicLink(at: link, withDestinationURL: CloudFile.realURL(game.url))) != nil {
                    linkTargets[normalized(link.path)] = game.url
                    linked += 1
                }
            }
            writeRetrovaNames(console: console, games: games)
        }
        // Consoles sans moteur dans Rétrova (ngp, ngpc, lynx…) : leurs dossiers sont montrés tels quels à ES-DE.
        let others = linkOtherConsoles(root: root)
        writeIgnoredReport(others: others)
        if FileManager.default.fileExists(atPath: correctedNamesURL.path) {
            // Gardé sous un autre nom : appliqué une seule fois (un nom scrapé ensuite n'est pas remplacé).
            let done = Storage.documents.appendingPathComponent("noms_corriges_appliques.txt")
            try? FileManager.default.removeItem(at: done)
            try? FileManager.default.moveItem(at: correctedNamesURL, to: done)
            log("Noms corrigés appliqués : \(corrected) jeux (fichier renommé noms_corriges_appliques.txt)")
        }
        // Rétrova relira les gamelist.xml (noms ajoutés ci-dessus) au lieu de garder ses copies en mémoire.
        GameMetadataStore.shared.reloadFromDisk()
        log("Dossier des jeux pour ES-DE : \(linked) jeux de la bibliothèque de Rétrova")
        writeUnscrapedReport(games: library.games)
        return root
    }

    // MARK: Consoles sans moteur dans Rétrova

    /// Noms des consoles d'ES-DE (son es_systems.xml) : forme simplifiée (« sg1000 ») → nom d'ES-DE (« sg-1000 »)
    private static func esdeSystemNames() -> [String: String] {
        guard let binary = frameworkURL,
              let text = try? String(contentsOf: binary.deletingLastPathComponent()
                .appendingPathComponent("esde-data/systems/macos/es_systems.xml"), encoding: .utf8) else { return [:] }
        var names: [String: String] = [:]
        var rest = text[...]
        while let start = rest.range(of: "<name>"), let end = rest.range(of: "</name>", range: start.upperBound..<rest.endIndex) {
            let name = String(rest[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespaces)
            names[name.lowercased().filter { $0.isLetter || $0.isNumber }] = name
            rest = rest[end.upperBound...]
        }
        return names
    }

    /// Dossiers de console que Rétrova ne connaît pas mais ES-DE oui (même règle de noms qu'ES-DE : le nom du
    /// dossier). Dans le dossier local ROMs et dans chaque dossier lié : le dossier lui-même, ses sous-dossiers
    /// ou un niveau plus bas. Un lien vers le dossier entier : ES-DE y voit les jeux comme sur Android.
    @MainActor
    private static func linkOtherConsoles(root: URL) -> [(system: String, url: URL)] {
        let systems = esdeSystemNames()
        guard !systems.isEmpty else { return [] }
        let fm = FileManager.default
        var roots = [Storage.roms]
        roots += LinkedFolders.sources.filter { !$0.isFile && $0.console == nil }.map(\.url)
        func subfolders(_ dir: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        }
        func system(of folder: URL) -> String? {
            let name = folder.lastPathComponent
            guard Console.forFolder(named: name) == nil, !LinkedFolders.isIgnoredFolder(name) else { return nil }
            return systems[name.lowercased().filter { $0.isLetter || $0.isNumber }]
        }
        var linked: [(system: String, url: URL)] = []
        func link(_ folder: URL, as name: String) {
            let target = root.appendingPathComponent(name, isDirectory: true)
            guard !fm.fileExists(atPath: target.path), (try? fm.destinationOfSymbolicLink(atPath: target.path)) == nil else {
                log("Dossier \(folder.lastPathComponent) : la console \(name) a déjà un dossier pour ES-DE")
                return
            }
            if (try? fm.createSymbolicLink(at: target, withDestinationURL: folder)) != nil {
                linked.append((system: name, url: folder))
            }
        }
        for base in roots {
            if let name = system(of: base) { link(base, as: name); continue }
            for child in subfolders(base) {
                if let name = system(of: child) {
                    link(child, as: name)
                } else if Console.forFolder(named: child.lastPathComponent) == nil {
                    for grandChild in subfolders(child) {
                        if let name = system(of: grandChild) { link(grandChild, as: name) }
                    }
                }
            }
        }
        if !linked.isEmpty {
            log("Consoles sans moteur montrées à ES-DE : " + linked.map(\.system).joined(separator: ", "))
        }
        return linked
    }

    /// Fichiers › Rétrova › logs › dossiers_ignores.txt : ce que Rétrova ne montre pas comme jeux, pour ne rien
    /// rater (dossier au nom de console inconnu, fichiers d'un format non reconnu), et les consoles sans moteur.
    @MainActor
    private static func writeIgnoredReport(others: [(system: String, url: URL)]) {
        var consoleFolders: [(console: Console, url: URL, linked: Bool)] = []
        var unknown: [URL] = []
        let otherPaths = Set(others.map { $0.url.standardizedFileURL.path })
        for source in LinkedFolders.sources where !source.isFile {
            consoleFolders += LinkedFolders.consoleFolders(in: source).map { (console: $0.console, url: $0.url, linked: true) }
            if source.console == nil {
                unknown += LinkedFolders.unknownFolders(in: source.url).map { source.url.appendingPathComponent($0) }
            }
        }
        consoleFolders += LinkedFolders.consoleFolders(in: Storage.roms).map { (console: $0.console, url: $0.url, linked: false) }
        unknown += LinkedFolders.unknownFolders(in: Storage.roms).map { Storage.roms.appendingPathComponent($0) }
        unknown.removeAll { otherPaths.contains($0.standardizedFileURL.path) || LinkedFolders.isIgnoredFolder($0.lastPathComponent) }
        let url = Storage.documents.appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent("dossiers_ignores.txt")
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            /// Fichiers d'un dossier et de ses sous-dossiers (sans les dossiers ignorés : médias, BIOS…)
            func files(in dir: URL) -> [URL] {
                var result: [URL] = []
                guard let walker = fm.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                 options: [.skipsHiddenFiles]) else { return result }
                for case let item as URL in walker {
                    if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                        if LinkedFolders.isIgnoredFolder(item.lastPathComponent) { walker.skipDescendants() }
                        continue
                    }
                    result.append(item)
                }
                return result
            }
            func byExtension(_ list: [URL]) -> String {
                var counts: [String: Int] = [:]
                for file in list { counts[file.pathExtension.isEmpty ? "(sans extension)" : "." + file.pathExtension.lowercased(), default: 0] += 1 }
                return counts.sorted { $0.value > $1.value }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
            }
            var out = "# Rétrova — dossiers et fichiers que Rétrova ne montre pas comme jeux, le "
                + DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short) + "\n"
            out += "\n## Consoles sans moteur dans Rétrova : visibles dans ES-DE (jeux scrapables, pas encore jouables)\n"
            out += others.isEmpty ? "(aucune)\n" : others.map { "\($0.system) ← \($0.url.path) : \(files(in: $0.url).count) fichiers" }
                .joined(separator: "\n") + "\n"
            out += "\n## Dossiers ignorés : nom de console inconnu de Rétrova et d'ES-DE (renommez-les avec le nom d'ES-DE)\n"
            out += unknown.isEmpty ? "(aucun)\n" : unknown.map { "\($0.path) : \(byExtension(files(in: $0)))" }
                .joined(separator: "\n") + "\n"
            out += "\n## Fichiers ignorés dans les dossiers de console (format non reconnu par Rétrova)\n"
            var anyIgnored = false
            for folder in consoleFolders {
                var accepted = folder.console.extensions
                if folder.linked && !folder.console.keepsArchives { accepted.formUnion(["zip", "7z"]) }
                let skipped = files(in: folder.url).filter {
                    let ext = CloudFile.realURL($0).pathExtension.lowercased()
                    return !accepted.contains(ext) && !["xml", "txt", "nfo", "jpg", "jpeg", "png", "pdf", "md"].contains(ext)
                }
                guard !skipped.isEmpty else { continue }
                anyIgnored = true
                out += "\(folder.console.folderName) ← \(folder.url.path) : \(byExtension(skipped))\n"
            }
            if !anyIgnored { out += "(aucun)\n" }
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(out.utf8).write(to: url, options: .atomic)
        }
    }

    // MARK: Jeux non scrapés et noms corrigés

    /// Noms corrigés à appliquer (Fichiers › Rétrova) : même format que la liste des jeux non scrapés,
    /// « psx/Sous-dossier/Jeu.chd = Vrai nom », une ligne par jeu, lignes « # » ignorées.
    static var correctedNamesURL: URL { Storage.documents.appendingPathComponent("noms_corriges.txt") }
    /// Liste des jeux sans fiche (Fichiers › Rétrova › logs, à côté du journal d'ES-DE)
    static var unscrapedReportURL: URL {
        Storage.documents.appendingPathComponent("logs", isDirectory: true).appendingPathComponent("jeux_non_scrapes.txt")
    }

    /// noms_corriges.txt : dossier de la console → (chemin du jeu → nom)
    private static func readCorrectedNames() -> [String: [String: String]] {
        guard let text = try? String(contentsOf: correctedNamesURL, encoding: .utf8) else { return [:] }
        var result: [String: [String: String]] = [:]
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"),
                  let separator = line.range(of: " = ") ?? line.range(of: "=") else { continue }
            var path = line[..<separator.lowerBound].trimmingCharacters(in: .whitespaces)
            let name = line[separator.upperBound...].trimmingCharacters(in: .whitespaces)
            if path.hasPrefix("./") { path.removeFirst(2) }
            guard !name.isEmpty, let slash = path.firstIndex(of: "/") else { continue }
            let relative = String(path[path.index(after: slash)...])
            guard !relative.isEmpty else { continue }
            result[String(path[..<slash]), default: [:]][relative] = name
        }
        return result
    }

    /// Nom corrigé écrit dans gamelist.xml (le même fichier pour Rétrova et ES-DE), à la place de l'ancien.
    /// Un dossier qui ne contient que ce jeu (lien de dossier d'ES-DE) prend aussi ce nom.
    private static func applyCorrectedNames(_ names: [String: String], console: Console, known: Set<String>) -> Int {
        let url = ESDE.gamelistURL(console)
        var list = Gamelist.read(url)
        var count = 0
        for (relative, name) in names where known.contains(relative) {
            if let position = list.index[relative] {
                list.entries[position].set("name", name)
            } else {
                list.entries.append(GamelistEntry(tag: "game", fields: [
                    .init(name: "path", value: "./" + relative), .init(name: "name", value: name)]))
            }
            if let slash = relative.firstIndex(of: "/") {
                let folder = String(relative[..<slash])
                let rest = String(relative[relative.index(after: slash)...])
                for position in list.entries.indices where list.entries[position].tag == "folder"
                    && list.entries[position].path == folder
                    && list.entries[position].value("folderlink").map(Gamelist.normalize) == rest {
                    list.entries[position].set("name", name)
                }
            }
            count += 1
        }
        if count > 0 {
            list.reindex()
            list.write(to: url)
        }
        return count
    }

    /// Jeux sans fiche (sans description, comme le choix « sans métadonnées » du scraper d'ES-DE) : un par ligne,
    /// au format de noms_corriges.txt. Écrit en arrière-plan à l'ouverture et à la fermeture d'ES-DE.
    @MainActor
    private static func writeUnscrapedReport(games: [Game]) {
        var perConsole: [(console: Console, games: [(relative: String, title: String)])] = []
        for (console, list) in Dictionary(grouping: games, by: \.console) {
            perConsole.append((console: console, games: list.map { (relative: ESDE.relativePath($0), title: $0.title) }))
        }
        perConsole.sort { $0.console.folderName < $1.console.folderName }
        let url = unscrapedReportURL
        DispatchQueue.global(qos: .utility).async {
            var body = ""
            var total = 0
            var neverScraped: [String] = []
            for (console, games) in perConsole {
                let list = Gamelist.read(ESDE.gamelistURL(console))
                var lines: [String] = []
                for game in games.sorted(by: { $0.relative.localizedStandardCompare($1.relative) == .orderedAscending }) {
                    let entry = list.index[game.relative].map { list.entries[$0] }
                    guard entry?.value("desc") == nil else { continue }
                    let stem = ((game.relative as NSString).lastPathComponent as NSString).deletingPathExtension
                    let name = entry?.value("name") ?? (game.title.isEmpty ? stem : game.title)
                    lines.append("\(console.folderName)/\(game.relative) = \(name)")
                }
                guard !lines.isEmpty else { continue }
                // Console pas encore scrapée (aucun jeu avec une fiche) : une ligne, pas le détail.
                if lines.count == games.count {
                    neverScraped.append("# \(console.folderName) — \(console.name) : \(games.count) jeux, pas encore scrapée")
                    continue
                }
                total += lines.count
                body += "\n## \(console.folderName) — \(console.name) : \(lines.count) jeux sans fiche sur \(games.count)\n"
                    + lines.joined(separator: "\n") + "\n"
            }
            if !neverScraped.isEmpty {
                body += "\n## Consoles pas encore scrapées (rien à corriger ici)\n" + neverScraped.joined(separator: "\n") + "\n"
            }
            let date = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short)
            let head = """
            # Rétrova — jeux restés sans fiche dans les consoles déjà scrapées : \(total) jeux, le \(date)
            # Pour corriger un nom : remplacez ce qui suit « = » par le vrai titre du jeu. Gardez seulement les lignes
            # corrigées et enregistrez le fichier sous Fichiers › Rétrova › noms_corriges.txt. À la prochaine ouverture
            # d'ES-DE, les noms sont appliqués ; ensuite, dans ES-DE : scraper « sans métadonnées ».

            """
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data((head + body).utf8).write(to: url, options: .atomic)
            DispatchQueue.main.async { log("Jeux sans fiche : \(total) (logs/jeux_non_scrapes.txt)") }
        }
    }

    /// Noms de Rétrova dans gamelist.xml (le même fichier pour Rétrova et ES-DE), seulement là où il n'y a encore
    /// rien : un jeu dont le nom de fichier n'est pas son titre (« 0101 Sonic », « aof.zip »…), et un dossier qui ne
    /// contient qu'un jeu (« 101/ », « # ART OF FIGHTING #/ ») : il prend le nom du jeu et le lance directement
    /// (lien de dossier d'ES-DE). Un nom déjà présent (scrapé dans ES-DE ou Rétrova) n'est jamais remplacé.
    private static func writeRetrovaNames(console: Console, games: [Game]) {
        let url = ESDE.gamelistURL(console)
        var list = Gamelist.read(url)
        var changed = false
        var byPath: [String: Game] = [:]
        var perFolder: [String: [String]] = [:]
        for game in games {
            let relative = ESDE.relativePath(game)
            byPath[relative] = game
            if let slash = relative.firstIndex(of: "/") {
                perFolder[String(relative[..<slash]), default: []].append(relative)
            }
        }
        // Fiche déjà là (ES-DE l'a créée) mais sans nom, ou avec le nom du fichier tel quel (« 021.Sonic ») : titre propre
        for (relative, game) in byPath {
            guard let position = list.index[relative], !game.title.isEmpty else { continue }
            let stem = ((relative as NSString).lastPathComponent as NSString).deletingPathExtension
            let current = list.entries[position].value("name")
            // Nom venant seulement du fichier (ou d'une ancienne version de Rétrova) : remplacé par le titre identifié
            if let current, game.title != current, IdentificationStore.shared.record(forKey: game.key) != nil,
               current == stem || current == Game.fileTitle(url: game.url, console: game.console)
                || Game.stripNumbering(current) != current {
                list.entries[position].set("name", game.title)
                changed = true
                continue
            }
            // Aussi un nom resté numéroté (« 021.Sonic… ») : seul le numéro est retiré, le reste du nom est gardé
            if let current, current != stem, Game.stripNumbering(current) != current {
                list.entries[position].set("name", Game.stripNumbering(current))
                changed = true
                continue
            }
            guard game.title != stem, current == nil || current == stem else { continue }
            list.entries[position].set("name", game.title)
            changed = true
        }
        for (relative, game) in byPath where list.index[relative] == nil {
            let stem = ((relative as NSString).lastPathComponent as NSString).deletingPathExtension
            guard !game.title.isEmpty, game.title != stem else { continue }
            list.entries.append(GamelistEntry(tag: "game", fields: [
                .init(name: "path", value: "./" + relative), .init(name: "name", value: game.title)]))
            changed = true
        }
        let folders = Set(list.entries.filter { $0.tag == "folder" }.compactMap(\.path))
        for (folder, paths) in perFolder where paths.count == 1 && !folders.contains(folder) {
            guard let game = byPath[paths[0]], !game.title.isEmpty else { continue }
            list.entries.append(GamelistEntry(tag: "folder", fields: [
                .init(name: "path", value: "./" + folder), .init(name: "name", value: game.title),
                .init(name: "folderlink", value: String(paths[0].dropFirst(folder.count + 1)))]))
            changed = true
        }
        log("Noms ES-DE \(console.folderName) : \(changed ? "gamelist.xml mis à jour" : "rien à changer") (\(games.count) jeux, \(list.entries.count) fiches)")
        if changed {
            list.reindex()
            list.write(to: url)
        }
    }

    /// Le build 205 recopiait les gamelist.xml rangés avec les jeux (EasyRoms : noms en chinois). Une fois : ceux
    /// qui sont restés identiques à l'original (jamais modifiés par ES-DE ni Rétrova) sont retirés.
    private static func removeImportedGamelistsOnce() {
        let key = "retrova.esde.importedGamelistsRemoved"
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        let fm = FileManager.default
        for source in LinkedFolders.sources where !source.isFile {
            for (console, folder) in LinkedFolders.consoleFolders(in: source) {
                let original = folder.appendingPathComponent("gamelist.xml")
                let copy = ESDE.gamelistURL(console)
                guard let a = try? Data(contentsOf: original), let b = try? Data(contentsOf: copy), a == b else { continue }
                try? fm.removeItem(at: copy)
                log("gamelist.xml recopié retiré pour \(console.folderName) (noms d'EasyRoms)")
            }
        }
    }

    /// Chemins (vus par ES-DE) des jeux que la bibliothèque de Rétrova marque « dans le nuage » : le lien direct
    /// du jeu, ou le lien de son dossier suivi du reste du chemin.
    @MainActor
    private static func cloudLinkPaths() -> [String] {
        guard let games = router?.library.games else { return [] }
        var linkFor: [String: String] = [:]
        for (link, target) in linkTargets { linkFor[normalized(target.path)] = link }
        var paths: [String] = []
        for game in games where game.inCloud {
            var probe = normalized(game.url.path)
            var rest: [String] = []
            while probe.count > 1 {
                if let link = linkFor[probe] {
                    paths.append(rest.reversed().reduce(link) { $0 + "/" + $1 })
                    break
                }
                rest.append((probe as NSString).lastPathComponent)
                probe = (probe as NSString).deletingLastPathComponent
            }
        }
        log("Jeux dans iCloud signalés à ES-DE : \(paths.count)")
        return paths
    }

    /// Même chemin écrit avec ou sans « /private » au début
    private static func normalized(_ path: String) -> String {
        let p = (path as NSString).standardizingPath
        return p.hasPrefix("/private/") ? String(p.dropFirst("/private".count)) : p
    }

    /// Chemin donné par ES-DE → jeu de Rétrova : par le lien créé ci-dessus (y compris dans un sous-dossier
    /// lié), sinon par la fin du chemin.
    @MainActor
    private static func findGame(path: String, library: GameLibrary) -> Game? {
        var target: URL?
        var probe = normalized(path)
        var rest: [String] = []
        // Lien direct, ou lien d'un dossier (jeu rangé dans un sous-dossier).
        while target == nil, probe.count > 1 {
            if let base = linkTargets[probe] {
                target = rest.reversed().reduce(base) { $0.appendingPathComponent($1) }
                break
            }
            rest.append((probe as NSString).lastPathComponent)
            probe = (probe as NSString).deletingLastPathComponent
        }
        if let target {
            let wanted = normalized(target.path)
            if let game = library.games.first(where: { normalized($0.url.path) == wanted }) { return game }
        }
        // Repli : même console et même nom de fichier
        let tail = "/" + (path as NSString).lastPathComponent
        let folder = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return library.games.first { $0.url.path.hasSuffix(tail) && $0.console.folderName == folder }
            ?? library.games.first { $0.url.path.hasSuffix(tail) }
    }

    /// Fichiers › Rétrova › Journaux › esde.log (le journal détaillé d'ES-DE est dans logs/es_log.txt)
    static func log(_ line: String) {
        let folder = Storage.logs
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("esde.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let data = Data("\(stamp) \(line)\n".utf8)
        if let file = try? FileHandle(forWritingTo: url) {
            file.seekToEndOfFile()
            file.write(data)
            try? file.close()
        } else {
            try? data.write(to: url)
        }
    }
}

/// Fonction C donnée à ES-DE : appelée sur le fil principal, depuis la boucle d'ES-DE.
private let esdeLauncher: ESDEBridge.Launcher = { path, system in
    let file = path.map { String(cString: $0) } ?? ""
    let name = system.map { String(cString: $0) } ?? ""
    MainActor.assumeIsolated { ESDEBridge.launch(path: file, system: name) }
}

/// Fonction C donnée à ES-DE : « Retour à Rétrova » (ES-DE vient de se mettre en pause).
private let esdeHome: ESDEBridge.Home = {
    MainActor.assumeIsolated { ESDEBridge.wentHome() }
}

/// Écran noir du démarrage sur ES-DE : Rétrova ne se montre pas avant ES-DE.
@MainActor
final class ESDEStartupCover: ObservableObject {
    static let shared = ESDEStartupCover()
    @Published var visible: Bool

    private init() {
        let defaults = UserDefaults.standard
        visible = ESDEBridge.available
            && (defaults.object(forKey: ESDEBridge.startupKey) as? Bool ?? true)
            && !defaults.bool(forKey: "retrova.esde.startupPending")
        // Sécurité : jamais plus de 20 s d'écran noir, même si ES-DE ne s'ouvre pas.
        if visible {
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.hide() }
        }
    }

    func hide() {
        guard visible else { return }
        withAnimation(.easeOut(duration: 0.2)) { visible = false }
    }
}

struct ESDEStartupCoverView: View {
    @ObservedObject private var cover = ESDEStartupCover.shared

    var body: some View {
        if cover.visible {
            Color.black.ignoresSafeArea().allowsHitTesting(true)
        }
    }
}
