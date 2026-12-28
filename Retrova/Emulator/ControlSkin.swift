import SwiftUI
import UIKit

/// Manettes tactiles « style console » : les overlays de libretro/common-overlays (CC BY 4.0), convertis en JSON +
/// images dans assets/skins (scripts : make_skins.py). Chaque bouton a l'image de la console (croix et ronds de la PS1,
/// boutons colorés de la SNES…) et sa zone tactile ; les positions suivent le fichier d'origine.
struct ControlSkin: Decodable {
    struct Desc: Decodable {
        let names: [String]
        let x, y: CGFloat
        let shape: String
        let hw, hh: CGFloat
        let analog: Bool
        let range: CGFloat
        let image: String?
        /// Nom écrit sur le bouton (manette d'arcade) ; `labelY` : décalage, en fraction de la demi-hauteur
        var label: String? = nil
        /// Rôle dans le jeu, en petit sous la lettre
        var role: String? = nil
        var darkLabel: Bool? = nil
        var labelY: CGFloat? = nil
        /// Stick (et son socle) qui se recentre là où le pouce se pose
        var floats: Bool? = nil
        var isRound: Bool { shape == "radial" }
    }
    struct Overlay: Decodable {
        let alpha: Double
        let descs: [Desc]
        /// Le stick appuie aussi sur les directions ; nil = réglage de la console
        var stickPressesDpad: Bool? = nil
        /// L'image du jeu se touche aussi (pistolet) ; nil = réglage de la console
        var sharesScreen: Bool? = nil
    }
    let landscape: Overlay
    let portrait: Overlay
    let landscapeAnalog: Overlay?
    let portraitAnalog: Overlay?

    /// Réglage : « console » (style de la console, par défaut) ou « classic » (boutons de Rétrova)
    static let styleKey = "retrova.controls.skin"
    static func enabled() -> Bool { (UserDefaults.standard.string(forKey: styleKey) ?? "console") == "console" }

    private static var cache: [String: ControlSkin?] = [:]
    private static let index: [String: String] = {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("assets/skins/index.json"),
              let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map
    }()

    /// Le skin de la machine (une Famicom prend celui de la NES), s'il existe
    static func forConsole(_ console: Console) -> ControlSkin? {
        guard let folder = index[console.hardware.rawValue] else { return nil }
        if let cached = cache[folder] { return cached }
        let skin = Bundle.main.resourceURL
            .flatMap { try? Data(contentsOf: $0.appendingPathComponent("assets/skins/\(folder).json")) }
            .flatMap { try? JSONDecoder().decode(ControlSkin.self, from: $0) }
        cache[folder] = skin
        return skin
    }

    static func image(_ name: String) -> UIImage? {
        if let cached = images[name] { return cached }
        let image = Bundle.main.resourceURL.flatMap { UIImage(contentsOfFile: $0.appendingPathComponent("assets/skins/\(name)").path) }
        images[name] = image
        return image
    }
    private static var images: [String: UIImage] = [:]

    func overlay(landscape: Bool, analog: Bool) -> Overlay {
        if analog, let variant = landscape ? landscapeAnalog : portraitAnalog { return variant }
        return landscape ? self.landscape : portrait
    }
}

/// Place d'un bouton dans l'écran : positions en fractions de l'écran, tailles gardées dans les proportions du fichier
/// (dessiné pour un écran 16:9 couché ou 9:16 debout)
struct SkinMetrics {
    let size: CGSize
    var landscape: Bool { size.width > size.height }

    /// Taille des boutons : réglage « Taille » de la manette tactile, avec 0,7 en plus (les fichiers d'origine sont grands)
    var scale: CGFloat = 1
    static let baseScale: CGFloat = 0.7

    func center(_ d: ControlSkin.Desc) -> CGPoint { CGPoint(x: d.x * size.width, y: d.y * size.height) }
    func half(_ d: ControlSkin.Desc) -> CGSize {
        let k = scale * Self.baseScale
        return landscape ? CGSize(width: d.hw * size.height * 16 / 9 * k, height: d.hh * size.height * k)
                         : CGSize(width: d.hw * size.width * k, height: d.hh * size.width * 16 / 9 * k)
    }
}

/// La manette tactile au style de la console
struct SkinControlsView: View {
    /// Boutons à afficher : taille de l'écran, joystick demandé ou non
    let overlay: (CGSize, Bool) -> ControlSkin.Overlay
    let console: Console
    @AppStorage(SettingKey.controlsOpacity) private var opacity = 0.85
    @AppStorage(SettingKey.controlsScale) private var scale = 1.0
    @AppStorage private var useStick: Bool
    @State private var pressed: Set<Int> = []
    /// Décalage de chaque champignon de stick, par nom (« analog_left », « analog_right »)
    @State private var sticks: [String: CGSize] = [:]

