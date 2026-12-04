import UIKit

/// Le moteur PS2 ARMSX2 intégré à Rétrova (ARMSX2iOS.framework, chargé à la demande comme les cœurs libretro).
///
/// Le framework est construit par scripts/build_armsx2_kit.sh : c'est PCSX2 pour iPhone avec sa couche iOS,
/// sans l'interface de l'app ARMSX2. Il expose des fonctions C `retrova_ps2_*` (voir ps2kit/RetrovaPS2Host.mm).
enum PS2Kit {
    static let frameworkName = "ARMSX2iOS"

    /// Fichier du framework dans l'app, s'il fait partie de cette version (le contenu de l'app ne change pas)
    static let binaryPath: String? = {
        guard let dir = Bundle.main.privateFrameworksPath else { return nil }
        let path = "\(dir)/\(frameworkName).framework/\(frameworkName)"
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }()

    /// Le moteur PS2 fait partie de cette version de Rétrova
    static var isEmbedded: Bool { binaryPath != nil }

    /// Fonctions du framework, résolues une seule fois
    struct API {
        let prepare: @convention(c) (UnsafeMutableRawPointer?) -> Bool
        let gameView: @convention(c) () -> UnsafeMutableRawPointer?
        let useBIOS: @convention(c) (UnsafePointer<CChar>) -> Bool
        let biosDirectory: @convention(c) () -> UnsafePointer<CChar>?
        let boot: @convention(c) (UnsafePointer<CChar>) -> Void
        let stop: @convention(c) () -> Void
        let setPaused: @convention(c) (Bool) -> Void
        let isRunning: @convention(c) () -> Bool
        let setButton: @convention(c) (Int32, Bool) -> Void
        let setStick: @convention(c) (Int32, Float, Float) -> Void
        let saveState: @convention(c) (UnsafePointer<CChar>, (@convention(c) (Bool, UnsafeMutableRawPointer?) -> Void)?, UnsafeMutableRawPointer?) -> Void
        let loadState: @convention(c) (UnsafePointer<CChar>, (@convention(c) (Bool, UnsafeMutableRawPointer?) -> Void)?, UnsafeMutableRawPointer?) -> Void
        let frameNumber: @convention(c) () -> UInt64
        let fps: @convention(c) () -> Float
        let speed: @convention(c) () -> Float
        let setSpeed: @convention(c) (Int32) -> Void
        let capture: @convention(c) ((@convention(c) (UnsafeRawPointer?, UInt, UnsafeMutableRawPointer?) -> Void)?, UnsafeMutableRawPointer?) -> Void
        let setSetting: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>) -> Void
        let applySettings: @convention(c) () -> Void
        let isIdle: @convention(c) () -> Bool
    }

    /// Erreur de chargement, à montrer telle quelle au joueur
    private(set) static var loadError: String?

    /// Charge le framework au premier appel ; nil si absent ou incomplet (voir `loadError`)
    static let api: API? = {
        guard let path = binaryPath else {
            loadError = "Le moteur PS2 n'est pas inclus dans cette version de Rétrova."
            return nil
        }
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            loadError = "Le moteur PS2 n'a pas pu être chargé : \(String(cString: dlerror()))"
            return nil
        }
        func symbol<T>(_ name: String, _: T.Type) -> T? {
            guard let pointer = dlsym(handle, name) else {
                loadError = "Le moteur PS2 est incomplet (fonction \(name) absente)."
                return nil
            }
            return unsafeBitCast(pointer, to: T.self)
        }
        guard let prepare = symbol("retrova_ps2_prepare", (@convention(c) (UnsafeMutableRawPointer?) -> Bool).self),
              let gameView = symbol("retrova_ps2_game_view", (@convention(c) () -> UnsafeMutableRawPointer?).self),
              let useBIOS = symbol("retrova_ps2_use_bios", (@convention(c) (UnsafePointer<CChar>) -> Bool).self),
              let biosDirectory = symbol("retrova_ps2_bios_directory", (@convention(c) () -> UnsafePointer<CChar>?).self),
              let boot = symbol("retrova_ps2_boot", (@convention(c) (UnsafePointer<CChar>) -> Void).self),
              let stop = symbol("retrova_ps2_stop", (@convention(c) () -> Void).self),
              let setPaused = symbol("retrova_ps2_set_paused", (@convention(c) (Bool) -> Void).self),
              let isRunning = symbol("retrova_ps2_is_running", (@convention(c) () -> Bool).self),
              let setButton = symbol("retrova_ps2_set_button", (@convention(c) (Int32, Bool) -> Void).self),
              let setStick = symbol("retrova_ps2_set_stick", (@convention(c) (Int32, Float, Float) -> Void).self),
              let saveState = symbol("retrova_ps2_save_state", (@convention(c) (UnsafePointer<CChar>, (@convention(c) (Bool, UnsafeMutableRawPointer?) -> Void)?, UnsafeMutableRawPointer?) -> Void).self),
              let loadState = symbol("retrova_ps2_load_state", (@convention(c) (UnsafePointer<CChar>, (@convention(c) (Bool, UnsafeMutableRawPointer?) -> Void)?, UnsafeMutableRawPointer?) -> Void).self),
              let frameNumber = symbol("retrova_ps2_frame_number", (@convention(c) () -> UInt64).self),
              let fps = symbol("retrova_ps2_fps", (@convention(c) () -> Float).self),
              let speed = symbol("retrova_ps2_speed", (@convention(c) () -> Float).self),
              let setSpeed = symbol("retrova_ps2_set_speed", (@convention(c) (Int32) -> Void).self),
              let capture = symbol("retrova_ps2_capture", (@convention(c) ((@convention(c) (UnsafeRawPointer?, UInt, UnsafeMutableRawPointer?) -> Void)?, UnsafeMutableRawPointer?) -> Void).self),
              let setSetting = symbol("retrova_ps2_set_setting", (@convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>) -> Void).self),
              let applySettings = symbol("retrova_ps2_apply_settings", (@convention(c) () -> Void).self),
              let isIdle = symbol("retrova_ps2_is_idle", (@convention(c) () -> Bool).self)
        else { return nil }
        return API(prepare: prepare, gameView: gameView, useBIOS: useBIOS, biosDirectory: biosDirectory, boot: boot,
                   stop: stop, setPaused: setPaused, isRunning: isRunning, setButton: setButton, setStick: setStick,
                   saveState: saveState, loadState: loadState, frameNumber: frameNumber, fps: fps, speed: speed,
                   setSpeed: setSpeed, capture: capture, setSetting: setSetting, applySettings: applySettings, isIdle: isIdle)
    }()

    /// Dossier des BIOS PS2 du moteur (Documents/PS2/bios), connu sans charger le framework
    static var biosDirectory: URL {
        Storage.documents.appendingPathComponent("PS2/bios", isDirectory: true)
    }

    // MARK: Commandes

    /// Bouton Rétrova (position libretro) → bouton de la manette PS2 (ordre de ARMSX2PadButton)
    static func padButton(_ button: Int) -> Int32? {
        guard let position = RetrovaPadButton(rawValue: button) else { return nil }
        switch position {
        case .up: return 0
        case .down: return 1
        case .left: return 2
        case .right: return 3
        case .faceBottom: return 4   // ✕
        case .faceRight: return 5    // ○
        case .faceLeft: return 6     // □
        case .faceTop: return 7      // △
        case .shoulderL: return 8
        case .shoulderR: return 9
        case .triggerL: return 10
        case .triggerR: return 11
        case .start: return 12
        case .select: return 13
        case .thumbL: return 14
        case .thumbR: return 15
        default: return nil
        }
    }

    /// Le tactile et la manette de Rétrova pilotent aussi la PS2 tant qu'un jeu PS2 tourne
    static func connectInput(_ connected: Bool) {
        guard connected else { RetrovaSetInputListeners(nil, nil); return }
        RetrovaSetInputListeners({ button, pressed in
            guard let api = PS2Kit.api, let pad = PS2Kit.padButton(button) else { return }
            api.setButton(pad, pressed.boolValue)
        }, { stick, x, y in
            PS2Kit.api?.setStick(Int32(stick), x, y)
        })
    }
}

/// Démarrage de la PS2 sans jeu : la console ouvre son propre menu (navigateur, réglages système).
/// Ce n'est pas un vrai jeu : pas de statistiques de jeu, pas de fichier à préparer.
extension Game {
    static let ps2SystemMenu = Game(url: Storage.documents.appendingPathComponent("PS2/Menu de la console PS2", isDirectory: false),
                                    console: .ps2)

    var isPS2SystemMenu: Bool { console == .ps2 && url == Game.ps2SystemMenu.url }
}
