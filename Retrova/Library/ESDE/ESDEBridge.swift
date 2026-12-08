import Foundation
import UIKit

/// Le vrai ES-DE (moteur d'origine, MIT) dans Rétrova : ESDEKit.framework, chargé seulement quand on l'ouvre.
/// ES-DE s'affiche par-dessus Rétrova avec ses thèmes, ses menus et ses réglages ; « Quitter ES-DE » rend la
/// main à Rétrova. Il lit les mêmes dossiers : ROMs, gamelists, downloaded_media et themes.
enum ESDEBridge {
    private typealias Run = @convention(c) () -> Int32
    fileprivate typealias Launcher = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void
    private typealias SetLauncher = @convention(c) (Launcher) -> Void
    private typealias GameEnded = @convention(c) (Int32) -> Void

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
        guard let url = frameworkURL else { log("ESDEKit.framework absent de l'appli"); return }
        guard let handle = dlopen(url.path, RTLD_NOW) else {
            log("Chargement impossible : " + String(cString: dlerror()))
            return
        }
        guard let symbol = dlsym(handle, "retrova_esde_run") else {
            log("retrova_esde_run introuvable")
            return
        }
        let run = unsafeBitCast(symbol, to: Run.self)
        if let setLauncher = dlsym(handle, "retrova_esde_set_launcher") {
            unsafeBitCast(setLauncher, to: SetLauncher.self)(esdeLauncher)
        }
        gameEnded = dlsym(handle, "retrova_esde_game_ended").map { unsafeBitCast($0, to: GameEnded.self) }
        running = true
        MainActor.assumeIsolated { MenuTouchController.shared.handOver(true) }
        log("Ouverture d'ES-DE")
        // Lancé par la boucle principale elle-même (et non par la file principale de GCD) : pendant qu'ES-DE
        // tourne, Rétrova continue de recevoir ses tâches de fond. Le menu de Rétrova se referme d'abord.
        RunLoop.main.perform {
            let result = run()
            log("ES-DE refermé (code \(result))")
            running = false
            MainActor.assumeIsolated { MenuTouchController.shared.handOver(false) }
        }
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
        watcher = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { timer in
            MainActor.assumeIsolated {
                guard let router = ESDEBridge.router else { timer.invalidate(); finish(2); return }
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
                launchIdle += 0.25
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

    /// Chemin donné par ES-DE (…/Documents/ROMs/psx/jeu.cue) → jeu de Rétrova, par la fin du chemin
    /// (le début peut différer : /private/var ou /var).
    @MainActor
    private static func findGame(path: String, library: GameLibrary) -> Game? {
        guard let range = path.range(of: "/ROMs/", options: .backwards) else { return nil }
        let tail = "/ROMs/" + path[range.upperBound...]
        return library.games.first { $0.url.path.hasSuffix(tail) }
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
