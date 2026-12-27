import UIKit

/// XeniOS (Xenia) branché sur l'écran de jeu de Rétrova
final class X360Engine: EmbeddedEngine {
    static let shared = X360Engine()
    let name = "XeniOS"
    var settings: EngineSettings { X360Settings.settings }
    let portraitAspect: CGFloat = 16.0 / 9.0

    /// Certains jeux préparent leurs données longtemps avant la première image
    let bootTimeout: TimeInterval = 10 * 60

    func prepare(scene: UIWindowScene?) -> String? {
        BuiltInJIT.trace("Moteur Xbox 360 : chargement (mémoire augmentée \(RetrovaHasIncreasedMemoryLimit() ? "accordée" : "absente"), \(RetrovaMemorySnapshot()))")
        guard let api = X360Kit.load() else { return X360Kit.loadError ?? "Le moteur Xbox 360 est indisponible." }
        var reason = [CChar](repeating: 0, count: 256)
        let ready = api.jitReady(&reason, UInt32(reason.count))
        BuiltInJIT.trace("Moteur Xbox 360 : JIT \(ready ? "prêt" : "refusé") (\(String(cString: reason)))")
        return ready ? nil : "Le moteur Xbox 360 ne peut pas préparer sa zone JIT (\(String(cString: reason))). Ferme Rétrova complètement, rouvre-la et lance le jeu Xbox 360 en premier."
    }

    var gameView: UIView? {
        X360Kit.api?.gameView().map { Unmanaged<UIView>.fromOpaque($0).takeUnretainedValue() }
    }

    func boot(path: String) {
        frameSample = (0, CACurrentMediaTime())
        fps = 0
        UIApplication.shared.isIdleTimerDisabled = true
        path.withCString { X360Kit.api?.boot($0) }
    }

    func stop() {
        X360Kit.api?.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func setPaused(_ paused: Bool) { X360Kit.api?.setPaused(paused) }

    // MARK: État

    private var stage: X360Kit.Stage { X360Kit.api.flatMap { X360Kit.Stage(rawValue: $0.stage()) } ?? .idle }
    var isRunning: Bool { X360Kit.api?.isRunning() ?? false }
    var isIdle: Bool { X360Kit.api?.isIdle() ?? true }

    private var failure: String? {
        guard stage == .failed, let api = X360Kit.api else { return nil }
        var text = [CChar](repeating: 0, count: 1024)
        api.lastError(&text, UInt32(text.count))
        return String(cString: text)
    }
    var bootError: String? { failure }
    var runtimeError: String? { failure }

    var bootStatus: String? {
        guard X360Kit.api != nil else { return "Préparation du moteur Xbox 360…" }
        switch stage {
        case .preparing: return "Démarrage du moteur Xbox 360…"
        case .booting: return "Chargement du jeu. La première fois est plus longue…"
        default: return nil
        }
    }

    var frameMarker: UInt64 { X360Kit.api?.frameNumber() ?? 0 }
    func hasShownFrame(since marker: UInt64) -> Bool { frameMarker > marker }

    /// Le moteur n'a pas d'avance rapide (bouton masqué, voir Console.supportsFastForward)
    func setSpeed(_ multiplier: Int) {}

    /// Images par seconde : calculées entre deux lectures, le moteur ne donne que le nombre d'images
    private var frameSample: (frames: UInt64, time: CFTimeInterval) = (0, 0)
    private var fps = 0.0
    var statsText: String {
        let now = CACurrentMediaTime(), frames = frameMarker
        let elapsed = now - frameSample.time
        if elapsed >= 0.5 {
            fps = frames >= frameSample.frames ? Double(frames - frameSample.frames) / elapsed : 0
            frameSample = (frames, now)
        }
        return String(format: "%.0f i/s · %@", fps, name)
    }

    // MARK: Réglages

    func write(_ value: EngineValue) {
        value.key.withCString { key in value.value.withCString { X360Kit.api?.setSetting(key, $0) } }
    }
    func commitSettings() { X360Kit.api?.commitSettings() }

    // Pas d'états de sauvegarde dans ce moteur : le menu ne les propose pas (Console.supportsStates)
    func saveState(path: String, done: @escaping (Bool) -> Void) { done(false) }
    func loadState(path: String, done: @escaping (Bool) -> Void) { done(false) }
    func captureThumbnail(done: @escaping (UIImage?) -> Void) { done(nil) }

    func connectInput(_ connected: Bool) {
        guard connected else {
            RetrovaSetInputListeners(nil, nil)
            RetrovaSetTriggerListener(nil)
            return
        }
        RetrovaSetInputListeners({ button, pressed in
            guard let pad = X360Kit.padButton(button) else { return }
            X360Kit.api?.setButton(pad, pressed.boolValue)
        }, { stick, x, y in
            X360Kit.api?.setStick(Int32(stick), x, y)
        })
        RetrovaSetTriggerListener { right, value in X360Kit.api?.setTrigger(right.boolValue ? 1 : 0, value) }
    }
}