    init(skin: ControlSkin, console: Console) {
        self.init(console: console) { skin.overlay(landscape: $0.width > $0.height, analog: $1) }
    }

    init(console: Console, overlay: @escaping (CGSize, Bool) -> ControlSkin.Overlay) {
        self.overlay = overlay
        self.console = console
        _useStick = AppStorage(wrappedValue: TouchLayout.defaultStick(console), SettingKey.touchStick(console))
    }

    var body: some View {
        GeometryReader { geo in
            let metrics = SkinMetrics(size: geo.size, scale: CGFloat(scale))
            let overlay = self.overlay(geo.size, useStick)
            ZStack(alignment: .topLeading) {
                ForEach(Array(overlay.descs.enumerated()), id: \.offset) { index, desc in
                    if let name = desc.image, let image = ControlSkin.image(name) {
                        let half = metrics.half(desc), center = metrics.center(desc)
                        let down = pressed.contains(index)
                        let shift = desc.analog ? sticks[desc.names.first ?? "", default: .zero]
                            : (desc.floats == true ? sticks[SkinTouchUIView.baseKey, default: .zero] : .zero)
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: half.width * 2, height: half.height * 2)
                            .overlay {
                                if let label = desc.label {
                                    VStack(spacing: 0) {
                                        Text(label)
                                        if let role = desc.role {
                                            Text(role)
                                                .font(.system(size: half.height * 0.24, weight: .bold, design: .rounded))
                                                .lineLimit(1)
                                        }
                                    }
                                        .font(.system(size: min(half.height * 0.62, half.width * 0.42), weight: .heavy, design: .rounded))
                                        .foregroundStyle(desc.darkLabel == true ? Color.black.opacity(0.85) : .white)
                                        .multilineTextAlignment(.center)
                                        .lineLimit(label.contains(" ") && desc.isRound ? 2 : 1)
                                        .minimumScaleFactor(0.35)
                                        .frame(width: half.width * (desc.isRound ? 1.25 : 1.6))
                                        .offset(y: half.height * (desc.labelY ?? 0))
                                }
                            }
                            .scaleEffect(down ? 0.92 : 1)
                            .opacity(down ? 1 : 0.8)
                            .offset(x: center.x - half.width + shift.width,
                                    y: center.y - half.height + shift.height)
                    }
                }
                .allowsHitTesting(false)
                SkinTouchSurface(overlay: overlay, metrics: metrics, drivesDpad: overlay.stickPressesDpad ?? console.stickDrivesDpad, sharesScreen: overlay.sharesScreen ?? console.hasFrontTouchscreen) { pressed, sticks in
                    self.pressed = pressed
                    self.sticks = sticks
                }
            }
            .opacity(opacity)
        }
        .ignoresSafeArea()
    }
}

/// Surface qui suit tous les doigts : chacun presse le bouton sous lui (il peut glisser d'un bouton à l'autre,
/// comme sur une croix), et envoie les boutons au moteur.
struct SkinTouchSurface: UIViewRepresentable {
    let overlay: ControlSkin.Overlay
    let metrics: SkinMetrics
    let drivesDpad: Bool
    let sharesScreen: Bool
    let onChange: (Set<Int>, [String: CGSize]) -> Void

    func makeUIView(context: Context) -> SkinTouchUIView {
        let view = SkinTouchUIView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: SkinTouchUIView, context: Context) {
        if view.descs.count != overlay.descs.count || view.metrics.size != metrics.size || view.metrics.scale != metrics.scale { view.releaseAll() }
        view.descs = overlay.descs
        view.metrics = metrics
        view.drivesDpad = drivesDpad
        view.sharesScreen = sharesScreen
        view.onChange = onChange
    }

    static func dismantleUIView(_ view: SkinTouchUIView, coordinator: ()) { view.releaseAll() }
}

final class SkinTouchUIView: UIView {
    var descs: [ControlSkin.Desc] = []
    var metrics = SkinMetrics(size: .zero)
    var onChange: ((Set<Int>, [String: CGSize]) -> Void)?

