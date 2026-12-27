import UIKit

/// xemu (première Xbox) branché sur l'écran de jeu de Rétrova
final class XboxEngine: EmbeddedEngine {
    static let shared = XboxEngine()
    let name = "xemu"
    var settings: EngineSettings { XboxSettings.settings }
    var portraitAspect: CGFloat { XboxSettings.widescreen ? 16.0 / 9.0 : 4.0 / 3.0 }

    let bootTimeout: TimeInterval = 120

    func prepare(scene: UIWindowScene?) -> String? {
        if !XboxKit.missingFiles.isEmpty { return XboxKit.firmwareHelp }
        BuiltInJIT.trace("Moteur Xbox : chargement (\(RetrovaMemorySnapshot()))")
        guard let api = XboxKit.load() else { return XboxKit.loadError ?? "Le moteur Xbox est indisponible." }
        if let reason = XboxKit.prepareJIT(api) {
            return "Le moteur Xbox n'a pas obtenu sa zone JIT (\(reason)). Ferme Rétrova complètement, rouvre-la et lance le jeu Xbox en premier."
        }
        return nil
    }

    var gameView: UIView? {
        XboxKit.api?.gameView().map { Unmanaged<UIView>.fromOpaque($0).takeUnretainedValue() }
    }

    func boot(path: String) {
        pauseImage = nil
        UIApplication.shared.isIdleTimerDisabled = true
        let rom = SystemFirmware.xboxBoot.storedFile?.path ?? "", bios = SystemFirmware.xboxBIOS.storedFile?.path ?? ""
        path.withCString { game in rom.withCString { rom in bios.withCString { XboxKit.api?.boot(game, rom, $0) } } }
    }

    func stop() {
        XboxKit.api?.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func setPaused(_ paused: Bool) {
        // Vignette des états : ce que montre l'écran juste avant la pause
        if paused, let view = gameView, view.window != nil, view.bounds.width > 0 {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            pauseImage = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
                view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
            }
        }
        XboxKit.api?.setPaused(paused)
    }
    private var pauseImage: UIImage?
    func captureThumbnail(done: @escaping (UIImage?) -> Void) { done(pauseImage) }

    // MARK: État

    private var stage: XboxKit.Stage { XboxKit.api.flatMap { XboxKit.Stage(rawValue: $0.stage()) } ?? .idle }
    var isRunning: Bool { XboxKit.api?.isRunning() ?? false }
    var isIdle: Bool { XboxKit.api?.isIdle() ?? true }

    private var failure: String? {
        guard stage == .failed, let api = XboxKit.api else { return nil }
        var text = [CChar](repeating: 0, count: 1024)
        api.lastError(&text, UInt32(text.count))
        return String(cString: text)
    }
    var bootError: String? { failure }
    var runtimeError: String? { failure }

    var bootStatus: String? {
        guard XboxKit.api != nil, XboxKit.jitReady else { return "Préparation du moteur Xbox…" }
        switch stage {
        case .preparing: return "Démarrage du moteur Xbox…"
        case .booting: return "Démarrage de la Xbox…"
        default: return nil
        }
    }

    /// Le moteur ne compte pas ses images : il dit seulement si l'une d'elles est à l'écran
    var frameMarker: UInt64 { 0 }
    func hasShownFrame(since marker: UInt64) -> Bool { XboxKit.api?.hasPicture() ?? false }

    /// Pas d'avance rapide dans ce moteur (bouton masqué, voir Console.supportsFastForward)
    func setSpeed(_ multiplier: Int) {}

    var statsText: String {
        guard let api = XboxKit.api else { return "" }
        var shown: Float = 0, made: Float = 0
        api.rate(&shown, &made)
        return String(format: "%.0f i/s · jeu %.0f i/s · %@", shown, made, name)
    }

    // MARK: Réglages et états

    func write(_ value: EngineValue) {
        value.key.withCString { key in value.value.withCString { XboxKit.api?.setSetting(key, $0) } }
    }
    func commitSettings() { XboxKit.api?.commitSettings() }

    func saveState(path: String, done: @escaping (Bool) -> Void) {
        guard let api = XboxKit.api else { done(false); return }
        path.withCString { api.saveState($0, { ok, context in EngineCompletion<Bool>.finish(context, ok) },
                                         EngineCompletion<Bool>.context(done)) }
    }

    func loadState(path: String, done: @escaping (Bool) -> Void) {
        guard let api = XboxKit.api else { done(false); return }
        path.withCString { api.loadState($0, { ok, context in EngineCompletion<Bool>.finish(context, ok) },
                                         EngineCompletion<Bool>.context(done)) }
    }

    func connectInput(_ connected: Bool) {
        guard connected else {
            RetrovaSetInputListeners(nil, nil)
            RetrovaSetTriggerListener(nil)
            return
        }
        RetrovaSetInputListeners({ button, pressed in
            guard let pad = XboxKit.padButton(button) else { return }
            XboxKit.api?.setButton(pad, pressed.boolValue)
        }, { stick, x, y in
            XboxKit.api?.setStick(Int32(stick), x, y)
        })
        RetrovaSetTriggerListener { right, value in XboxKit.api?.setTrigger(right.boolValue ? 1 : 0, value) }
    }
}
