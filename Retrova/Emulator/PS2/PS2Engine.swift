import UIKit

/// ARMSX2 (PCSX2 pour iPhone) branché sur l'écran de jeu de Rétrova
final class PS2Engine: EmbeddedEngine {
    static let shared = PS2Engine()
    let name = "ARMSX2"
    var settings: EngineSettings { PS2Settings.settings }

    func prepare(scene: UIWindowScene?) -> String? {
        guard let api = PS2Kit.api else { return PS2Kit.loadError ?? "Le moteur PS2 est indisponible." }
        let pointer = scene.map { Unmanaged.passUnretained($0).toOpaque() }
        return api.prepare(pointer) ? nil : "Le moteur PS2 n'a pas pu démarrer. Le détail est dans Documents › Journaux › ps2.log."
    }

    /// BIOS choisi dans Réglages › PlayStation 2 (sinon le premier valide)
    func checkBeforeBoot() -> String? {
        guard let api = PS2Kit.api else { return PS2Kit.loadError }
        let available = Storage.biosFiles(for: .ps2)
        let chosen = UserDefaults.standard.string(forKey: SettingKey.ps2BIOS) ?? ""
        let bios = available.contains(chosen) ? chosen : (available.first ?? "")
        return bios.withCString({ api.useBIOS($0) }) ? nil
            : "Il faut un BIOS PS2 (fichier scph….bin de ta console). Ajoute-le avec Réglages › BIOS, ou copie-le dans Documents › PS2 › bios."
    }

    var gameView: UIView? {
        PS2Kit.api?.gameView().map { Unmanaged<UIView>.fromOpaque($0).takeUnretainedValue() }
    }

    func boot(path: String) {
        Self.waitForRelease()
        machineReleased = false
        path.withCString { PS2Kit.api?.boot($0) }
    }

    func stop() {
        PS2Kit.api?.stop()
        releaseMachine()
    }

    // MARK: Arrêt complet de la machine PS2

    /// Vrai quand la machine PS2 a été éteinte complètement : sa zone de code n'est plus préparée, le jeu PS2
    /// suivant a besoin du script JIT comme les autres consoles
    private(set) var machineReleased = false
    private static let releaseQueue = DispatchQueue(label: "com.kacembvs.retrova.ps2.release")
    private enum Release {
        static let pollInterval: TimeInterval = 0.25
        static let attempts = 40            // 10 s pour que le jeu finisse de s'arrêter
        static let threadTimeout: Double = 8
    }

    /// Attend la fin d'un arrêt complet en cours (avant de décider du JIT ou de relancer un jeu PS2)
    static func waitForRelease() { releaseQueue.sync {} }

    /// Demande de Kacem (6 déc.) : quand on quitte un jeu PS2, toute la mémoire de la machine est rendue à iOS
    /// (ARMSX2 la gardait jusqu'à la fermeture de l'appli ; les consoles suivantes manquaient de place).
    private func releaseMachine() {
        guard let release = PS2Kit.api?.release else { return }
        Self.releaseQueue.async { [weak self] in
            for _ in 0..<Release.attempts {
                if PS2Kit.api?.isIdle() ?? true, release(Release.threadTimeout) {
                    self?.machineReleased = true
                    BuiltInJIT.trace("Machine PS2 éteinte, mémoire rendue (\(RetrovaMemorySnapshot()))")
                    return
                }
                Thread.sleep(forTimeInterval: Release.pollInterval)
            }
            BuiltInJIT.trace("Machine PS2 : arrêt complet impossible (jeu encore en cours d'arrêt)")
        }
    }
    func setPaused(_ paused: Bool) { PS2Kit.api?.setPaused(paused) }
    var isRunning: Bool { PS2Kit.api?.isRunning() ?? false }
    var isIdle: Bool { PS2Kit.api?.isIdle() ?? true }
    var bootError: String? { nil }
    var frameMarker: UInt64 { PS2Kit.api?.frameNumber() ?? 0 }
    func hasShownFrame(since marker: UInt64) -> Bool { frameMarker > marker }

    func setSpeed(_ multiplier: Int) { PS2Kit.api?.setSpeed(Int32(multiplier * 100)) }

    var statsText: String {
        guard let api = PS2Kit.api else { return "" }
        return String(format: "%.0f i/s · vitesse %.0f %% · %@", api.fps(), api.speed(), name)
    }

    func write(_ value: EngineValue) {
        value.section.withCString { section in
            value.key.withCString { key in
                value.value.withCString { v in PS2Kit.api?.setSetting(section, key, value.kind.rawValue, v) }
            }
        }
    }

    func commitSettings() { PS2Kit.api?.applySettings() }

    func saveState(path: String, done: @escaping (Bool) -> Void) {
        guard let api = PS2Kit.api else { done(false); return }
        path.withCString { api.saveState($0, { ok, context in EngineCompletion<Bool>.finish(context, ok) },
                                         EngineCompletion<Bool>.context(done)) }
    }

    func loadState(path: String, done: @escaping (Bool) -> Void) {
        guard let api = PS2Kit.api else { done(false); return }
        path.withCString { api.loadState($0, { ok, context in EngineCompletion<Bool>.finish(context, ok) },
                                         EngineCompletion<Bool>.context(done)) }
    }

    func captureThumbnail(done: @escaping (UIImage?) -> Void) {
        guard let api = PS2Kit.api else { done(nil); return }
        api.capture({ bytes, length, context in
            let image = bytes.flatMap { UIImage(data: Data(bytes: $0, count: Int(length))) }
            EngineCompletion<UIImage?>.finish(context, image)
        }, EngineCompletion<UIImage?>.context(done))
    }

    /// Le tactile et la manette de Rétrova pilotent aussi la PS2 tant qu'un jeu PS2 tourne
    func connectInput(_ connected: Bool) {
        guard connected else { RetrovaSetInputListeners(nil, nil); return }
        RetrovaSetInputListeners({ button, pressed in
            guard let api = PS2Kit.api, let pad = PS2Kit.padButton(button) else { return }
            api.setButton(pad, pressed.boolValue)
        }, { stick, x, y in
            PS2Kit.api?.setStick(Int32(stick), x, y)
        })
    }
}