    private var touchDesc: [UITouch: Int] = [:]      // bouton sous chaque doigt
    /// Sticks tenus : le doigt de chacun, son bouton dans `descs` et son inclinaison (-1 à 1)
    private struct Stick { let index: Int; var vector: CGSize = .zero; var origin: CGPoint }
    /// Décalage du socle d'un stick flottant, dans les valeurs envoyées à l'affichage
    static let baseKey = "socle"
    /// Stick flottant : course du pouce et écart possible du centre, en fraction de sa taille
    private static let floatingThrow: CGFloat = 0.55, floatingDrift: CGFloat = 0.5
    private var sticks: [UITouch: Stick] = [:]
    private var sent: Set<String> = []
    /// Dernière valeur envoyée à chaque stick (0 gauche, 1 droit) : seuls les changements partent
    private var sentSticks: [CGSize] = [.zero, .zero]
    /// Consoles sans stick utile : le stick gauche appuie aussi sur la croix
    var drivesDpad = false
    /// L'image du jeu est un écran tactile (PS Vita) : un doigt hors des boutons lui revient, même stick tenu
    var sharesScreen = false

    // MARK: Zones tactiles

    /// Distance normalisée au centre du bouton si le point est dans sa zone (agrandie par `range`, au plus 1,4), sinon nil
    private func score(_ p: CGPoint, _ d: ControlSkin.Desc) -> CGFloat? {
        let c = metrics.center(d), h = metrics.half(d)
        let range = min(d.range, 1.4)
        let nx = abs(p.x - c.x) / (h.width * range), ny = abs(p.y - c.y) / (h.height * range)
        if d.isRound { let r = (nx * nx + ny * ny).squareRoot(); return r <= 1 ? r : nil }
        return max(nx, ny) <= 1 ? max(nx, ny) : nil
    }

    private func analogIndex(at p: CGPoint) -> Int? {
        descs.indices.first { descs[$0].analog && score(p, descs[$0]) != nil }
    }

    private func buttonIndex(at p: CGPoint) -> Int? {
        var best: (Int, CGFloat)?
        for (i, d) in descs.enumerated() where !d.names.isEmpty && !d.analog {
            if let s = score(p, d), best == nil || s < best!.1 { best = (i, s) }
        }
        return best?.0
    }

    // MARK: Doigts

