import UIKit
import Combine

/// Manette tactile des menus et partage du tactile, comme la « touch overlay » d'ES-DE (Android).
///
/// Sans manette :
///  - « Manette tactile » (comme ES-DE) : croix, A B X Y, L R, ⧉ et ☰ à l'écran, et le reste de l'écran ne répond
///    plus au doigt : on se déplace uniquement avec ces boutons ;
///  - « Toucher l'écran » : pas de manette tactile, on touche l'interface directement.
/// Avec une manette connectée (la manette tactile disparaît toujours) :
///  - « Toucher reste possible » : la manette et le doigt marchent tous les deux ;
///  - « Manette seulement » : 100 % console, l'écran ne répond plus au doigt.
/// Toujours rendus au doigt : alertes et choix d'iOS, sélecteur de fichiers, clavier ouvert. Pendant une partie,
/// rien de tout ça : le jeu a sa propre manette tactile.
/// Secours : quatre doigts posés deux secondes rendent le tactile direct.
/// Boutons : graphismes d'ES-DE (licence MIT, assets/touch-esde/LICENSE.txt).
enum MenuTouchSettings {
    static let modeKey = "retrova.menuTouch.mode"                     // "overlay" | "direct"
    static let controllerModeKey = "retrova.menuTouch.withController" // "touch" | "none"
    static let sizeKey = "retrova.menuTouch.size"
    static let opacityKey = "retrova.menuTouch.opacity"
    static let fadeKey = "retrova.menuTouch.fade"

    static let defaultSize = 1.0
    static let defaultOpacity = 0.8
    /// Secondes sans toucher avant qu'elle s'efface ; 0 = toujours visible
    static let defaultFade = 0.0

    static var overlayMode: Bool { (UserDefaults.standard.string(forKey: modeKey) ?? "overlay") == "overlay" }
    static var touchWithController: Bool { (UserDefaults.standard.string(forKey: controllerModeKey) ?? "touch") == "touch" }

    static func image(_ name: String) -> UIImage? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("assets/touch-esde/button_\(name).png") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
}

@MainActor
final class MenuTouchController: ObservableObject {
    static let shared = MenuTouchController()

    /// Le doigt ne sert plus sur l'interface : les boutons tactiles de l'accueil (ⓘ + ⚙) s'effacent
    @Published private(set) var touchBlocked = false

    private weak var gamepads: GamepadManager?
    private var window: MenuTouchWindow?
    private var bag: Set<AnyCancellable> = []
    private var fadeTimer: Timer?
    private var keyboardVisible = false
    /// Partie en cours : ni manette tactile des menus, ni blocage
    var playing = false { didSet { if playing != oldValue { refresh() } } }

    /// ES-DE intégré à l'écran : ni manette tactile de Rétrova, ni boutons de la manette pour Rétrova
    func handOver(_ external: Bool) {
        gamepads?.suspended = external
        playing = external
    }

