import UIKit

/// Le moteur de la première Xbox (xemu, dans sa version iPhone) intégré à Rétrova.
///
/// Construit par scripts/build_xbox_kit.sh en trois frameworks : XboxKit (l'hôte de Rétrova, fonctions C `retrova_xbox_*`,
/// xboxkit/RetrovaXboxHost.mm), XboxCore (xemu) et MoltenVK, que l'hôte charge au premier jeu. La zone de code est
/// préparée une fois, script JIT attaché, puis gardée toute la session. Le moteur demande iOS 26.
enum XboxKit {
    static let frameworkName = "XboxKit"

    static let isEmbedded: Bool = {
        guard #available(iOS 26.0, *) else { return false }
        return [frameworkName, "XboxCore", "MoltenVK"].allSatisfy { EngineLibrary.binaryPath(framework: $0) != nil }
    }()

    /// Étapes du moteur (ordre de `Stage` dans RetrovaXboxHost.mm)
    enum Stage: Int32 { case idle = 0, preparing, firmware, package, booting, running, stopping, failed }

    typealias Done = (@convention(c) (Bool, UnsafeMutableRawPointer?) -> Void)?

    struct API {
        let gameView: @convention(c) () -> UnsafeMutableRawPointer?
        let jitReady: @convention(c) (UnsafeMutablePointer<CChar>?, UInt32) -> Bool
        let boot: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Void
        let stop: @convention(c) () -> Void
        let setPaused: @convention(c) (Bool) -> Void
        let stage: @convention(c) () -> Int32
        let lastError: @convention(c) (UnsafeMutablePointer<CChar>, UInt32) -> Void
        let isRunning: @convention(c) () -> Bool
        let isIdle: @convention(c) () -> Bool
        let rate: @convention(c) (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>) -> Void
        let hasPicture: @convention(c) () -> Bool
        let setButton: @convention(c) (UInt32, Bool) -> Void
        let setTrigger: @convention(c) (Int32, Float) -> Void
        let setStick: @convention(c) (Int32, Float, Float) -> Void
        let setSetting: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>) -> Void
        let commitSettings: @convention(c) () -> Void
        let saveState: @convention(c) (UnsafePointer<CChar>, Done, UnsafeMutableRawPointer?) -> Void
        let loadState: @convention(c) (UnsafePointer<CChar>, Done, UnsafeMutableRawPointer?) -> Void
    }

    private(set) static var api: API?
    private(set) static var loadError: String?
    /// Zone de code préparée : le script JIT n'est plus nécessaire de toute la session
    private(set) static var jitReady = false

    static func load() -> API? {
        if let api { return api }
        guard loadError == nil else { return nil }
        guard isEmbedded else {
            loadError = "Le moteur Xbox n'est pas inclus dans cette version de Rétrova, ou cet appareil n'a pas iOS 26."
            return nil
        }
        do {
            let lib = try EngineLibrary(framework: frameworkName)
            let loaded = API(gameView: try lib.symbol("retrova_xbox_game_view"),
                             jitReady: try lib.symbol("retrova_xbox_jit_ready"),
                             boot: try lib.symbol("retrova_xbox_boot"),
                             stop: try lib.symbol("retrova_xbox_stop"),
                             setPaused: try lib.symbol("retrova_xbox_set_paused"),
                             stage: try lib.symbol("retrova_xbox_stage"),
                             lastError: try lib.symbol("retrova_xbox_last_error"),
                             isRunning: try lib.symbol("retrova_xbox_is_running"),
                             isIdle: try lib.symbol("retrova_xbox_is_idle"),
                             rate: try lib.symbol("retrova_xbox_rate"),
                             hasPicture: try lib.symbol("retrova_xbox_has_picture"),
                             setButton: try lib.symbol("retrova_xbox_set_button"),
                             setTrigger: try lib.symbol("retrova_xbox_set_trigger"),
                             setStick: try lib.symbol("retrova_xbox_set_stick"),
                             setSetting: try lib.symbol("retrova_xbox_set_setting"),
                             commitSettings: try lib.symbol("retrova_xbox_commit_settings"),
                             saveState: try lib.symbol("retrova_xbox_save_state"),
                             loadState: try lib.symbol("retrova_xbox_load_state"))
            api = loaded
            return loaded
        } catch let error as EngineLibrary.LoadError {
            loadError = error.message(engine: "Le moteur Xbox")
        } catch {
            loadError = error.localizedDescription
        }
        return nil
    }

    /// Prépare la zone de code (une seule fois) ; rend la raison en cas d'échec
    static func prepareJIT(_ api: API) -> String? {
        guard !jitReady else { return nil }
        var reason = [CChar](repeating: 0, count: 256)
        jitReady = api.jitReady(&reason, UInt32(reason.count))
        let text = String(cString: reason)
        BuiltInJIT.trace("Moteur Xbox : JIT \(jitReady ? "prêt" : "refusé") (\(text))")
        return jitReady ? nil : text
    }

    // MARK: Fichiers de la console

    /// Le programme de démarrage et le BIOS, tous deux obligatoires
    static let requiredFiles: [SystemFirmware] = [.xboxBoot, .xboxBIOS]
    static var missingFiles: [SystemFirmware] { requiredFiles.filter { $0.storedFile == nil } }

    static let firmwareHelp = "La Xbox a besoin de deux fichiers :\n\n• mcpx_1.0.bin, son programme de démarrage (512 octets) ;\n• son BIOS (256 Ko, 512 Ko ou 1 Mo), avec « xbox », « complex » ou « 4627 » dans le nom, ou rangé dans un dossier « xbox ». Un BIOS d'origine non modifié ne lance pas les jeux.\n\nMets-les dans ton dossier BIOS, puis relance le jeu : Rétrova ira les prendre toute seule. S'ils ne sont toujours pas trouvés, touche « BIOS manquant » sur l'écran Xbox et choisis ce dossier une fois."

    /// Bouton Rétrova → bouton de la manette Xbox (XBOX_PAD_*). Gâchettes à part : elles sont analogiques.
    /// Blanc et noir, les deux petits boutons de la première Xbox, sont sur L1 et R1.
    static func padButton(_ button: Int) -> UInt32? {
        guard let position = RetrovaPadButton(rawValue: button) else { return nil }
        switch position {
        case .faceBottom: return 1 << 0  // A
        case .faceRight: return 1 << 1   // B
        case .faceLeft: return 1 << 2    // X
        case .faceTop: return 1 << 3     // Y
        case .left: return 1 << 4
        case .up: return 1 << 5
        case .right: return 1 << 6
        case .down: return 1 << 7
        case .select: return 1 << 8      // Back
        case .start: return 1 << 9
        case .shoulderL: return 1 << 10  // blanc
        case .shoulderR: return 1 << 11  // noir
        case .thumbL: return 1 << 12
        case .thumbR: return 1 << 13
        default: return nil
        }
    }
}