    /// Seuls les boutons reçoivent les touchers : le reste de l'écran laisse passer le toucher qui fait apparaître
    /// pause, avance rapide et réglages (en haut de l'écran de jeu)
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if !sharesScreen && (!sticks.isEmpty || !touchDesc.isEmpty) { return super.hitTest(point, with: event) }
        return analogIndex(at: point) != nil || buttonIndex(at: point) != nil ? self : nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { update(touches) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { update(touches) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }

    private func update(_ touches: Set<UITouch>) {
        for touch in touches {
            let p = touch.location(in: self)
            if sticks[touch] == nil, touchDesc[touch] == nil, let i = analogIndex(at: p),
               !sticks.values.contains(where: { $0.index == i }),
               descs[i].floats != true || buttonIndex(at: p) == nil {
                sticks[touch] = Stick(index: i, origin: descs[i].floats == true ? floatingOrigin(p, descs[i]) : metrics.center(descs[i]))
            }
            if let i = sticks[touch]?.index {
                let floats = descs[i].floats == true
                let h = metrics.half(descs[i]), course = floats ? Self.floatingThrow : 1
                var c = sticks[touch]?.origin ?? metrics.center(descs[i])
                if floats {
                    // Le pouce dépasse la course : le centre le suit, un changement de direction répond tout de suite
                    let far = hypot(p.x - c.x, p.y - c.y), limit = h.width * course
                    if far > limit {
                        c = floatingOrigin(CGPoint(x: p.x - (p.x - c.x) * limit / far, y: p.y - (p.y - c.y) * limit / far), descs[i])
                        sticks[touch]?.origin = c
                    }
                }
                var dx = (p.x - c.x) / (h.width * course), dy = (p.y - c.y) / (h.height * course)
                let len = (dx * dx + dy * dy).squareRoot()
                if len > 1 { dx /= len; dy /= len }
                sticks[touch]?.vector = CGSize(width: dx, height: dy)
            } else if let i = buttonIndex(at: p) { touchDesc[touch] = i } else { touchDesc[touch] = nil }
        }
        push()
    }

    /// Centre d'un stick flottant pour un pouce posé en `p` : sous le pouce, sans trop s'éloigner de sa place
    private func floatingOrigin(_ p: CGPoint, _ d: ControlSkin.Desc) -> CGPoint {
        let c = metrics.center(d), reach = metrics.half(d).width * Self.floatingDrift
        let far = hypot(p.x - c.x, p.y - c.y)
        guard far > reach else { return p }
        return CGPoint(x: c.x + (p.x - c.x) * reach / far, y: c.y + (p.y - c.y) * reach / far)
    }

    private func finish(_ touches: Set<UITouch>) {
        for touch in touches {
            touchDesc[touch] = nil
            sticks[touch] = nil
        }
        push()
    }

    func releaseAll() {
        touchDesc.removeAll(); sticks.removeAll()
        push()
    }

    // MARK: Envoi au moteur

    private func push() {
        let active = Set(touchDesc.values)
        var names = Set<String>()
        for i in active { descs[i].names.forEach { names.insert($0) } }
        var vectors: [String: CGSize] = [:]
        for stick in sticks.values { vectors[descs[stick.index].names.first ?? ""] = stick.vector }
        if drivesDpad, let v = vectors["analog_left"] {
            if v.width < -Self.dpadThreshold { names.insert("left") }
            if v.width > Self.dpadThreshold { names.insert("right") }
            if v.height < -Self.dpadThreshold { names.insert("up") }
            if v.height > Self.dpadThreshold { names.insert("down") }
        }
        for name in sent.subtracting(names) { apply(name, false) }
        for name in names.subtracting(sent) { apply(name, true) }
        if active.contains(where: { i in descs[i].names.contains { !sent.contains($0) } }) { Haptics.tap() }
        sent = names

        // Stick droit : le vrai, ou les boutons C de la N64 (chaque direction pousse le stick, plusieurs s'additionnent)
        let rx = (names.contains("r_x_plus") ? 1 : 0) - (names.contains("r_x_minus") ? 1 : 0)
        let ry = (names.contains("r_y_plus") ? 1 : 0) - (names.contains("r_y_minus") ? 1 : 0)
        let values = [vectors["analog_left"] ?? .zero, vectors["analog_right"] ?? CGSize(width: rx, height: ry)]
        for (i, value) in values.enumerated() where value != sentSticks[i] {
            sentSticks[i] = value
            RetrovaSetAnalog(0, i, Float(value.width), Float(value.height))
        }

        var offsets: [String: CGSize] = [:]
        for stick in sticks.values {
            let half = metrics.half(descs[stick.index]), range = min(half.width, half.height) * 0.45
            let c = metrics.center(descs[stick.index])
            let base = descs[stick.index].floats == true ? CGSize(width: stick.origin.x - c.x, height: stick.origin.y - c.y) : .zero
            if descs[stick.index].floats == true { offsets[Self.baseKey] = base }
            offsets[descs[stick.index].names.first ?? ""] = CGSize(width: base.width + stick.vector.width * range,
                                                                   height: base.height + stick.vector.height * range)
        }
        onChange?(active, offsets)
    }

    /// Inclinaison du stick qui compte comme un appui sur la croix
    private static let dpadThreshold: CGFloat = 0.45

    private func apply(_ name: String, _ down: Bool) {
        switch name {
        case "a": RetrovaSetButton(0, .faceRight, down)
        case "b": RetrovaSetButton(0, .faceBottom, down)
        case "x": RetrovaSetButton(0, .faceTop, down)
        case "y": RetrovaSetButton(0, .faceLeft, down)
        case "l": RetrovaSetButton(0, .shoulderL, down)
        case "r": RetrovaSetButton(0, .shoulderR, down)
        case "l2": RetrovaSetTrigger(0, false, down ? 1 : 0); RetrovaSetButton(0, .triggerL, down)
        case "r2": RetrovaSetTrigger(0, true, down ? 1 : 0); RetrovaSetButton(0, .triggerR, down)
        case "l3": RetrovaSetButton(0, .thumbL, down)
        case "r3": RetrovaSetButton(0, .thumbR, down)
        case "start": RetrovaSetButton(0, .start, down)
        case "menu": if down { NotificationCenter.default.post(name: .retrovaOpenGameMenu, object: nil) }
        case "select": RetrovaSetButton(0, .select, down)
        case "up": RetrovaSetButton(0, .up, down)
        case "down": RetrovaSetButton(0, .down, down)
        case "left": RetrovaSetButton(0, .left, down)
        case "right": RetrovaSetButton(0, .right, down)
        default: break
        }
    }
}

extension Notification.Name {
    /// Bouton MENU d'une manette tactile : ouvre le menu de pause
    static let retrovaOpenGameMenu = Notification.Name("RetrovaOpenGameMenu")
}
