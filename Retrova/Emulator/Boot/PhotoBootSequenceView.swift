import AVFoundation
import SwiftUI
import UIKit

/// Scène de démarrage faite de deux photos de la vraie console, détourées (scripts/make_ps2_scene.py) :
/// la vue de face fermée et la vue de dessus tiroir ouvert. Les positions sont des fractions de chaque image.
struct PhotoBootScene {
    let front: UIImage
    let topOpen: UIImage
    /// Console seule dans la vue de face (zone opaque), en fractions de l'image
    let frontBody: CGRect
    /// Console et tiroir sorti dans la vue de dessus, en fractions de l'image
    let topBody: CGRect
    /// Centre du logement du disque dans la vue de dessus
    let discCenter: CGPoint
    /// Diamètre du disque, en fraction de la largeur de la vue de dessus
    let discDiameter: CGFloat
    /// Aplatissement du disque (la vue de dessus est légèrement inclinée)
    let discPerspective: CGFloat
    /// Boutons de la façade (vue de face) : allumage et éjection, et leur taille (fraction de la largeur)
    let powerButton: CGPoint
    let ejectButton: CGPoint
    let buttonSize: CGFloat
    /// Bouton d'allumage photographié allumé (rouge en veille, vert allumé), même cadrage que la vue de face
    var ledRed: UIImage? = nil
    var ledGreen: UIImage? = nil
    /// Place de ces deux vignettes dans la vue de face (fractions de l'image)
    var ledRect: CGRect = .zero
    /// Bouton d'éjection éclairé en bleu (photo) et sa place dans la vue de face
    var ledBlue: UIImage? = nil
    var ejectRect: CGRect = .zero

    static func load(for console: Console, folder: URL?) -> PhotoBootScene? {
        guard console == .ps2,
              let dir = folder?.appendingPathComponent("scene"),
              let front = UIImage(contentsOfFile: dir.appendingPathComponent("front.png").path),
              let top = UIImage(contentsOfFile: dir.appendingPathComponent("top_open.png").path) else { return nil }
        // Mesures prises sur les images détourées : face 1195 × 896, dessus 1024 × 1024
        return PhotoBootScene(front: front, topOpen: top,
                              frontBody: CGRect(x: 80.0 / 1195, y: 314.0 / 896, width: 1036.0 / 1195, height: 355.0 / 896),
                              topBody: CGRect(x: 108.0 / 1024, y: 204.0 / 1024, width: 802.0 / 1024, height: 692.0 / 1024),
                              discCenter: CGPoint(x: 0.646, y: 0.673),
                              discDiameter: 0.303,
                              discPerspective: 0.78,
                              powerButton: CGPoint(x: 0.887, y: 0.506),
                              ejectButton: CGPoint(x: 0.882, y: 0.592),
                              buttonSize: 0.030,
                              ledRed: UIImage(contentsOfFile: dir.appendingPathComponent("led_red.png").path),
                              ledGreen: UIImage(contentsOfFile: dir.appendingPathComponent("led_green.png").path),
                              ledRect: CGRect(x: 1036.0 / 1195, y: 432.0 / 896, width: 48.0 / 1195, height: 48.0 / 896),
                              ledBlue: UIImage(contentsOfFile: dir.appendingPathComponent("led_blue.png").path),
                              ejectRect: CGRect(x: 1024.0 / 1195, y: 505.0 / 896, width: 58.0 / 1195, height: 47.0 / 896))
    }
}

/// Démarrage PS2 en photos (scénario de Kacem) : la console de face, bouton rouge (veille) qui passe au vert, éjection en bleu,
/// la caméra monte au-dessus de la console tiroir ouvert, le disque du jeu (sa jaquette en étiquette) descend
/// en tournant et se pose dans le logement, la caméra redescend en face, l'allumage s'éclaire en vert.
/// Le moteur ne démarre qu'à ce moment (`onPower`) ; à son signal réel (`engineStarted`) l'écran s'allume
/// comme un téléviseur cathodique. A (ou un toucher) saute à l'allumage, B annule (géré par EmulatorScreen).
struct PhotoBootSequenceView: View {
    let game: Game
    let rig: BootRig
    let scene: PhotoBootScene
    let engineStarted: Bool
    let skipRequest: Int
    let onPower: () -> Void
    let onFinished: () -> Void

