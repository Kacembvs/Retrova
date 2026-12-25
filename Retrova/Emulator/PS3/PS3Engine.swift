import UIKit

/// ARMSX3 (RPCS3 pour iPhone) branché sur l'écran de jeu de Rétrova
final class PS3Engine: EmbeddedEngine {
    static let shared = PS3Engine()
    let name = "ARMSX3"
    var settings: EngineSettings { PS3Settings.settings }

    /// Première fois : installation du logiciel système, puis compilation du jeu avant sa première image
    let bootTimeout: TimeInterval = 45 * 60

    func prepare(scene: UIWindowScene?) -> String? {
        if let problem = PS3Kit.preflightProblem() { return problem }
        BuiltInJIT.trace("Moteur PS3 : chargement (mémoire augmentée \(RetrovaHasIncreasedMemoryLimit() ? "accordée" : "absente"), \(RetrovaMemorySnapshot()))")
        let start = Date()
        guard let api = PS3Kit.load() else { return PS3Kit.loadError ?? "Le moteur PS3 est indisponible." }
        var reason = [CChar](repeating: 0, count: 256)
        let ready = api.jitReady(&reason, UInt32(reason.count))
        BuiltInJIT.trace(String(format: "Moteur PS3 : prêt en %.1f s, JIT %@ (%@)", Date().timeIntervalSince(start),
                                ready ? "oui" : "non", String(cString: reason)))
        // Dès maintenant : le moteur s'initialise avec les réglages, avant même le démarrage du jeu
        if ready { RetrovaPS3SignalsActivate(true) }
        return ready ? nil : "Le moteur PS3 n'a pas obtenu sa zone JIT (\(String(cString: reason))). Ferme Rétrova complètement, rouvre-la et lance le jeu PS3 en premier."
    }

    var gameView: UIView? {
        PS3Kit.api?.gameView().map { Unmanaged<UIView>.fromOpaque($0).takeUnretainedValue() }
    }

    func boot(path: String) {
        pauseImage = nil
        RetrovaPS3SignalsActivate(true)
        UIApplication.shared.isIdleTimerDisabled = true   // installation et compilation : l'écran reste allumé
        let firmware = PS3Kit.firmwareFile?.path
        path.withCString { game in
            if let firmware { firmware.withCString { PS3Kit.api?.boot(game, $0) } } else { PS3Kit.api?.boot(game, nil) }
        }
    }

    func stop() {
        PS3Kit.api?.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        restoreSignalsWhenIdle(attempts: 60)
    }

    /// Les gestionnaires de fautes des autres moteurs reviennent quand le jeu PS3 est vraiment arrêté
    private func restoreSignalsWhenIdle(attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            if self.stage == .idle { RetrovaPS3SignalsActivate(false) }
            else if attempts > 0 && self.stage == .stopping { self.restoreSignalsWhenIdle(attempts: attempts - 1) }
        }
    }

    func setPaused(_ paused: Bool) {
        guard let api = PS3Kit.api else { return }
        // L'image de la vignette se prend juste avant la pause : en pause, le moteur ne présente plus rien
        if paused {
            api.capture({ bytes, length, context in
                let image = bytes.flatMap { length > 0 ? UIImage(data: Data(bytes: $0, count: Int(length))) : nil }
                EngineCompletion<UIImage?>.finish(context, image)
            }, EngineCompletion<UIImage?>.context { [weak self] image in if let image { self?.pauseImage = image } })
        }
        api.setPaused(paused)
        if !paused { motion.recentre() }
    }
    private var pauseImage: UIImage?
    func captureThumbnail(done: @escaping (UIImage?) -> Void) { done(pauseImage) }

    // MARK: État

    private var stage: PS3Kit.Stage { PS3Kit.api.flatMap { PS3Kit.Stage(rawValue: $0.stage(nil)) } ?? .idle }
    var isRunning: Bool { PS3Kit.api?.isRunning() ?? false }
    var isIdle: Bool { PS3Kit.api?.isIdle() ?? true }

    private var failure: String? {
        guard stage == .failed, let api = PS3Kit.api else { return nil }
        var text = [CChar](repeating: 0, count: 1024)
        api.lastError(&text, UInt32(text.count))
        return String(cString: text)
    }
    var bootError: String? { failure }
    var runtimeError: String? { failure }

    /// Texte affiché pendant les étapes longues
    var bootStatus: String? {
        guard let api = PS3Kit.api else { return "Préparation du moteur PS3 (une dizaine de secondes)…" }
        var progress: Float = 0
        let percent = { (progress: Float) in "\(Int(progress * 100)) %" }
        switch PS3Kit.Stage(rawValue: api.stage(&progress)) {
        case .preparing: return "Démarrage du moteur PS3…"
        case .firmware: return "Installation du logiciel système PS3 (une seule fois) : \(percent(progress))"
        case .package: return "Installation du jeu (une seule fois) : \(percent(progress))"
        case .booting: return "Chargement du jeu. La première fois, la compilation prend plusieurs minutes…"
        default: return nil
        }
    }

    var frameMarker: UInt64 { PS3Kit.api?.frameNumber() ?? 0 }
    func hasShownFrame(since marker: UInt64) -> Bool { frameMarker > marker }

    /// La PS3 tourne déjà à la limite du téléphone : le moteur n'a pas d'avance rapide
    func setSpeed(_ multiplier: Int) {}

    var statsText: String {
        guard let api = PS3Kit.api else { return "" }
        return String(format: "%.0f i/s · vitesse %.0f %% · %@", api.fps(), api.speed(), name)
    }

    // MARK: Réglages et états

    func write(_ value: EngineValue) {
        "\(value.section)@@\(value.key)".withCString { path in
            value.value.withCString { PS3Kit.api?.setSetting(path, $0) }
        }
    }
    /// Chaque réglage est écrit et appliqué par le moteur au fur et à mesure
    func commitSettings() {}

    func saveState(path: String, done: @escaping (Bool) -> Void) {
        guard let api = PS3Kit.api else { done(false); return }
        path.withCString { api.saveState($0, { ok, context in EngineCompletion<Bool>.finish(context, ok) },
                                         EngineCompletion<Bool>.context(done)) }
    }

    func loadState(path: String, done: @escaping (Bool) -> Void) {
        guard let api = PS3Kit.api else { done(false); return }
        path.withCString { api.loadState($0, { ok, context in EngineCompletion<Bool>.finish(context, ok) },
                                         EngineCompletion<Bool>.context(done)) }
    }

    /// Détecteur de mouvement de la manette
    private let motion = PS3Motion { x, y, z, yaw in PS3Kit.api?.setMotion(x, y, z, yaw) }

    func connectInput(_ connected: Bool) {
        guard connected else {
            RetrovaSetInputListeners(nil, nil)
            motion.stop()
            return
        }
        motion.start()
        RetrovaSetInputListeners({ button, pressed in
            guard let api = PS3Kit.api, let pad = PS3Kit.padButton(button) else { return }
            api.setButton(pad, pressed.boolValue)
            if button == RetrovaPadButton.thumbL.rawValue { PS3Engine.shared.motion.stickButton(0, pressed: pressed.boolValue) }
            if button == RetrovaPadButton.thumbR.rawValue { PS3Engine.shared.motion.stickButton(1, pressed: pressed.boolValue) }
        }, { stick, x, y in
            PS3Kit.api?.setStick(Int32(stick), x, y)
        })
    }
}
