import Foundation
import UIKit

/// Le vrai ES-DE (moteur d'origine, MIT) dans Rétrova : ESDEKit.framework, chargé seulement quand on l'ouvre.
/// ES-DE s'affiche par-dessus Rétrova avec ses thèmes, ses menus et ses réglages ; « Quitter ES-DE » rend la
/// main à Rétrova. Il lit les mêmes dossiers : ROMs, gamelists, downloaded_media et themes.
enum ESDEBridge {
    private typealias Run = @convention(c) () -> Int32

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