    private enum Timing {
        static let appear = 0.6
        static let hold = 0.35
        static let buttonPress = 0.25
        static let rise = 0.85
        static let discAppear = 0.35
        static let discDrop = 0.55
        static let settle = 0.3
        static let lower = 0.75
        static let ledOn = 0.25
        static let crtLine = 0.12
        static let crtOpen = 0.38
        static let dolly = 4.5
    }
    private enum Stage {
        static let widthLandscape: CGFloat = 0.62
        static let widthPortrait: CGFloat = 0.88
        static let dollyStart: CGFloat = 1.05
        static let pushIn: CGFloat = 1.12
        /// Inclinaison des vues pendant le mouvement de caméra (degrés)
        static let tiltFront: Double = -38
        static let tiltTop: Double = 30
        /// Le disque arrive de plus haut, plus près de la caméra (plus grand), et tourne en descendant
        static let discDropHeight: CGFloat = 0.45
        static let discStartScale: CGFloat = 1.35
        static let discSpinTurns: Double = 2.5
    }

    @State private var visible = false
    @State private var camera: CGFloat = Stage.dollyStart
    /// 0 : vue de face … 1 : vue de dessus
    @State private var above: CGFloat = 0
    @State private var discShown = false
    @State private var discDropped: CGFloat = 0
    @State private var discSpin: Double = 0
    @State private var ejectLit = false
    @State private var powerLit = false
    @State private var powered = false
    @State private var crtLine = false
    @State private var crtOpen = false
    @State private var cover: UIImage?
    @State private var script: Task<Void, Never>?
    @State private var players: [AVAudioPlayer] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let maxWidth = geo.size.width * (landscape ? Stage.widthLandscape : Stage.widthPortrait)
            ZStack {
                backdrop(geo.size, width: maxWidth)
                ZStack {
                    frontView(bodyWidth: min(maxWidth, geo.size.height * 0.8 / aspect(of: scene.frontBody, in: scene.front)))
                        .rotation3DEffect(.degrees(Stage.tiltFront * Double(above)), axis: (x: 1, y: 0, z: 0),
                                          anchor: .bottom, perspective: 0.6)
                        .offset(y: geo.size.height * 0.10 * above)
                        .opacity(Double(1 - above))
                    topView(bodyWidth: min(maxWidth, geo.size.height * 0.86 / aspect(of: scene.topBody, in: scene.topOpen)))
                        .rotation3DEffect(.degrees(Stage.tiltTop * Double(1 - above)), axis: (x: 1, y: 0, z: 0),
                                          anchor: .top, perspective: 0.6)
                        .offset(y: -geo.size.height * 0.10 * (1 - above))
                        .opacity(Double(above))
                }
                .scaleEffect(camera)
                .opacity(visible ? 1 : 0)
                Rectangle().fill(.white)
                    .frame(height: 2)
                    .shadow(color: .white, radius: 8)
                    .shadow(color: Color(red: 0.6, green: 0.8, blue: 1), radius: 24)
                    .opacity(crtLine && !crtOpen ? 1 : 0)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .mask(crtMask(geo.size))
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { skipToPower() }
        .task {
            cover = await CoverLoader.shared.cover(for: game, size: .medium)
            if !powered { script = Task { await play() } }
        }
        .onChange(of: skipRequest) { _ in skipToPower() }
        .onChange(of: engineStarted) { started in if started && powered { handOff() } }
        .onDisappear { script?.cancel() }
        .accessibilityElement()
        .accessibilityLabel("Démarrage de \(game.title)")
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// Hauteur / largeur de la console dans l'image
    private func aspect(of body: CGRect, in image: UIImage) -> CGFloat {
        (body.height * image.size.height) / max(body.width * image.size.width, 1)
    }

    // MARK: Décor

    private func backdrop(_ size: CGSize, width: CGFloat) -> some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.04, green: 0.07, blue: 0.22), Color(red: 0.01, green: 0.01, blue: 0.05)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.35, green: 0.45, blue: 0.85).opacity(0.35), .clear],
                           center: UnitPoint(x: 0.5, y: 0.42), startRadius: 0, endRadius: width * 0.8)
            RadialGradient(colors: [.clear, .black.opacity(0.75)], center: .center,
                           startRadius: width * 0.35, endRadius: max(size.width, size.height) * 0.8)
        }
        .opacity(visible ? 1 : 0)
    }

    private func crtMask(_ size: CGSize) -> some View {
        ZStack {
            Rectangle().fill(.black)
            Rectangle().fill(.black)
                .frame(height: crtOpen ? size.height * 1.1 : 0)
                .blendMode(.destinationOut)
        }
        .compositingGroup()
    }

    // MARK: Vues

    /// Taille d'affichage de l'image pour que la console mesure `bodyWidth`, et décalage qui centre la console
    private func placement(_ image: UIImage, body: CGRect, bodyWidth: CGFloat) -> (CGSize, CGSize) {
        let width = bodyWidth / body.width
        let size = CGSize(width: width, height: width * image.size.height / max(image.size.width, 1))
        let offset = CGSize(width: (0.5 - body.midX) * size.width, height: (0.5 - body.midY) * size.height)
        return (size, offset)
    }

    private func frontView(bodyWidth: CGFloat) -> some View {
        let (size, offset) = placement(scene.front, body: scene.frontBody, bodyWidth: bodyWidth)
        return ZStack(alignment: .topLeading) {
            // L'image détourée garde l'ombre de la console au sol
            Image(uiImage: scene.front).resizable().interpolation(.high)
            if let blue = scene.ledBlue {
                ledPatch(blue, in: scene.ejectRect, color: .blue, size: size).opacity(ejectLit ? 1 : 0)
            }
            if let red = scene.ledRed, let green = scene.ledGreen {
                // Vraies photos du bouton : rouge en veille, puis vert à l'allumage
                ledPatch(red, in: scene.ledRect, color: .red, size: size).opacity(powerLit ? 0 : 1)
                ledPatch(green, in: scene.ledRect, color: .green, size: size).opacity(powerLit ? 1 : 0)
            } else {
                buttonGlow(scene.powerButton, color: Color(red: 0.2, green: 1, blue: 0.55), on: powerLit, size: size)
            }
        }
        .frame(width: size.width, height: size.height)
        .offset(offset)
    }

    /// Vignette photo du bouton d'allumage, avec un léger halo de sa couleur
    private func ledPatch(_ image: UIImage, in frac: CGRect, color: Color, size: CGSize) -> some View {
        let rect = CGRect(x: frac.minX * size.width, y: frac.minY * size.height,
                          width: frac.width * size.width, height: frac.height * size.height)
        return ZStack {
            Image(uiImage: image).resizable().interpolation(.high).blur(radius: rect.width * 0.12).opacity(0.7)
                .blendMode(.screen)
            Image(uiImage: image).resizable().interpolation(.high)
        }
        .shadow(color: color.opacity(0.6), radius: rect.width * 0.18)
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
    }

    /// Bouton de façade qui s'éclaire : halo coloré sur le pictogramme
    private func buttonGlow(_ at: CGPoint, color: Color, on: Bool, size: CGSize) -> some View {
        let d = scene.buttonSize * size.width
        return Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0.35), .clear], center: .center, startRadius: 0, endRadius: d))
            .frame(width: d * 2, height: d * 2)
            .blendMode(.screen)
            .shadow(color: color.opacity(0.9), radius: d * 0.6)
            .position(x: at.x * size.width, y: at.y * size.height)
            .opacity(on ? 1 : 0)
    }

    private func topView(bodyWidth: CGFloat) -> some View {
        let (size, offset) = placement(scene.topOpen, body: scene.topBody, bodyWidth: bodyWidth)
        let d = scene.discDiameter * size.width
        let fall = 1 - discDropped
        let center = CGPoint(x: scene.discCenter.x * size.width,
                             y: scene.discCenter.y * size.height - fall * Stage.discDropHeight * size.height)
        return ZStack(alignment: .topLeading) {
            Image(uiImage: scene.topOpen).resizable().interpolation(.high)
            if discShown {
                // Ombre portée dans le logement : nette quand le disque se pose
                Ellipse().fill(.black.opacity(0.55 * Double(discDropped)))
                    .frame(width: d * 0.98, height: d * 0.98 * scene.discPerspective)
                    .blur(radius: d * (0.02 + 0.08 * fall))
                    .position(x: scene.discCenter.x * size.width + d * 0.02, y: scene.discCenter.y * size.height + d * 0.03)
                DiscView(cover: cover, underside: rig.discUnderside, title: game.title, spin: discSpin)
                    .frame(width: d, height: d)
                    .scaleEffect(x: 1, y: scene.discPerspective)
                    .scaleEffect(1 + (Stage.discStartScale - 1) * fall)
                    .shadow(color: .black.opacity(0.45), radius: d * 0.05, y: d * 0.08 * fall)
                    .position(center)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .offset(offset)
    }

    // MARK: Déroulé

    private func animate(_ animation: Animation, for duration: Double, _ change: () -> Void) async {
        withAnimation(reduceMotion ? nil : animation) { change() }
        await pause(duration)
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func sound(_ name: String) {
        guard let url = rig.sounds[name], let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.play()
        players.append(player)
    }

    private var stopped: Bool { Task.isCancelled || powered }

    /// Le scénario de Kacem : allumage (rouge → vert), éjection (bleu), le tiroir sort, le disque se pose,
    /// retour de face console fermée LED verte et bleue, puis le jeu
    private func play() async {
        withAnimation(reduceMotion ? nil : .easeOut(duration: Timing.dolly)) { camera = 1 }
        await animate(.easeOut(duration: Timing.appear), for: Timing.appear + Timing.hold) { visible = true }
        guard !stopped else { return }
        // Allumage : le bouton passe du rouge (veille) au vert
        sound("power")
        Haptics.tap()
        await animate(.easeInOut(duration: Timing.ledOn), for: Timing.ledOn + Timing.hold) { powerLit = true }
        guard !stopped else { return }
        // Éjection : le bouton s'éclaire en bleu
        sound("eject")
        Haptics.tap()
        await animate(.easeOut(duration: 0.15), for: Timing.buttonPress + 0.15) { ejectLit = true }
        guard !stopped else { return }
        // La caméra monte au-dessus de la console : le tiroir est sorti
        sound("tray_open")
        await animate(.easeInOut(duration: Timing.rise), for: Timing.rise) { above = 1 }
        guard !stopped else { return }
        // Le disque du jeu apparaît au-dessus du tiroir en tournant, puis descend et se pose
        withAnimation(.easeOut(duration: Timing.discAppear)) { discShown = true }
        withAnimation(.easeOut(duration: Timing.discAppear + Timing.discDrop + Timing.settle)) { discSpin = 360 * Stage.discSpinTurns }
        await pause(Timing.discAppear)
        guard !stopped else { return }
        await animate(.easeIn(duration: Timing.discDrop), for: Timing.discDrop) { discDropped = 1 }
        sound("disc")
        Haptics.tap()
        await pause(Timing.settle)
        guard !stopped else { return }
        // Retour de face : tiroir rentré, LED verte et bleue
        sound("tray_close")
        await animate(.easeInOut(duration: Timing.lower), for: Timing.lower + Timing.hold) { above = 0 }
        guard !stopped else { return }
        await powerOn()
    }

    /// Le moteur démarre (console allumée, disque dedans)
    private func powerOn() async {
        guard !powered else { return }
        powered = true
        onPower()
        Haptics.tap()
        if !powerLit || !ejectLit {
            await animate(.easeIn(duration: Timing.ledOn), for: Timing.ledOn) { powerLit = true; ejectLit = true }
        }
        if engineStarted { handOff() }
    }

    private func skipToPower() {
        guard !powered else { return }
        script?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            visible = true; camera = 1; above = 0; discShown = true; discDropped = 1; powerLit = true; ejectLit = true
        }
        script = Task { await powerOn() }
    }

    private func handOff() {
        guard !crtLine else { return }
        Task {
            withAnimation(.easeIn(duration: Timing.crtLine + Timing.crtOpen)) { camera = Stage.pushIn }
            withAnimation(.easeOut(duration: Timing.crtLine)) { crtLine = true }
            await pause(Timing.crtLine)
            await animate(.easeIn(duration: Timing.crtOpen), for: Timing.crtOpen) { crtOpen = true }
            onFinished()
        }
    }
}
