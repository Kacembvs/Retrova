import UIKit

/// Dolphin (GameCube et Wii) branché sur l'écran de jeu de Rétrova
final class GCEngine: EmbeddedEngine {
    static let gamecube = GCEngine(console: .gamecube)
    static let wii = GCEngine(console: .wii)
    static func forConsole(_ console: Console) -> GCEngine { console == .wii ? wii : gamecube }

    let console: Console
    let name = "Dolphin"
    var settings: EngineSettings { console == .wii ? GCSettings.wii : GCSettings.gamecube }

    private init(console: Console) { self.console = console }

    func prepare(scene: UIWindowScene?) -> String? {
        guard let api = GCKit.api else { return GCKit.loadError ?? "Le moteur GameCube / Wii est indisponible." }
        guard let sys = GCKit.sysDirectory else { return "Les données du moteur GameCube / Wii sont absentes." }
        try? FileManager.default.createDirectory(at: GCKit.userDirectory, withIntermediateDirectories: true)
        let ok = GCKit.userDirectory.path.withCString { user in sys.withCString { api.prepare(user, $0) } }
        return ok ? nil : "Le moteur GameCube / Wii n'a pas pu démarrer. Le détail est dans Documents › Journaux › gc.log."
    }

    var gameView: UIView? {
        GCKit.api?.gameView().map { Unmanaged<UIView>.fromOpaque($0).takeUnretainedValue() }
    }

    func boot(path: String) {
        // BIOS rangé dans Rétrova › BIOS : copié là où Dolphin le cherche avant chaque partie (logo au démarrage)
        Storage.syncGameCubeIPLs()
        skippedIntroForMissingIPL = false
        path.withCString { GCKit.api?.boot($0) }
    }
    func stop() { GCKit.api?.stop() }
    var isRunning: Bool { GCKit.api?.isRunning() ?? false }
    var isIdle: Bool { GCKit.api?.isIdle() ?? true }

    /// BIOS de la région du jeu absent alors que l'intro est demandée : Dolphin refuse de démarrer
    /// (« GC IPL could not be found »). Le jeu se lance quand même, sans l'intro, pour cette partie seulement
    /// (les réglages du joueur sont réappliqués au lancement suivant).
    private var skippedIntroForMissingIPL = false

    func recoverBoot(path: String) -> Bool {
        guard !skippedIntroForMissingIPL,
              let text = GCKit.api?.lastError().map({ String(cString: $0) }), text.contains("IPL") else { return false }
        skippedIntroForMissingIPL = true
        write(EngineValue(file: 0, section: "Core", key: "SkipIPL", kind: .bool, value: "True"))
        commitSettings()
        path.withCString { GCKit.api?.boot($0) }
        return true
    }

    var bootError: String? {
        guard let text = GCKit.api?.lastError().map({ String(cString: $0) }), !text.isEmpty, isIdle else { return nil }
        return "Le jeu n'a pas pu démarrer : \(text)"
    }

    /// Dolphin ne compte pas ses images pour nous : la première est là quand il en affiche (i/s > 0)
    var frameMarker: UInt64 { 0 }
    func hasShownFrame(since marker: UInt64) -> Bool { (GCKit.api?.fps() ?? 0) > 0 }

    var statsText: String {
        guard let api = GCKit.api else { return "" }
        return String(format: "%.0f i/s · vitesse %.0f %% · %@", api.fps(), api.speed(), name)
    }

    // MARK: Pause (avec l'image du moment pour la vignette des états)

    /// Image du jeu prise au moment de la pause (Dolphin l'écrit à l'image suivante)
    private var pauseImageURL: URL { FileManager.default.temporaryDirectory.appendingPathComponent("retrova-gc-pause.png") }
    /// Nombre d'images à attendre au plus la capture avant de mettre en pause quand même
    private static let captureFrameLimit = 20
    private var pauseLink: CADisplayLink?
    private var pauseWaitedFrames = 0

    func setPaused(_ paused: Bool) {
        pauseLink?.invalidate()
        pauseLink = nil
        guard let api = GCKit.api else { return }
        guard paused else { api.setPaused(false); return }
        // La capture n'est écrite qu'à l'image suivante : la pause attend qu'elle soit sur le disque
        pauseImageURL.path.withCString { api.requestScreenshot($0) }
        pauseWaitedFrames = 0
        let link = CADisplayLink(target: self, selector: #selector(waitForPauseImage))
        link.add(to: .main, forMode: .common)
        pauseLink = link
    }

    @objc private func waitForPauseImage() {
        pauseWaitedFrames += 1
        guard FileManager.default.fileExists(atPath: pauseImageURL.path) || pauseWaitedFrames > Self.captureFrameLimit else { return }
        pauseLink?.invalidate()
        pauseLink = nil
        GCKit.api?.setPaused(true)
    }

    func captureThumbnail(done: @escaping (UIImage?) -> Void) {
        let url = pauseImageURL
        DispatchQueue.global(qos: .userInitiated).async {
            let image = UIImage(contentsOfFile: url.path)
            DispatchQueue.main.async { done(image) }
        }
    }

    // MARK: Vitesse et réglages

    /// Avance rapide : vitesse d'émulation de Dolphin (1 = normale) ; revenir à 1 remet le choix du joueur
    func setSpeed(_ multiplier: Int) {
        let chosen = settings.all.first { $0.id == "speed" }
        let value = multiplier > 1 ? String(multiplier) : (chosen?.value ?? "1")
        write(EngineValue(file: chosen?.file ?? 0, section: "Core", key: "EmulationSpeed", kind: .float, value: value))
        commitSettings()
    }

    func write(_ value: EngineValue) {
        value.section.withCString { section in
            value.key.withCString { key in
                value.value.withCString { v in GCKit.api?.setSetting(value.file, section, key, v) }
            }
        }
    }

    func commitSettings() { GCKit.api?.applySettings() }

    // MARK: États

    func saveState(path: String, done: @escaping (Bool) -> Void) {
        guard let api = GCKit.api else { done(false); return }
        path.withCString { api.saveState($0, { ok, context in EngineCompletion<Bool>.finish(context, ok) },
                                         EngineCompletion<Bool>.context(done)) }
    }

    func loadState(path: String, done: @escaping (Bool) -> Void) {
        guard let api = GCKit.api else { done(false); return }
        path.withCString { api.loadState($0, { ok, context in EngineCompletion<Bool>.finish(context, ok) },
                                         EngineCompletion<Bool>.context(done)) }
    }

    // MARK: Commandes

    /// Le tactile et la manette de Rétrova pilotent la manette GameCube (ou la Wiimote + Nunchuk)
    func connectInput(_ connected: Bool) {
        guard connected else { RetrovaSetInputListeners(nil, nil); return }
        GCInput.active = GCInput.layout(for: console)
        RetrovaSetInputListeners({ button, pressed in
            GCInput.active?.press(button, pressed.boolValue)
        }, { stick, x, y in
            GCInput.active?.stick(stick, x, y)
        })
    }
}
