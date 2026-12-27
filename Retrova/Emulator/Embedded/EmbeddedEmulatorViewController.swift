import UIKit

/// Écran d'un moteur intégré (PS2, GameCube, Wii) : la vue où le moteur dessine (Metal) est placée dans
/// Rétrova, qui garde son interface (menu pause, états, contrôles tactiles, manette).
final class EmbeddedEmulatorViewController: UIViewController, EmulationController {
    var onError: ((String) -> Void)?
    var onStarted: (() -> Void)?
    var onFirstFrame: (() -> Void)?
    var statsText: String { engine.statsText }

    var speed = 1 {
        didSet { engine.setSpeed(speed) }
    }

    private let engine: EmbeddedEngine
    private let gamePath: String
    private var booted = false
    private var stopped = false

    /// Étapes du lancement, suivies sur l'état réel du moteur (pas de délai deviné)
    private enum Phase {
        /// Le jeu précédent s'arrête encore (relance, jeu suivant) : on attend la fin de l'arrêt
        case waitingForIdle(since: Date)
        /// Démarrage demandé, le moteur se prépare
        case booting(since: Date)
        /// Le jeu tourne : on attend sa première image
        case running(marker: UInt64)
        case playing
    }
    private var phase: Phase = .playing
    /// Au-delà, l'ancien jeu ne s'est pas arrêté ou le nouveau n'a pas démarré : on le dit au lieu de
    /// rester sur un écran noir
    private static let stopTimeout: TimeInterval = 15
    /// Arrivée du disque sur l'écran de lancement (LaunchCard), avant de retenir le fil principal
    private static let launchArrival: TimeInterval = 1
    private var monitor: CADisplayLink?
    /// Le jeu est en pause (menu ouvert) : les réglages changés attendent la reprise pour s'appliquer
    private var paused = false
    private var settingsPending = false
    /// Les réglages s'appliquent hors du fil principal : un moteur occupé ne fige jamais l'écran
    private let settingsQueue = DispatchQueue(label: "com.kacembvs.retrova.engine.settings", qos: .userInitiated)

    init(engine: EmbeddedEngine, gamePath: String) {
        self.engine = engine
        self.gamePath = gamePath
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) indisponible") }

    override func loadView() {
        view = UIView()
        view.backgroundColor = .black
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !booted else { return }
        booted = true
        // Un moteur qui retient le fil principal pendant son chargement (PS3) l'annonce d'abord à l'écran :
        // on commence quand cette image est partie à l'affichage et que le disque du jeu a fini d'arriver
        guard engine.bootStatus != nil else { start(); return }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.launchArrival) { if let self, !self.stopped { self.start() } }
        }
        view.setNeedsLayout()
        CATransaction.commit()
    }

    // MARK: Place de l'image

    /// Téléphone debout : l'image (4:3 ou 16:9 selon la console) centrée entre la barre du haut et les gâchettes L / R
    /// (GameScreenLayout, la même règle que les moteurs libretro). Couché : tout l'écran.
    private var portraitAspect: CGFloat { engine.portraitAspect }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutGameView()
    }

    private func layoutGameView() {
        guard let gameView = engine.gameView, gameView.superview === view else { return }
        let bounds = view.bounds
        guard bounds.height > bounds.width else {
            if gameView.frame != bounds { gameView.frame = bounds }
            return
        }
        let safeTop = max(view.safeAreaInsets.top, view.window?.safeAreaInsets.top ?? 0)
        let frame = GameScreenLayout.portraitRect(screen: bounds.size, safeTop: safeTop, aspect: portraitAspect)
        if gameView.frame != frame { gameView.frame = frame }
    }

    private func start() {
        // iOS 26 : sans le script universal.js, la demande de zone JIT du moteur ferait planter ou bloquer le jeu
        if RetrovaIsJITEnabled(), let message = RetrovaJITScriptMessage(RetrovaCheckJITScript()) {
            onError?(message)
            return
        }
        engine.prepare(scene: view.window?.windowScene) { [weak self] error in
            guard let self, !self.stopped else { return }
            if let error = error ?? self.engine.checkBeforeBoot() { self.onError?(error) } else { self.begin() }
        }
    }

    /// Moteur prêt : sa vue, la manette, puis le démarrage du jeu
    private func begin() {
        engine.applySettings()
        if let gameView = engine.gameView {
            view.addSubview(gameView)
            layoutGameView()
        }
        engine.connectInput(true)
        phase = .waitingForIdle(since: Date())
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        monitor = link
    }

    @objc private func tick() {
        switch phase {
        case .waitingForIdle(let since):
            if engine.isIdle {
                engine.boot(path: gamePath)
                phase = .booting(since: Date())
            } else if Date().timeIntervalSince(since) > Self.stopTimeout {
                fail("Le jeu précédent ne s'est pas arrêté. Quitte le jeu et relance-le.")
            }
        case .booting(let since):
            if engine.isRunning {
                phase = .running(marker: engine.frameMarker)
                onStarted?()
            } else if let error = engine.bootError {
                if engine.recoverBoot(path: gamePath) { phase = .booting(since: Date()) } else { fail(error) }
            } else if Date().timeIntervalSince(since) > engine.bootTimeout {
                fail("Le jeu ne démarre pas. Le détail est dans Documents › Journaux.")
            }
        case .running(let marker):
            if engine.hasShownFrame(since: marker) {
                phase = .playing
                onFirstFrame?()
            }
        case .playing:
            if let error = engine.runtimeError {
                monitor?.invalidate()
                monitor = nil
                fail(error)
            }
        }
    }

    private func fail(_ message: String) {
        phase = .playing
        onError?(message)
    }

    /// Réglages du moteur modifiés en jeu : appliqués dès que le jeu tourne (tout de suite s'il ne
    /// tourne pas en pause). Un moteur en pause ne traite pas toujours un changement de réglages (ARMSX2
    /// attendait la reprise, et l'écran restait figé) : on attend donc la reprise.
    func applyLiveSettings() {
        guard booted else { return }
        settingsPending = true
        if !paused { applyPendingSettings() }
    }

    private func applyPendingSettings() {
        guard settingsPending else { return }
        settingsPending = false
        settingsQueue.async { [engine] in engine.applySettings() }
    }

    func pauseEmulation() {
        paused = true
        engine.setPaused(true)
    }

    func resumeEmulation() {
        paused = false
        engine.setPaused(false)
        applyPendingSettings()
    }

    func stopEmulation() {
        stopped = true
        monitor?.invalidate()
        monitor = nil
        engine.connectInput(false)
        guard booted else { return }
        engine.stop()
        // La vue de jeu appartient au moteur et resservira au prochain lancement
        if let gameView = engine.gameView, gameView.superview === view { gameView.removeFromSuperview() }
    }

    // MARK: États

    func saveState(to path: String, done: @escaping (Bool, UIImage?) -> Void) {
        // Vignette prise avant l'écriture : c'est l'image que le joueur voit au moment de sauvegarder
        engine.captureThumbnail { [engine] image in
            engine.saveState(path: path) { ok in done(ok, ok ? image : nil) }
        }
    }

    func loadState(from path: String, done: @escaping (Bool) -> Void) {
        engine.loadState(path: path, done: done)
    }
}
