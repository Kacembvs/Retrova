import UIKit

/// Le moteur PS2 ARMSX2 intégré à Rétrova (ARMSX2iOS.framework, chargé à la demande comme les cœurs libretro).
///
/// Le framework est construit par scripts/build_armsx2_kit.sh : c'est PCSX2 pour iPhone avec sa couche iOS,
/// sans l'interface de l'app ARMSX2. Il expose des fonctions C `retrova_ps2_*` (voir ps2kit/RetrovaPS2Host.mm).
enum PS2Kit {
    static let frameworkName = "ARMSX2iOS"

    /// Le moteur PS2 fait partie de cette version de Rétrova (le contenu de l'app ne change pas)
    static let isEmbedded = EngineLibrary.binaryPath(framework: frameworkName) != nil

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
        /// Arrêt complet de la machine PS2 (absent des anciens moteurs)
        let release: (@convention(c) (Double) -> Bool)?
    }

    /// Erreur de chargement, à montrer telle quelle au joueur
    private(set) static var loadError: String?

    /// Charge le framework au premier appel ; nil si absent ou incomplet (voir `loadError`)
    static let api: API? = {
        do {
            let lib = try EngineLibrary(framework: frameworkName)
            return API(prepare: try lib.symbol("retrova_ps2_prepare"),
                       gameView: try lib.symbol("retrova_ps2_game_view"),
                       useBIOS: try lib.symbol("retrova_ps2_use_bios"),
                       biosDirectory: try lib.symbol("retrova_ps2_bios_directory"),
                       boot: try lib.symbol("retrova_ps2_boot"),
                       stop: try lib.symbol("retrova_ps2_stop"),
                       setPaused: try lib.symbol("retrova_ps2_set_paused"),
                       isRunning: try lib.symbol("retrova_ps2_is_running"),
                       setButton: try lib.symbol("retrova_ps2_set_button"),
                       setStick: try lib.symbol("retrova_ps2_set_stick"),
                       saveState: try lib.symbol("retrova_ps2_save_state"),
                       loadState: try lib.symbol("retrova_ps2_load_state"),
                       frameNumber: try lib.symbol("retrova_ps2_frame_number"),
                       fps: try lib.symbol("retrova_ps2_fps"),
                       speed: try lib.symbol("retrova_ps2_speed"),
                       setSpeed: try lib.symbol("retrova_ps2_set_speed"),
                       capture: try lib.symbol("retrova_ps2_capture"),
                       setSetting: try lib.symbol("retrova_ps2_set_setting"),
                       applySettings: try lib.symbol("retrova_ps2_apply_settings"),
                       isIdle: try lib.symbol("retrova_ps2_is_idle"),
                       release: try? lib.symbol("retrova_ps2_release"))
        } catch let error as EngineLibrary.LoadError {
            loadError = error.message(engine: "Le moteur PS2")
            return nil
        } catch {
            loadError = error.localizedDescription
            return nil
        }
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
}

/// Démarrage de la PS2 sans jeu : la console ouvre son propre menu (navigateur, réglages système).
/// Ce n'est pas un vrai jeu : pas de statistiques de jeu, pas de fichier à préparer.
extension Game {
    static let ps2SystemMenu = Game(url: Storage.documents.appendingPathComponent("PS2/Menu de la console PS2", isDirectory: false),
                                    console: .ps2)

    var isPS2SystemMenu: Bool { console == .ps2 && url == Game.ps2SystemMenu.url }
}
