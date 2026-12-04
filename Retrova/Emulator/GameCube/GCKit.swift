import UIKit

/// Le moteur GameCube / Wii Dolphin intégré à Rétrova (DolphinKit.framework, chargé à la demande).
///
/// Le framework est construit par scripts/build_dolphin_kit.sh : c'est Dolphin pour iPhone (DolphiniOS),
/// sans son interface, avec ses données (Sys). Il expose des fonctions C `retrova_gc_*` (gckit/RetrovaGCHost.mm).
enum GCKit {
    static let frameworkName = "DolphinKit"

    /// Le moteur fait partie de cette version de Rétrova (le contenu de l'app ne change pas)
    static let isEmbedded = EngineLibrary.binaryPath(framework: frameworkName) != nil

    typealias Done = (@convention(c) (Bool, UnsafeMutableRawPointer?) -> Void)?
    typealias Progress = (@convention(c) (Float, UnsafeMutableRawPointer?) -> Bool)?

    struct API {
        let prepare: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>) -> Bool
        let gameView: @convention(c) () -> UnsafeMutableRawPointer?
        let boot: @convention(c) (UnsafePointer<CChar>) -> Void
        let stop: @convention(c) () -> Void
        let setPaused: @convention(c) (Bool) -> Void
        let isRunning: @convention(c) () -> Bool
        let isIdle: @convention(c) () -> Bool
        let lastError: @convention(c) () -> UnsafePointer<CChar>?
        let setButton: @convention(c) (Int32, Int32, Bool) -> Void
        let setAxis: @convention(c) (Int32, Int32, Float) -> Void
        let saveState: @convention(c) (UnsafePointer<CChar>, Done, UnsafeMutableRawPointer?) -> Void
        let loadState: @convention(c) (UnsafePointer<CChar>, Done, UnsafeMutableRawPointer?) -> Void
        let requestScreenshot: @convention(c) (UnsafePointer<CChar>) -> Void
        let fps: @convention(c) () -> Double
        let speed: @convention(c) () -> Double
        let setSetting: @convention(c) (Int32, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Void
        let applySettings: @convention(c) () -> Void
        let convertRVZ: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, Progress, UnsafeMutableRawPointer?) -> Bool
        let verifyRVZ: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, Progress, UnsafeMutableRawPointer?) -> Bool
    }

    /// Erreur de chargement, à montrer telle quelle au joueur
    private(set) static var loadError: String?

    static let api: API? = {
        do {
            let lib = try EngineLibrary(framework: frameworkName)
            return API(prepare: try lib.symbol("retrova_gc_prepare"),
                       gameView: try lib.symbol("retrova_gc_game_view"),
                       boot: try lib.symbol("retrova_gc_boot"),
                       stop: try lib.symbol("retrova_gc_stop"),
                       setPaused: try lib.symbol("retrova_gc_set_paused"),
                       isRunning: try lib.symbol("retrova_gc_is_running"),
                       isIdle: try lib.symbol("retrova_gc_is_idle"),
                       lastError: try lib.symbol("retrova_gc_last_error"),
                       setButton: try lib.symbol("retrova_gc_set_button"),
                       setAxis: try lib.symbol("retrova_gc_set_axis"),
                       saveState: try lib.symbol("retrova_gc_save_state"),
                       loadState: try lib.symbol("retrova_gc_load_state"),
                       requestScreenshot: try lib.symbol("retrova_gc_request_screenshot"),
                       fps: try lib.symbol("retrova_gc_fps"),
                       speed: try lib.symbol("retrova_gc_speed"),
                       setSetting: try lib.symbol("retrova_gc_set_setting"),
                       applySettings: try lib.symbol("retrova_gc_apply_settings"),
                       convertRVZ: try lib.symbol("retrova_gc_convert_rvz"),
                       verifyRVZ: try lib.symbol("retrova_gc_verify_rvz"))
        } catch let error as EngineLibrary.LoadError {
            loadError = error.message(engine: "Le moteur GameCube / Wii")
            return nil
        } catch {
            loadError = error.localizedDescription
            return nil
        }
    }()

    /// Données de Dolphin (cartes mémoire, NAND Wii, états, configuration) : Documents/GameCube
    static var userDirectory: URL { Storage.documents.appendingPathComponent("GameCube", isDirectory: true) }
    /// Données livrées avec le moteur (base des jeux, profils de manette, shaders)
    static var sysDirectory: String? {
        EngineLibrary.bundlePath(framework: frameworkName).map { ($0 as NSString).appendingPathComponent("Sys") }
    }
}
