import UIKit

/// Le moteur Xbox 360 (Xenia, dans sa version iPhone XeniOS) intégré à Rétrova (X360Kit.framework, chargé à la demande).
///
/// Construit par scripts/build_x360_kit.sh, sans l'interface de XeniOS ; il expose des fonctions C `retrova_x360_*`
/// (x360kit/RetrovaX360Host.mm). Sa zone de code se prépare au démarrage du premier jeu, script JIT attaché, puis
/// reste prête toute la session. Le moteur demande iOS 26.
enum X360Kit {
    static let frameworkName = "X360Kit"

    static let isEmbedded: Bool = {
        guard #available(iOS 26.0, *) else { return false }
        return EngineLibrary.binaryPath(framework: frameworkName) != nil
    }()

    /// Étapes du moteur (ordre de `Stage` dans RetrovaX360Host.mm)
    enum Stage: Int32 { case idle = 0, preparing, firmware, package, booting, running, stopping, failed }

    typealias Progress = (@convention(c) (UnsafeMutableRawPointer?, Float) -> Bool)?

    struct API {
        let gameView: @convention(c) () -> UnsafeMutableRawPointer?
        let jitReady: @convention(c) (UnsafeMutablePointer<CChar>?, UInt32) -> Bool
        let jitKept: @convention(c) () -> Bool
        let boot: @convention(c) (UnsafePointer<CChar>) -> Void
        let stop: @convention(c) () -> Void
        let setPaused: @convention(c) (Bool) -> Void
        let stage: @convention(c) () -> Int32
        let lastError: @convention(c) (UnsafeMutablePointer<CChar>, UInt32) -> Void
        let isRunning: @convention(c) () -> Bool
        let isIdle: @convention(c) () -> Bool
        let frameNumber: @convention(c) () -> UInt64
        let setButton: @convention(c) (UInt32, Bool) -> Void
        let setTrigger: @convention(c) (Int32, Float) -> Void
        let setStick: @convention(c) (Int32, Float, Float) -> Void
        let setSetting: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>) -> Void
        let commitSettings: @convention(c) () -> Void
        let compress: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, Progress, UnsafeMutableRawPointer?,
                                      UnsafeMutablePointer<CChar>, UInt32) -> Bool
    }

    private(set) static var api: API?
    private(set) static var loadError: String?

    /// Zone de code déjà préparée dans cette session : le script JIT n'est plus nécessaire
    static var jitKept: Bool { api?.jitKept() ?? false }

    /// Fil principal
    static func load() -> API? {
        if let api { return api }
        guard loadError == nil else { return nil }
        guard isEmbedded else {
            loadError = "Le moteur Xbox 360 n'est pas inclus dans cette version de Rétrova, ou cet appareil n'a pas iOS 26."
            return nil
        }
        do {
            let lib = try EngineLibrary(framework: frameworkName)
            let loaded = API(gameView: try lib.symbol("retrova_x360_game_view"),
                             jitReady: try lib.symbol("retrova_x360_jit_ready"),
                             jitKept: try lib.symbol("retrova_x360_jit_kept"),
                             boot: try lib.symbol("retrova_x360_boot"),
                             stop: try lib.symbol("retrova_x360_stop"),
                             setPaused: try lib.symbol("retrova_x360_set_paused"),
                             stage: try lib.symbol("retrova_x360_stage"),
                             lastError: try lib.symbol("retrova_x360_last_error"),
                             isRunning: try lib.symbol("retrova_x360_is_running"),
                             isIdle: try lib.symbol("retrova_x360_is_idle"),
                             frameNumber: try lib.symbol("retrova_x360_frame_number"),
                             setButton: try lib.symbol("retrova_x360_set_button"),
                             setTrigger: try lib.symbol("retrova_x360_set_trigger"),
                             setStick: try lib.symbol("retrova_x360_set_stick"),
                             setSetting: try lib.symbol("retrova_x360_set_setting"),
                             commitSettings: try lib.symbol("retrova_x360_commit_settings"),
                             compress: try lib.symbol("retrova_x360_compress"))
            api = loaded
            return loaded
        } catch let error as EngineLibrary.LoadError {
            loadError = error.message(engine: "Le moteur Xbox 360")
        } catch {
            loadError = error.localizedDescription
        }
        return nil
    }

    /// Données du moteur : profil, sauvegardes, effets préparés, réglages (Fichiers › Rétrova › xenia)
    static var home: URL { Storage.documents.appendingPathComponent("xenia", isDirectory: true) }

    /// Bouton Rétrova → bouton de la manette Xbox 360 (masques XInput). Gâchettes à part : elles sont analogiques
    static func padButton(_ button: Int) -> UInt32? {
        guard let position = RetrovaPadButton(rawValue: button) else { return nil }
        switch position {
        case .up: return 0x1
        case .down: return 0x2
        case .left: return 0x4
        case .right: return 0x8
        case .start: return 0x10
        case .select: return 0x20      // Back
        case .thumbL: return 0x40
        case .thumbR: return 0x80
        case .shoulderL: return 0x100  // LB
        case .shoulderR: return 0x200  // RB
        case .faceBottom: return 0x1000 // A
        case .faceRight: return 0x2000  // B
        case .faceLeft: return 0x4000   // X
        case .faceTop: return 0x8000    // Y
        default: return nil
        }
    }
}
