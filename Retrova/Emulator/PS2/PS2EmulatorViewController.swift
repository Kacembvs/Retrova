import UIKit

/// Écran du moteur PS2 intégré : la vue où ARMSX2 dessine (Metal) est placée dans Rétrova, qui garde
/// son interface (menu pause, états, contrôles tactiles, manette).
final class PS2EmulatorViewController: UIViewController, EmulationController {
    var onError: ((String) -> Void)?
    var onStarted: (() -> Void)?
    var onFirstFrame: (() -> Void)?
    private(set) var statsText = ""

    var speed = 1 {
        didSet { PS2Kit.api?.setSpeed(Int32(speed * 100)) }
    }

    private let gamePath: String
    private var booted = false
    private var firstFrameSeen = false
    /// Vérifie l'état réel du moteur (première image, statistiques) : pas de délai deviné
    private var monitor: CADisplayLink?
    private var lastStats = Date.distantPast
    private static let statsInterval: TimeInterval = 1

    init(gamePath: String) {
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
        start()
    }

    private func start() {
        guard let api = PS2Kit.api else {
            onError?(PS2Kit.loadError ?? "Le moteur PS2 est indisponible.")
            return
        }
        let scene = view.window?.windowScene.map { Unmanaged.passUnretained($0).toOpaque() }
        guard api.prepare(scene) else {
            onError?("Le moteur PS2 n'a pas pu démarrer. Le détail est dans Documents › Journaux › ps2.log.")
            return
        }
        // BIOS choisi dans Réglages › PlayStation 2 (sinon le premier valide)
        let available = Storage.biosFiles(for: .ps2)
        let chosen = UserDefaults.standard.string(forKey: SettingKey.ps2BIOS) ?? ""
        let bios = available.contains(chosen) ? chosen : (available.first ?? "")
        guard bios.withCString({ api.useBIOS($0) }) else {
            onError?("Il faut un BIOS PS2 (fichier scph….bin de ta console). Ajoute-le avec Réglages › BIOS, ou copie-le dans Documents › PS2 › bios.")
            return
        }
        PS2Settings.apply(api)
        if let pointer = api.gameView() {
            let gameView = Unmanaged<UIView>.fromOpaque(pointer).takeUnretainedValue()
            gameView.frame = view.bounds
            gameView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(gameView)
        }
        PS2Kit.connectInput(true)
        gamePath.withCString { api.boot($0) }
        onStarted?()
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        monitor = link
    }

    @objc private func tick() {
        guard let api = PS2Kit.api else { return }
        if !firstFrameSeen, api.frameNumber() > 0 {
            firstFrameSeen = true
            onFirstFrame?()
        }
        let now = Date()
        if now.timeIntervalSince(lastStats) >= Self.statsInterval {
            lastStats = now
            statsText = String(format: "%.0f i/s · vitesse %.0f %% · ARMSX2", api.fps(), api.speed())
        }
    }

    /// Réglages d'ARMSX2 modifiés en jeu : appliqués tout de suite
    func applyLiveSettings() {
        guard booted, let api = PS2Kit.api else { return }
        PS2Settings.apply(api)
    }

    func pauseEmulation() { PS2Kit.api?.setPaused(true) }
    func resumeEmulation() { PS2Kit.api?.setPaused(false) }

    func stopEmulation() {
        monitor?.invalidate()
        monitor = nil
        PS2Kit.connectInput(false)
        guard booted, let api = PS2Kit.api else { return }
        api.stop()
        // La vue de jeu appartient au moteur et resservira au prochain lancement
        if let pointer = api.gameView() {
            Unmanaged<UIView>.fromOpaque(pointer).takeUnretainedValue().removeFromSuperview()
        }
    }

    // MARK: États

    /// Contexte des fonctions C : la closure de fin, gardée en vie jusqu'à l'appel
    private final class Completion<T> {
        let done: (T) -> Void
        init(_ done: @escaping (T) -> Void) { self.done = done }
    }

    func saveState(to path: String, done: @escaping (Bool, UIImage?) -> Void) {
        guard let api = PS2Kit.api else { done(false, nil); return }
        // Vignette prise avant l'écriture : c'est l'image que le joueur voit au moment de sauvegarder
        capture { image in
            let context = Unmanaged.passRetained(Completion<Bool> { ok in done(ok, ok ? image : nil) }).toOpaque()
            path.withCString { pointer in
                api.saveState(pointer, { ok, context in
                    guard let context else { return }
                    Unmanaged<Completion<Bool>>.fromOpaque(context).takeRetainedValue().done(ok)
                }, context)
            }
        }
    }

    func loadState(from path: String, done: @escaping (Bool) -> Void) {
        guard let api = PS2Kit.api else { done(false); return }
        let context = Unmanaged.passRetained(Completion<Bool>(done)).toOpaque()
        path.withCString { pointer in
            api.loadState(pointer, { ok, context in
                guard let context else { return }
                Unmanaged<Completion<Bool>>.fromOpaque(context).takeRetainedValue().done(ok)
            }, context)
        }
    }

    private func capture(_ done: @escaping (UIImage?) -> Void) {
        guard let api = PS2Kit.api else { done(nil); return }
        let context = Unmanaged.passRetained(Completion<UIImage?>(done)).toOpaque()
        api.capture({ bytes, length, context in
            guard let context else { return }
            let image = bytes.flatMap { UIImage(data: Data(bytes: $0, count: Int(length))) }
            Unmanaged<Completion<UIImage?>>.fromOpaque(context).takeRetainedValue().done(image)
        }, context)
    }
}
