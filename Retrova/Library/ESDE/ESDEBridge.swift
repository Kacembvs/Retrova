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

    /// Réglages de Rétrova pour ES-DE
    static let startupKey = "retrova.esde.startup"         // Rétrova s'ouvre sur ES-DE (oui par défaut)
    static let fullscreenKey = "retrova.esde.fullscreen"   // ES-DE jusqu'aux bords de l'écran (non par défaut)
    /// Ouverture d'ES-DE en cours : s'il se ferme brutalement dans les 15 s, Rétrova ne le rouvrira pas toute seule
    private static let pendingKey = "retrova.esde.startupPending"
    private static var hideWindow: Action?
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

    static func open() {
        guard !running else { return }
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
        let romRoot = buildROMRoot()
        if let setROMs = dlsym(handle, "retrova_esde_set_rom_directory") {
            romRoot.path.withCString { unsafeBitCast(setROMs, to: SetText.self)($0) }
        }
        // Jeux restés dans iCloud : badge « cloud » dans ES-DE. Rétrova le sait déjà (sa bibliothèque).
        if let setCloud = dlsym(handle, "retrova_esde_set_cloud_games") {
            let list = MainActor.assumeIsolated { cloudLinkPaths() }.joined(separator: "\n")
            list.withCString { unsafeBitCast(setCloud, to: SetText.self)($0) }
        }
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
                }
                followDeviceOrientation()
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { open() }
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
            finish(1)
            return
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
        log("Retour dans ES-DE (code \(code))")
        MenuTouchController.shared.handOver(true)
        gameEnded?(code)
    }

    // MARK: Dossier des jeux vu par ES-DE

    /// Lien créé pour ES-DE → vrai fichier de jeu (dans Rétrova ou dans iCloud)
    private static var linkTargets: [String: URL] = [:]

    /// ES-DE ne lit qu'un seul dossier de jeux, avec un sous-dossier par console (psx, snes…). Rétrova, elle,
    /// a ses jeux dans Documents/ROMs et dans des dossiers liés (iCloud…). On construit donc un dossier
    /// (Application Support/ESDE-ROMs, invisible dans Fichiers) avec, pour chaque console, des liens vers
    /// chaque jeu de toutes les sources. Rien n'est copié ; les jeux restés dans iCloud apparaissent aussi
    /// (Rétrova les télécharge au lancement, comme depuis sa bibliothèque).
    private static func buildROMRoot() -> URL {
        let fm = FileManager.default
        let root = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ESDE-ROMs", isDirectory: true)
        // Ne supprime que des liens et des dossiers créés ici (removeItem ne suit pas les liens).
        try? fm.removeItem(at: root)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        linkTargets = [:]
        var linked = 0
        for console in Console.allCases {
            var folders: [URL] = []
            var files: [URL] = []
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: console.gamesDir.path, isDirectory: &isDir), isDir.boolValue {
                folders.append(console.gamesDir)
            }
            for source in LinkedFolders.sources {
                if source.isFile {
                    if source.console == console { files.append(source.url) }
                    continue
                }
                for (found, url) in LinkedFolders.consoleFolders(in: source) where found == console {
                    folders.append(url)
                }
            }
            for folder in folders {
                let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
                files += items
                importGamelist(from: folder, system: console.folderName)
            }
            guard !files.isEmpty else { continue }
            let dir = root.appendingPathComponent(console.folderName, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for item in files {
                // Fichier encore dans iCloud (« .Jeu.chd.icloud ») : lien sous son vrai nom.
                let target = CloudFile.realURL(item)
                let name = target.lastPathComponent
                guard !name.hasPrefix("."), !LinkedFolders.isIgnoredFolder(name),
                      name.lowercased() != "gamelist.xml" else { continue }
                let link = dir.appendingPathComponent(name)
                guard !fm.fileExists(atPath: link.path),
                      (try? fm.destinationOfSymbolicLink(atPath: link.path)) == nil else { continue }
                if (try? fm.createSymbolicLink(at: link, withDestinationURL: target)) != nil {
                    linkTargets[normalized(link.path)] = target
                    linked += 1
                }
            }
        }
        log("Dossier des jeux pour ES-DE : \(linked) entrées (\(LinkedFolders.sources.count) source(s) liée(s))")
        return root
    }

    /// gamelist.xml rangé avec les jeux (dans un dossier iCloud, par exemple) : ES-DE ne lit que
    /// Documents/gamelists/<console>/gamelist.xml. On le reprend s'il n'y en a pas encore (rien n'est écrasé ;
    /// le fichier d'origine reste en place).
    private static func importGamelist(from folder: URL, system: String) {
        let fm = FileManager.default
        let source = folder.appendingPathComponent("gamelist.xml")
        let dir = Storage.documents.appendingPathComponent("gamelists/\(system)", isDirectory: true)
        let target = dir.appendingPathComponent("gamelist.xml")
        guard fm.fileExists(atPath: source.path), !fm.fileExists(atPath: target.path) else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if (try? fm.copyItem(at: source, to: target)) != nil {
            log("gamelist.xml repris pour \(system)")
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