    /// Appelé quand la bibliothèque s'affiche (une seule fenêtre est créée)
    func install(gamepads: GamepadManager) {
        guard window == nil else { return }
        self.gamepads = gamepads
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = MenuTouchWindow(windowScene: scene)
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        window.backgroundColor = .clear
        window.controller = self
        let root = MenuTouchViewController()
        root.controller = self
        window.rootViewController = root
        self.window = window
        gamepads.$connectedName.receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &bag)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }.store(in: &bag)
        NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)
            .sink { [weak self] _ in self?.keyboardVisible = true }.store(in: &bag)
        NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)
            .sink { [weak self] _ in self?.keyboardVisible = false }.store(in: &bag)
        refresh()
        // iOS ne prévient pas quand un sélecteur s'ouvre ou se ferme : on regarde quatre fois par seconde
        poll = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.updateButtons() }
        }
    }

    private var poll: Timer?
    private var hasController: Bool { gamepads?.connectedName != nil }
    var showsButtons: Bool { !playing && !hasController && MenuTouchSettings.overlayMode }
    /// Le doigt ne sert plus qu'aux boutons (ou plus du tout, manette branchée)
    var blocksTouch: Bool {
        guard !playing else { return false }
        return hasController ? !MenuTouchSettings.touchWithController : MenuTouchSettings.overlayMode
    }

    func refresh() {
        guard let window else { return }
        window.isHidden = !(showsButtons || blocksTouch)
        if touchBlocked != blocksTouch { touchBlocked = blocksTouch }
        updateButtons()
        wake()
    }

    private var buttonsShown: Bool?

    /// Les boutons tactiles s'effacent quand iOS a la main (sélecteur de fichiers, alerte, clavier) : sinon ils
    /// restent dessinés par-dessus, alors que le doigt, lui, passe à iOS. Retour de Kacem (13 déc.).
    private func updateButtons() {
        let show = showsButtons && !systemNeedsTouch
        guard show != buttonsShown else { return }
        buttonsShown = show
        (window?.rootViewController as? MenuTouchViewController)?.update(showButtons: show)
    }

    /// iOS a la main (alerte, choix, sélecteur de fichiers ou de photos, clavier) : le doigt passe toujours
    var systemNeedsTouch: Bool {
        if keyboardVisible { return true }
        let windows = window?.windowScene?.windows ?? []
        var top = (windows.first { $0 !== window && $0.isKeyWindow } ?? windows.first { $0 !== window })?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        guard let top else { return false }
        if top is UIAlertController || top is UIDocumentPickerViewController || top is UIActivityViewController { return true }
        // Sélecteurs d'iOS affichés par un autre processus ou sous un autre nom (LiveContainer, iOS récents)
        let name = NSStringFromClass(type(of: top)).lowercased()
        return ["picker", "documentbrowser", "documentmenu", "remoteview", "fileprovider", "safari"].contains { name.contains($0) }
    }

    // MARK: Effacement

    func wake() {
        fadeTimer?.invalidate()
        root?.setAwake(true)
        let fade = UserDefaults.standard.object(forKey: MenuTouchSettings.fadeKey) as? Double ?? MenuTouchSettings.defaultFade
        guard fade > 0 else { return }
        fadeTimer = Timer.scheduledTimer(withTimeInterval: fade, repeats: false) { [weak self] _ in
            DispatchQueue.main.async { self?.root?.setAwake(false) }
        }
    }

    private var root: MenuTouchViewController? { window?.rootViewController as? MenuTouchViewController }

    // MARK: Boutons

    func press(_ command: NavCommand) {
        wake()
        if UserDefaults.standard.object(forKey: SettingKey.haptics) as? Bool ?? true {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        gamepads?.pressFromTouch(command)
    }

    func release(_ command: NavCommand) {
        gamepads?.releaseFromTouch(command)
    }

    /// Secours : quatre doigts deux secondes → tactile direct partout
    func emergencyUnlock() {
        UserDefaults.standard.set("direct", forKey: MenuTouchSettings.modeKey)
        UserDefaults.standard.set("touch", forKey: MenuTouchSettings.controllerModeKey)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        refresh()
    }
}

/// Fenêtre au-dessus de l'appli : elle garde les touchers des boutons et, quand le tactile est réservé à la
/// manette, absorbe tous les autres ; sinon elle les laisse passer à l'interface
final class MenuTouchWindow: UIWindow {
    weak var controller: MenuTouchController?
    private var unlockTimer: Timer?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if hit is MenuTouchButton { return hit }
        guard let controller, controller.blocksTouch, !controller.systemNeedsTouch else { return nil }
        return rootViewController?.view
    }

    override func sendEvent(_ event: UIEvent) {
        super.sendEvent(event)
        guard event.type == .touches else { return }
        controller?.wake()
        let down = (event.allTouches ?? []).filter { $0.phase != .ended && $0.phase != .cancelled }.count
        if down >= 4 {
            if unlockTimer == nil {
                unlockTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
                    DispatchQueue.main.async {
                        self?.unlockTimer = nil
                        self?.controller?.emergencyUnlock()
                    }
                }
            }
        } else {
            unlockTimer?.invalidate()
            unlockTimer = nil
        }
    }
}

