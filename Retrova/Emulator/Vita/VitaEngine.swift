import UIKit

/// Vita3K branché sur l'écran de jeu de Rétrova
final class VitaEngine: EmbeddedEngine {
    static let shared = VitaEngine()
    let name = "Vita3K"
    var settings: EngineSettings { VitaSettings.settings }
    let portraitAspect: CGFloat = 960.0 / 544.0

    /// Premier lancement : logiciel système et installation du jeu (plusieurs Go parfois)
    let bootTimeout: TimeInterval = 45 * 60

    func prepare(scene: UIWindowScene?) -> String? {
        if VitaKit.firmwareMissing { return VitaKit.firmwareHelp }
        BuiltInJIT.trace("Moteur PS Vita : chargement (\(RetrovaMemorySnapshot()))")
        guard let api = VitaKit.load() else { return VitaKit.loadError ?? "Le moteur PS Vita est indisponible." }
        // Avant la préparation : le moteur installe ses gestionnaires de fautes avec sa mémoire
        RetrovaVitaSignalsActivate(true)
        if let reason = VitaKit.prepareJIT(api) {
            RetrovaVitaSignalsActivate(false)
            return "Le moteur PS Vita n'a pas obtenu sa zone JIT (\(reason)). Ferme Rétrova complètement, rouvre-la et lance le jeu PS Vita en premier."
        }
        return nil
    }

    /// Chargement et zone JIT hors du fil principal, avec une attente limitée : l'écran reste vivant et le journal
    /// reçoit chaque étape
    func prepare(scene: UIWindowScene?, done: @escaping (String?) -> Void) {
        if VitaKit.firmwareMissing { done(VitaKit.firmwareHelp); return }
        if !VitaKit.jitReady { RetrovaVitaSignalsActivate(true) }
        VitaKit.prepareInBackground { reason in
            if reason != nil { RetrovaVitaSignalsActivate(false) }
            done(reason)
        }
    }

    var gameView: UIView? {
        VitaKit.api?.gameView().map { Unmanaged<UIView>.fromOpaque($0).takeUnretainedValue() }
    }

    func boot(path: String) {
        pauseImage = nil
        RetrovaVitaSignalsActivate(true)
        UIApplication.shared.isIdleTimerDisabled = true   // installation : l'écran reste allumé
        // Le logiciel principal d'abord, puis les polices
        let pups = [SystemFirmware.vita, .vitaFonts].compactMap { VitaKit.firmwareFile($0)?.path }.joined(separator: "\n")
        path.withCString { game in pups.withCString { VitaKit.api?.boot(game, $0) } }
    }

    func stop() {
        VitaKit.api?.stop()
        VitaKit.api?.setSpeed(100)
        UIApplication.shared.isIdleTimerDisabled = false
        restoreSignalsWhenIdle(attempts: 60)
    }

    /// Les gestionnaires de fautes des autres moteurs reviennent quand le jeu est vraiment arrêté
    private func restoreSignalsWhenIdle(attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            if self.stage == .idle && self.isIdle { RetrovaVitaSignalsActivate(false) }
            else if attempts > 0 && (self.stage == .stopping || self.stage == .idle) { self.restoreSignalsWhenIdle(attempts: attempts - 1) }
        }
    }

    func setPaused(_ paused: Bool) {
        guard let api = VitaKit.api else { return }
        // Vignette des états : prise juste avant la pause
        if paused {
            api.capture({ bytes, length, context in
                let image = bytes.flatMap { length > 0 ? UIImage(data: Data(bytes: $0, count: Int(length))) : nil }
                EngineCompletion<UIImage?>.finish(context, image)
            }, EngineCompletion<UIImage?>.context { [weak self] image in if let image { self?.pauseImage = image } })
        }
        api.setPaused(paused)
    }
    private var pauseImage: UIImage?
    func captureThumbnail(done: @escaping (UIImage?) -> Void) { done(pauseImage) }

    // MARK: État

    private var stage: VitaKit.Stage { VitaKit.api.flatMap { VitaKit.Stage(rawValue: $0.stage(nil)) } ?? .idle }
    var isRunning: Bool { VitaKit.api?.isRunning() ?? false }
    var isIdle: Bool { VitaKit.api?.isIdle() ?? true }

    private var failure: String? {
        guard stage == .failed, let api = VitaKit.api else { return nil }
        var text = [CChar](repeating: 0, count: 1024)
        api.lastError(&text, UInt32(text.count))
        return String(cString: text)
    }
    var bootError: String? { failure }
    var runtimeError: String? { failure }

    var bootStatus: String? {
        if let step = VitaKit.preparationStep { return step }
        guard let api = VitaKit.api else { return "Préparation du moteur PS Vita…" }
        var progress: Float = 0
        let percent = { (progress: Float) in "\(Int(progress * 100)) %" }
        switch VitaKit.Stage(rawValue: api.stage(&progress)) {
        case .preparing: return "Démarrage du moteur PS Vita…"
        case .firmware: return "Installation du logiciel système PS Vita (une seule fois) : \(percent(progress))"
        case .package: return "Installation du jeu (une seule fois) : \(percent(progress))"
        case .booting: return "Chargement du jeu…"
        case .idle?: return VitaKit.jitReady ? nil : "Préparation du moteur PS Vita…"
        default: return nil
        }
    }

    var frameMarker: UInt64 { VitaKit.api?.frameNumber() ?? 0 }
    func hasShownFrame(since marker: UInt64) -> Bool { frameMarker > marker }

    func setSpeed(_ multiplier: Int) { VitaKit.api?.setSpeed(Int32(multiplier * 100)) }

    var statsText: String {
        guard let api = VitaKit.api else { return "" }
        return String(format: "%.0f i/s · %@", api.fps(), name)
    }

    // MARK: Réglages et états

    func write(_ value: EngineValue) {
        value.key.withCString { key in value.value.withCString { VitaKit.api?.setSetting(key, $0) } }
    }
    func commitSettings() { VitaKit.api?.commitSettings() }

    func saveState(path: String, done: @escaping (Bool) -> Void) {
        guard let api = VitaKit.api else { done(false); return }
        path.withCString { api.saveState($0, { ok, context in EngineCompletion<Bool>.finish(context, ok) },
                                         EngineCompletion<Bool>.context(done)) }
    }

    func loadState(path: String, done: @escaping (Bool) -> Void) {
        guard let api = VitaKit.api else { done(false); return }
        path.withCString { api.loadState($0, { ok, context in EngineCompletion<Bool>.finish(context, ok) },
                                         EngineCompletion<Bool>.context(done)) }
    }

    func connectInput(_ connected: Bool) {
        guard connected else { RetrovaSetInputListeners(nil, nil); return }
        RetrovaSetInputListeners({ button, pressed in
            guard let pad = VitaKit.padButton(button) else { return }
            VitaKit.api?.setButton(pad, pressed.boolValue)
        }, { stick, x, y in
            VitaKit.api?.setStick(Int32(stick), x, y)
        })
    }
}
