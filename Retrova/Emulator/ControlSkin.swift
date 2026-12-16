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
        var isRound: Bool { shape == "radial" }
    }
    struct Overlay: Decodable {
        let alpha: Double
        let descs: [Desc]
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
    private static let baseScale: CGFloat = 0.7

    func center(_ d: ControlSkin.Desc) -> CGPoint { CGPoint(x: d.x * size.width, y: d.y * size.height) }
    func half(_ d: ControlSkin.Desc) -> CGSize {
        let k = scale * Self.baseScale
        return landscape ? CGSize(width: d.hw * size.height * 16 / 9 * k, height: d.hh * size.height * k)
                         : CGSize(width: d.hw * size.width * k, height: d.hh * size.width * 16 / 9 * k)
    }
}

/// La manette tactile au style de la console
struct SkinControlsView: View {
    let skin: ControlSkin
    let console: Console
    @AppStorage(SettingKey.controlsOpacity) private var opacity = 0.85
    @AppStorage(SettingKey.controlsScale) private var scale = 1.0
    @AppStorage private var useStick: Bool
    @State private var pressed: Set<Int> = []
    @State private var stick: CGSize = .zero

    init(skin: ControlSkin, console: Console) {
        self.skin = skin
        self.console = console
        _useStick = AppStorage(wrappedValue: TouchLayout.defaultStick(console), SettingKey.touchStick(console))
    }

    var body: some View {
        GeometryReader { geo in
            let metrics = SkinMetrics(size: geo.size, scale: CGFloat(scale))
            let overlay = skin.overlay(landscape: metrics.landscape, analog: useStick && console.hardware == .n64)
            ZStack(alignment: .topLeading) {
                ForEach(Array(overlay.descs.enumerated()), id: \.offset) { index, desc in
                    if let name = desc.image, let image = ControlSkin.image(name) {
                        let half = metrics.half(desc), center = metrics.center(desc)
                        let down = pressed.contains(index)
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: half.width * 2, height: half.height * 2)
                            .scaleEffect(down ? 0.92 : 1)
                            .opacity(down ? 1 : 0.8)
                            .offset(x: center.x - half.width + (desc.analog ? stick.width : 0),
                                    y: center.y - half.height + (desc.analog ? stick.height : 0))
                    }
                }
                .allowsHitTesting(false)
                SkinTouchSurface(overlay: overlay, metrics: metrics) { pressed, stick in
                    self.pressed = pressed
                    self.stick = stick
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
    let onChange: (Set<Int>, CGSize) -> Void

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
        view.onChange = onChange
    }

    static func dismantleUIView(_ view: SkinTouchUIView, coordinator: ()) { view.releaseAll() }
}

final class SkinTouchUIView: UIView {
    var descs: [ControlSkin.Desc] = []
    var metrics = SkinMetrics(size: .zero)
    var onChange: ((Set<Int>, CGSize) -> Void)?

    private var touchDesc: [UITouch: Int] = [:]      // bouton sous chaque doigt
    private var stickTouch: UITouch?
    private var stickVector: CGSize = .zero
    private var sent: Set<String> = []
    private var sentStick = false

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
        if stickTouch != nil || !touchDesc.isEmpty { return super.hitTest(point, with: event) }
        return analogIndex(at: point) != nil || buttonIndex(at: point) != nil ? self : nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { update(touches) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { update(touches) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }

    private func update(_ touches: Set<UITouch>) {
        for touch in touches {
            let p = touch.location(in: self)
            if touch === stickTouch || (stickTouch == nil && touchDesc[touch] == nil && analogIndex(at: p) != nil) {
                if let i = analogIndex(at: p) ?? descs.indices.first(where: { descs[$0].analog }) {
                    stickTouch = touch
                    let c = metrics.center(descs[i]), h = metrics.half(descs[i])
                    var dx = (p.x - c.x) / h.width, dy = (p.y - c.y) / h.height
                    let len = (dx * dx + dy * dy).squareRoot()
                    if len > 1 { dx /= len; dy /= len }
                    stickVector = CGSize(width: dx, height: dy)
                }
            } else if let i = buttonIndex(at: p) { touchDesc[touch] = i } else { touchDesc[touch] = nil }
        }
        push()
    }

    private func finish(_ touches: Set<UITouch>) {
        for touch in touches {
            touchDesc[touch] = nil
            if touch === stickTouch { stickTouch = nil; stickVector = .zero }
        }
        push()
    }

    func releaseAll() {
        touchDesc.removeAll(); stickTouch = nil; stickVector = .zero
        push()
    }

    // MARK: Envoi au moteur

    private func push() {
        let active = Set(touchDesc.values)
        var names = Set<String>()
        for i in active { descs[i].names.forEach { names.insert($0) } }
        for name in sent.subtracting(names) { apply(name, false) }
        for name in names.subtracting(sent) { apply(name, true) }
        if !names.subtracting(sent).isEmpty { Haptics.tap() }
        sent = names

        // Stick droit (boutons C de la N64) : chaque direction pousse le stick, plusieurs s'additionnent
        let rx = (names.contains("r_x_plus") ? 1 : 0) - (names.contains("r_x_minus") ? 1 : 0)
        let ry = (names.contains("r_y_plus") ? 1 : 0) - (names.contains("r_y_minus") ? 1 : 0)
        RetrovaSetAnalog(0, 1, Float(rx), Float(ry))

        // Stick gauche
        if stickTouch != nil || sentStick {
            RetrovaSetAnalog(0, 0, Float(stickVector.width), Float(stickVector.height))
            sentStick = stickTouch != nil
        }

        let range = descs.first(where: { $0.analog }).map { min(metrics.half($0).width, metrics.half($0).height) * 0.45 } ?? 0
        let offset = CGSize(width: stickVector.width * range, height: stickVector.height * range)
        onChange?(active, offset)
    }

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
        case "select": RetrovaSetButton(0, .select, down)
        case "up": RetrovaSetButton(0, .up, down)
        case "down": RetrovaSetButton(0, .down, down)
        case "left": RetrovaSetButton(0, .left, down)
        case "right": RetrovaSetButton(0, .right, down)
        default: break
        }
    }
}