final class MenuTouchViewController: UIViewController {
    weak var controller: MenuTouchController?
    private var buttons: [MenuTouchButton] = []
    private var awake = true

    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        let specs: [(String, NavCommand, Double)] = [
            ("dpad", .left, 0), ("dpad", .up, 90), ("dpad", .right, 180), ("dpad", .down, 270),
            ("a", .confirm, 0), ("b", .back, 0), ("x", .secondary, 0), ("y", .alternate, 0),
            ("shoulder_l", .previousTab, 0), ("shoulder_r", .nextTab, 0), ("back", .search, 0), ("start", .options, 0),
            ("trigger_l", .firstItem, 0), ("trigger_r", .lastItem, 0)
        ]
        for (name, command, angle) in specs {
            let button = MenuTouchButton(image: MenuTouchSettings.image(name), command: command, angle: angle)
            button.onPress = { [weak self] in self?.controller?.press($0) }
            button.onRelease = { [weak self] in self?.controller?.release($0) }
            buttons.append(button)
            view.addSubview(button)
        }
    }

    func update(showButtons: Bool) {
        loadViewIfNeeded()
        buttons.forEach { $0.isHidden = !showButtons }
        view.setNeedsLayout()
    }

    func setAwake(_ value: Bool) {
        awake = value
        let opacity = UserDefaults.standard.object(forKey: MenuTouchSettings.opacityKey) as? Double ?? MenuTouchSettings.defaultOpacity
        let alpha = CGFloat(value ? opacity : 0.08)
        guard buttons.first?.alpha != alpha else { return }
        UIView.animate(withDuration: 0.3) { self.buttons.forEach { $0.alpha = alpha } }
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .all }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = UserDefaults.standard.object(forKey: MenuTouchSettings.sizeKey) as? Double ?? MenuTouchSettings.defaultSize
        let bounds = view.bounds
        let insets = view.safeAreaInsets
        let landscape = bounds.width > bounds.height
        let u = CGFloat((landscape ? 50.0 : 46.0) * size)
        let arm = CGSize(width: 1.0 * u, height: 0.77 * u)
        let standing = CGSize(width: arm.height, height: arm.width)
        let reach = arm.width / 2 + 0.12 * u
        let round = CGSize(width: 1.0 * u, height: 1.0 * u)
        let shoulder = CGSize(width: 2.0 * u, height: 0.78 * u)
        let small = CGSize(width: 1.0 * u, height: 0.78 * u)
        let gap = 0.12 * u
        let dpad, face: CGPoint
        let places: [CGPoint]
        if landscape {
            // Comme ES-DE sur Android : tout dans les coins de l'écran. À gauche L, LT puis ☰ en haut et la croix
            // en bas ; à droite R, RT puis ⧉ en haut et A B X Y en bas. Les coins sont libres : l'île est au milieu.
            let edge: CGFloat = 22
            let left = edge, right = bounds.width - edge
            let top: CGFloat = 10
            let bottom = bounds.height - max(insets.bottom * 0.4, 8)
            dpad = CGPoint(x: left + reach + arm.width / 2, y: bottom - reach - arm.width / 2)
            face = CGPoint(x: right - 1.05 * u - round.width / 2, y: bottom - 1.05 * u - round.height / 2)
            let l = CGPoint(x: left + shoulder.width / 2, y: top + shoulder.height / 2)
            let lt = CGPoint(x: l.x, y: l.y + shoulder.height + gap)
            let menu = CGPoint(x: left + small.width / 2, y: lt.y + shoulder.height / 2 + gap + small.height / 2)
            let r = CGPoint(x: right - shoulder.width / 2, y: l.y)
            let rt = CGPoint(x: r.x, y: lt.y)
            let select = CGPoint(x: right - small.width / 2, y: menu.y)
            places = [l, r, select, menu, lt, rt]
        } else {
            // Debout : croix et A B X Y en bas, L R et LT RT au-dessus, ⧉ et ☰ au centre
            let left = insets.left + 14, right = bounds.width - insets.right - 14
            let bottom = bounds.height - max(insets.bottom, 8) - 6
            dpad = CGPoint(x: left + reach + arm.width / 2, y: bottom - reach - arm.width / 2)
            face = CGPoint(x: right - 1.05 * u - round.width / 2, y: bottom - 1.05 * u - round.height / 2)
            let lt = CGPoint(x: left + shoulder.width / 2, y: min(dpad.y, face.y) - 2.75 * u)
            let l = CGPoint(x: lt.x, y: lt.y - shoulder.height - gap)
            let rt = CGPoint(x: right - shoulder.width / 2, y: lt.y)
            let r = CGPoint(x: rt.x, y: l.y)
            let select = CGPoint(x: bounds.midX - 0.65 * u, y: lt.y)
            let menu = CGPoint(x: bounds.midX + 0.65 * u, y: lt.y)
            places = [l, r, select, menu, lt, rt]
        }
        let frames: [CGRect] = [
            rect(CGPoint(x: dpad.x - reach, y: dpad.y), arm),
            rect(CGPoint(x: dpad.x, y: dpad.y - reach), standing),
            rect(CGPoint(x: dpad.x + reach, y: dpad.y), arm),
            rect(CGPoint(x: dpad.x, y: dpad.y + reach), standing),
            rect(CGPoint(x: face.x, y: face.y + 1.05 * u), round),
            rect(CGPoint(x: face.x + 1.05 * u, y: face.y), round),
            rect(CGPoint(x: face.x - 1.05 * u, y: face.y), round),
            rect(CGPoint(x: face.x, y: face.y - 1.05 * u), round),
            rect(places[0], shoulder), rect(places[1], shoulder), rect(places[2], small), rect(places[3], small),
            rect(places[4], shoulder), rect(places[5], shoulder)
        ]
        for (button, frame) in zip(buttons, frames) {
            button.place(in: frame, arm: arm)
        }
        let opacity = UserDefaults.standard.object(forKey: MenuTouchSettings.opacityKey) as? Double ?? MenuTouchSettings.defaultOpacity
        buttons.forEach { $0.alpha = CGFloat(awake ? opacity : 0.08) }
    }

    private func rect(_ center: CGPoint, _ size: CGSize) -> CGRect {
        CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }
}

