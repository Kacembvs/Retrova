import UIKit

/// Le moteur PS Vita (Vita3K, dans sa version iPhone Hinoki) intégré à Rétrova (Vita3KKit.framework, chargé à la demande).
///
/// Construit par scripts/build_vita_kit.sh, sans l'interface de Hinoki ; il expose des fonctions C `retrova_vita_*`
/// (vitakit/RetrovaVitaHost.cpp). Ses zones de code sont préparées une fois : le script JIT doit être attaché à ce
/// moment-là, puis le moteur le détache lui-même et les garde pour toute la session.
enum VitaKit {
    static let frameworkName = "Vita3KKit"

    static let isEmbedded = EngineLibrary.binaryPath(framework: frameworkName) != nil

    /// Étapes du moteur (ordre de `Stage` dans RetrovaVitaHost.cpp)
    enum Stage: Int32 { case idle = 0, preparing, firmware, package, booting, running, stopping, failed }

    typealias Done = (@convention(c) (Bool, UnsafeMutableRawPointer?) -> Void)?

    struct API {
        let gameView: @convention(c) () -> UnsafeMutableRawPointer?
        let jitReady: @convention(c) (UnsafeMutablePointer<CChar>?, UInt32) -> Bool
        let boot: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>) -> Void
        let stop: @convention(c) () -> Void
        let setPaused: @convention(c) (Bool) -> Void
        let stage: @convention(c) (UnsafeMutablePointer<Float>?) -> Int32
        let lastError: @convention(c) (UnsafeMutablePointer<CChar>, UInt32) -> Void
        let isRunning: @convention(c) () -> Bool
        let isIdle: @convention(c) () -> Bool
        let frameNumber: @convention(c) () -> UInt64
        let fps: @convention(c) () -> Float
        let setButton: @convention(c) (Int32, Bool) -> Void
        let setStick: @convention(c) (Int32, Float, Float) -> Void
        let setSetting: @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>) -> Void
        let commitSettings: @convention(c) () -> Void
        let setSpeed: @convention(c) (Int32) -> Void
        let saveState: @convention(c) (UnsafePointer<CChar>, Done, UnsafeMutableRawPointer?) -> Void
        let loadState: @convention(c) (UnsafePointer<CChar>, Done, UnsafeMutableRawPointer?) -> Void
        let capture: @convention(c) ((@convention(c) (UnsafeRawPointer?, UInt, UnsafeMutableRawPointer?) -> Void)?, UnsafeMutableRawPointer?) -> Void
    }

    private(set) static var api: API?
    private(set) static var loadError: String?
    /// Zones de code préparées : le script JIT n'est plus nécessaire de toute la session
    private(set) static var jitReady = false

    static func load() -> API? {
        if let api { return api }
        guard loadError == nil else { return nil }
        do {
            let lib = try EngineLibrary(framework: frameworkName)
            let loaded = API(gameView: try lib.symbol("retrova_vita_game_view"),
                             jitReady: try lib.symbol("retrova_vita_jit_ready"),
                             boot: try lib.symbol("retrova_vita_boot"),
                             stop: try lib.symbol("retrova_vita_stop"),
                             setPaused: try lib.symbol("retrova_vita_set_paused"),
                             stage: try lib.symbol("retrova_vita_stage"),
                             lastError: try lib.symbol("retrova_vita_last_error"),
                             isRunning: try lib.symbol("retrova_vita_is_running"),
                             isIdle: try lib.symbol("retrova_vita_is_idle"),
                             frameNumber: try lib.symbol("retrova_vita_frame_number"),
                             fps: try lib.symbol("retrova_vita_fps"),
                             setButton: try lib.symbol("retrova_vita_set_button"),
                             setStick: try lib.symbol("retrova_vita_set_stick"),
                             setSetting: try lib.symbol("retrova_vita_set_setting"),
                             commitSettings: try lib.symbol("retrova_vita_commit_settings"),
                             setSpeed: try lib.symbol("retrova_vita_set_speed"),
                             saveState: try lib.symbol("retrova_vita_save_state"),
                             loadState: try lib.symbol("retrova_vita_load_state"),
                             capture: try lib.symbol("retrova_vita_capture"))
            api = loaded
            return loaded
        } catch let error as EngineLibrary.LoadError {
            loadError = error.message(engine: "Le moteur PS Vita")
        } catch {
            loadError = error.localizedDescription
        }
        return nil
    }

    /// Prépare les zones de code (une seule fois) ; rend la raison en cas d'échec
    static func prepareJIT(_ api: API) -> String? {
        guard !jitReady else { return nil }
        var reason = [CChar](repeating: 0, count: 512)
        jitReady = api.jitReady(&reason, UInt32(reason.count))
        let text = String(cString: reason)
        BuiltInJIT.trace("Moteur PS Vita : JIT \(jitReady ? "prêt" : "refusé") (\(text))")
        return jitReady ? nil : text
    }

    // MARK: Préparation en arrière-plan (fil principal pour tout l'état ci-dessous)

    /// Étape en cours, montrée au joueur
    private(set) static var preparationStep: String?
    private static var waiting: [(String?) -> Void] = []
    /// L'étape a dépassé son délai : son fil attend encore, seule une réouverture de Rétrova le libère
    private static var stuckStep: String?
    private static let stepTimeout: TimeInterval = 30

    static func prepareInBackground(done: @escaping (String?) -> Void) {
        if jitReady { done(nil); return }
        if let stuckStep { done(stuckMessage(stuckStep)); return }
        waiting.append(done)
        guard waiting.count == 1 else { return }   // déjà en cours : même réponse pour tous
        begin("Chargement du moteur PS Vita…")
        DispatchQueue.global(qos: .userInitiated).async {
            let start = Date()
            let loaded = load()
            BuiltInJIT.trace(String(format: "Moteur PS Vita : bibliothèque %@ en %.1f s", loaded == nil ? "refusée" : "chargée", Date().timeIntervalSince(start)))
            guard let loaded else {
                DispatchQueue.main.async { finish(loadError ?? "Le moteur PS Vita est indisponible.") }
                return
            }
            DispatchQueue.main.async {
                guard stuckStep == nil else { return }
                begin("Préparation de la mémoire JIT…")
                DispatchQueue.global(qos: .userInitiated).async {
                    var reason = [CChar](repeating: 0, count: 512)
                    let ready = loaded.jitReady(&reason, UInt32(reason.count))
                    let text = String(cString: reason)
                    BuiltInJIT.trace("Moteur PS Vita : JIT \(ready ? "prêt" : "refusé") (\(text))")
                    DispatchQueue.main.async {
                        jitReady = ready
                        // Réponse arrivée après le délai : le prochain lancement en profite
                        if ready { stuckStep = nil }
                        finish(ready ? nil : "Le moteur PS Vita n'a pas obtenu sa zone JIT (\(text)). Ferme Rétrova complètement, rouvre-la et lance le jeu PS Vita en premier.")
                    }
                }
            }
        }
    }

    private static func begin(_ step: String) {
        preparationStep = step
        BuiltInJIT.trace("Moteur PS Vita : \(step) (\(RetrovaMemorySnapshot()))")
        DispatchQueue.main.asyncAfter(deadline: .now() + stepTimeout) {
            guard preparationStep == step, !waiting.isEmpty else { return }
            BuiltInJIT.trace("Moteur PS Vita : aucune réponse après \(Int(stepTimeout)) s — \(step)")
            stuckStep = step
            finish(stuckMessage(step))
        }
    }

    private static func stuckMessage(_ step: String) -> String {
        "Le moteur PS Vita ne répond pas. Étape bloquée : « \(step) ». Ferme Rétrova complètement avant de réessayer. Le détail est dans Fichiers › Rétrova › Journaux › jit.log."
    }

    private static func finish(_ message: String?) {
        preparationStep = nil
        let callbacks = waiting
        waiting = []
        callbacks.forEach { $0(message) }
    }

    // MARK: Logiciel système

    /// Données du moteur : console virtuelle, jeux installés, sauvegardes (Fichiers › Rétrova › vita3k)
    static var home: URL { Storage.documents.appendingPathComponent("vita3k", isDirectory: true) }

    /// Lu sans charger le moteur
    static var firmwareInstalled: Bool {
        let folder = home.appendingPathComponent("vita/vs0", isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty == false
    }
    /// Polices de la console (PSP2UPDAT.PUP)
    static var fontsInstalled: Bool {
        ((try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("vita/sa0").path)) ?? []).isEmpty == false
    }

    static func firmwareFile(_ kind: SystemFirmware) -> URL? { kind.storedFile }

    static var firmwareMissing: Bool { !firmwareInstalled && firmwareFile(.vita) == nil }

    static let firmwareHelp = "La PlayStation Vita a besoin de son logiciel système : le fichier PSVUPDAT.PUP (environ 130 Mo), gratuit chez Sony (« Logiciel système PS Vita »). Ajoute aussi PSP2UPDAT.PUP si tu l'as : ce sont ses polices, sans elles certains jeux n'affichent pas leurs textes. Rétrova a cherché dans tes dossiers BIOS sans trouver.\n\nMets-les dans ton dossier BIOS, puis relance le jeu : Rétrova ira les prendre et les installera toute seule. Si rien n'est trouvé, touche « BIOS manquant » sur l'écran PlayStation Vita et choisis ce dossier une fois."

    /// Bouton Rétrova → bouton du moteur (ordre SDL ; 100 et 101 = gâchettes L2 et R2)
    static func padButton(_ button: Int) -> Int32? {
        guard let position = RetrovaPadButton(rawValue: button) else { return nil }
        switch position {
        case .faceBottom: return 0   // ✕
        case .faceRight: return 1    // ○
        case .faceLeft: return 2     // □
        case .faceTop: return 3      // △
        case .select: return 4
        case .start: return 6
        case .thumbL: return 7
        case .thumbR: return 8
        case .shoulderL: return 9
        case .shoulderR: return 10
        case .up: return 11
        case .down: return 12
        case .left: return 13
        case .right: return 14
        case .triggerL: return 100
        case .triggerR: return 101
        default: return nil
        }
    }
}
