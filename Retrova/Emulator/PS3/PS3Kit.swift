import UIKit

/// Le moteur PS3 ARMSX3 (RPCS3 pour iPhone) intégré à Rétrova (ARMSX3Kit.framework, chargé à la demande).
///
/// Construit par scripts/build_ps3_kit.sh, sans l'interface de l'app ARMSX3 ; il expose des fonctions C
/// `retrova_ps3_*` (ps3kit/RetrovaPS3Host.mm). Son chargement prépare toute sa zone JIT : le script JIT doit être
/// attaché à ce moment-là, une seule fois par session, puis le moteur le détache lui-même.
enum PS3Kit {
    static let frameworkName = "ARMSX3Kit"

    static let isEmbedded = EngineLibrary.binaryPath(framework: frameworkName) != nil

    /// Étapes du moteur (ordre de `Stage` dans RetrovaPS3Host.mm)
    enum Stage: Int32 { case idle = 0, preparing, firmware, package, booting, running, stopping, failed }

    typealias Done = (@convention(c) (Bool, UnsafeMutableRawPointer?) -> Void)?

    struct API {
        let gameView: @convention(c) () -> UnsafeMutableRawPointer?
        let jitReady: @convention(c) (UnsafeMutablePointer<CChar>?, UInt32) -> Bool
        let boot: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>?) -> Void
        let stop: @convention(c) () -> Void
        let setPaused: @convention(c) (Bool) -> Void
        let stage: @convention(c) (UnsafeMutablePointer<Float>?) -> Int32
        let lastError: @convention(c) (UnsafeMutablePointer<CChar>, UInt32) -> Void
        let isRunning: @convention(c) () -> Bool
        let isIdle: @convention(c) () -> Bool
        let frameNumber: @convention(c) () -> UInt64
        let fps: @convention(c) () -> Float
        let speed: @convention(c) () -> Float
        let setButton: @convention(c) (Int32, Bool) -> Void
        let setStick: @convention(c) (Int32, Float, Float) -> Void
        let setMotion: @convention(c) (UInt16, UInt16, UInt16, UInt16) -> Void
        let setSetting: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>) -> Void
        let saveState: @convention(c) (UnsafePointer<CChar>, Done, UnsafeMutableRawPointer?) -> Void
        let loadState: @convention(c) (UnsafePointer<CChar>, Done, UnsafeMutableRawPointer?) -> Void
        let capture: @convention(c) ((@convention(c) (UnsafeRawPointer?, UInt, UnsafeMutableRawPointer?) -> Void)?, UnsafeMutableRawPointer?) -> Void
    }

    private(set) static var api: API?
    private(set) static var loadError: String?
    static var isLoaded: Bool { api != nil }

    /// Charge le moteur (fil principal : il retient ce fil comme le sien). Peut durer une dizaine de secondes.
    static func load() -> API? {
        if let api { return api }
        guard loadError == nil else { return nil }
        RetrovaPS3SignalsBeforeLoad()
        do {
            let lib = try EngineLibrary(framework: frameworkName)
            RetrovaPS3SignalsAfterLoad()
            let loaded = API(gameView: try lib.symbol("retrova_ps3_game_view"),
                             jitReady: try lib.symbol("retrova_ps3_jit_ready"),
                             boot: try lib.symbol("retrova_ps3_boot"),
                             stop: try lib.symbol("retrova_ps3_stop"),
                             setPaused: try lib.symbol("retrova_ps3_set_paused"),
                             stage: try lib.symbol("retrova_ps3_stage"),
                             lastError: try lib.symbol("retrova_ps3_last_error"),
                             isRunning: try lib.symbol("retrova_ps3_is_running"),
                             isIdle: try lib.symbol("retrova_ps3_is_idle"),
                             frameNumber: try lib.symbol("retrova_ps3_frame_number"),
                             fps: try lib.symbol("retrova_ps3_fps"),
                             speed: try lib.symbol("retrova_ps3_speed"),
                             setButton: try lib.symbol("retrova_ps3_set_button"),
                             setStick: try lib.symbol("retrova_ps3_set_stick"),
                             setMotion: try lib.symbol("retrova_ps3_set_motion"),
                             setSetting: try lib.symbol("retrova_ps3_set_setting"),
                             saveState: try lib.symbol("retrova_ps3_save_state"),
                             loadState: try lib.symbol("retrova_ps3_load_state"),
                             capture: try lib.symbol("retrova_ps3_capture"))
            api = loaded
            return loaded
        } catch let error as EngineLibrary.LoadError {
            loadError = error.message(engine: "Le moteur PS3")
        } catch {
            loadError = error.localizedDescription
        }
        return nil
    }

    // MARK: Logiciel système (PS3UPDAT.PUP, le « BIOS » de la PS3)

    /// Données du moteur : disque dur virtuel, logiciel système, réglages (Fichiers › Rétrova › rpcs3)
    static var home: URL { Storage.documents.appendingPathComponent("rpcs3", isDirectory: true) }
    static let firmwareFileName = "PS3UPDAT.PUP"
    /// Un vrai PUP pèse environ 200 Mo : plus petit, c'est autre chose
    static let firmwareMinimumSize: Int64 = 100_000_000

    /// Fichier à installer, rangé avec les autres BIOS
    static var firmwareFile: URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Storage.bios.path)) ?? []
        return names.first { $0.lowercased().hasSuffix(".pup") }.map { Storage.bios.appendingPathComponent($0) }
    }

    /// Version installée (« 4.92 »), nil sinon ; lue sans charger le moteur
    static var firmwareVersion: String? {
        let file = home.appendingPathComponent("dev_flash/vsh/etc/version.txt")
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let release = text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("release:") }) else { return nil }
        let digits = release.dropFirst("release:".count).prefix { $0.isNumber || $0 == "." }   // 04.9200
        guard let value = Double(digits) else { return nil }
        return String(format: "%.2f", value)
    }

    // MARK: Avant un lancement

    static var firmwareMissing: Bool { firmwareVersion == nil && firmwareFile == nil }

    static let firmwareHelp = "La PlayStation 3 a besoin de son logiciel système : le fichier PS3UPDAT.PUP (environ 200 Mo), gratuit sur playstation.com (« Mise à jour du logiciel système PS3 », version pour ordinateur). Rétrova l'a cherché dans tes dossiers BIOS sans le trouver.\n\nMets-le dans ton dossier BIOS, puis relance le jeu : Rétrova ira le prendre et l'installera toute seule. S'il n'est toujours pas trouvé, touche « BIOS manquant » sur l'écran PlayStation 3 et choisis ce dossier une fois : Rétrova le retiendra."

    /// Mémoire refusée par iOS (nil = tout va bien)
    static func memoryProblem() -> String? {
        if !isLoaded && !RetrovaCanReservePS3Memory() {
            if RetrovaHasIncreasedMemoryLimit() {
                return "Il n'y a plus assez de place en mémoire pour démarrer la PlayStation 3 après les autres consoles. Ferme Rétrova complètement (Réglages › À propos › Quitter Rétrova), rouvre-la et lance le jeu PS3 en premier."
            }
            return "iOS n'a pas accordé à Rétrova la « limite de mémoire augmentée », indispensable à la PlayStation 3 (les autres consoles n'en ont pas besoin).\n\nRéinstalle ce build par-dessus l'ancien avec AltStore. Si ce message revient, ajoute l'autorisation « Increased Memory Limit » à l'identifiant de Rétrova avec iRAM+ ou SideInstaller, puis réinstalle Rétrova par-dessus."
        }
        return nil
    }

    /// Ce qui empêche de lancer un jeu PS3, vérifié avant d'activer le JIT (nil = rien)
    static func preflightProblem() -> String? { firmwareMissing ? firmwareHelp : memoryProblem() }

    /// Bouton Rétrova (position libretro) → bouton de la manette PS3 (ordre RPCS3_IOS_PAD_BUTTON_*)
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