/// Un bouton : appuyé dès que le doigt se pose, relâché quand il se lève
final class MenuTouchButton: UIView {
    let command: NavCommand
    var onPress: (NavCommand) -> Void = { _ in }
    var onRelease: (NavCommand) -> Void = { _ in }
    private let imageView = UIImageView()
    private let angle: Double
    private var down = 0

    init(image: UIImage?, command: NavCommand, angle: Double) {
        self.command = command
        self.angle = angle
        super.init(frame: .zero)
        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.alpha = 0.9
        addSubview(imageView)
        isMultipleTouchEnabled = true
    }

    required init?(coder: NSCoder) { nil }

    /// Les flèches de la croix gardent leur image couchée, tournée vers le centre
    func place(in frame: CGRect, arm: CGSize) {
        transform = .identity
        self.frame = frame
        imageView.transform = .identity
        imageView.bounds = CGRect(origin: .zero, size: angle == 0 ? frame.size : arm)
        imageView.center = CGPoint(x: frame.width / 2, y: frame.height / 2)
        imageView.transform = CGAffineTransform(rotationAngle: CGFloat(angle * .pi / 180))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if down == 0 { onPress(command); highlight(true) }
        down += touches.count
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches.count) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches.count) }

    private func lift(_ count: Int) {
        down = max(0, down - count)
        if down == 0 { onRelease(command); highlight(false) }
    }

    private func highlight(_ on: Bool) {
        UIView.animate(withDuration: 0.08) {
            self.transform = on ? CGAffineTransform(scaleX: 0.9, y: 0.9) : .identity
            self.imageView.alpha = on ? 1 : 0.9
        }
    }
}
