import AVFoundation
import SwiftUI

/// Séquence de démarrage de la PS2 (modèle des autres consoles), jouée avec les visuels de la vraie machine
/// (assets/boot/ps2/) : console en veille sous un projecteur, éjection, le tiroir sort, le disque du jeu (sa jaquette
/// en étiquette) descend en tournant et se pose, le tiroir rentre, RESET : LED rouge → verte, puis bleue.
/// Le moteur ne démarre qu'à « Power » (`onPower`). Au signal réel du moteur (`engineStarted`), l'écran s'allume
/// comme un téléviseur cathodique (une ligne lumineuse qui s'ouvre) sur le vrai BIOS émulé.
/// A (ou un toucher) saute à « Power », B annule (géré par EmulatorScreen).
struct BootSequenceView: View {
    let game: Game
    let rig: BootRig
    /// Le moteur tourne (signal réel) : l'écran s'allume sur le jeu
    let engineStarted: Bool
    /// Incrémenté par la manette (A) ou un toucher : aller directement à « Power »
    let skipRequest: Int
    let onPower: () -> Void
    let onFinished: () -> Void

    /// Durées de la séquence (en secondes), celles validées pour la PS2
    private enum Timing {
        static let appear = 0.6
        static let buttonPress = 0.1
        static let mechanicalPause = 0.1
        static let trayOpen = 0.8
        static let discAppear = 0.4
        static let discDrop = 0.5
        static let trayClose = 0.7
        static let ledOff = 0.15
        static let ledOn = 0.2
        static let blueDelay = 0.2
        /// Allumage de l'écran : la ligne lumineuse apparaît, puis s'ouvre sur toute la hauteur
        static let crtLine = 0.12
        static let crtOpen = 0.38
        /// Lent travelling avant de la caméra pendant toute la séquence
        static let dolly = 4.0
    }
    /// Mise en scène
    private enum Stage {
        static let discDropHeight: CGFloat = 0.22      // hauteur d'arrivée du disque, en fraction de la toile
        static let trayRevealFraction: CGFloat = 0.15  // le tiroir sort de la fente sur ce début de course
        static let trayOvershoot: CGFloat = 1.02       // le tiroir dépasse à peine sa butée avant de s'y caler
        static let widthLandscape: CGFloat = 0.70
        static let widthPortrait: CGFloat = 0.92
        static let dollyStart: CGFloat = 1.05
        static let pushIn: CGFloat = 1.12              // la caméra plonge vers la console à l'allumage
        static let reflectionOpacity: Double = 0.16
        static let discSpinTurns: Double = 2.5         // tours du disque pendant sa descente
    }

    @State private var visible = false
    @State private var camera: CGFloat = Stage.dollyStart
    @State private var trayOpen: CGFloat = 0           // 0 fermé … 1 sorti
    @State private var discShown = false
    @State private var discDropped: CGFloat = 0        // 0 au-dessus … 1 posé
    @State private var discTilt: Double = 35           // inclinaison à l'apparition (laisse voir le dessous)
    @State private var discSpin: Double = 0
    @State private var ejectPressed = false
    @State private var resetPressed = false
    @State private var greenLED = false
    @State private var blueLED = false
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
            let width = min(geo.size.width * (landscape ? Stage.widthLandscape : Stage.widthPortrait),
                            geo.size.height * 0.75 * rig.canvasAspect)
            let canvas = CGSize(width: width, height: width / rig.canvasAspect)
            ZStack {
                backdrop(geo.size, canvas: canvas)
                VStack(spacing: 0) {
                    stage(canvas)
                    reflection(canvas)
                }
                .frame(width: canvas.width)
                .offset(y: canvas.height * 0.25)
                .scaleEffect(camera)
                .opacity(visible ? 1 : 0)
                // Ligne lumineuse de l'écran cathodique qui s'allume
                Rectangle().fill(.white)
                    .frame(height: 2)
                    .shadow(color: .white, radius: 8)
                    .shadow(color: Color(red: 0.6, green: 0.8, blue: 1), radius: 24)
                    .opacity(crtLine && !crtOpen ? 1 : 0)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // L'écran du jeu (dessous) apparaît par une fente horizontale qui s'ouvre, comme une télé qui s'allume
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

    // MARK: Décor

    /// Fond bleu nuit, projecteur doux au-dessus de la console, coins assombris
    private func backdrop(_ size: CGSize, canvas: CGSize) -> some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.04, green: 0.07, blue: 0.22), Color(red: 0.01, green: 0.01, blue: 0.05)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.35, green: 0.45, blue: 0.85).opacity(0.35), .clear],
                           center: UnitPoint(x: 0.5, y: 0.38), startRadius: 0, endRadius: canvas.width * 0.75)
            RadialGradient(colors: [.clear, .black.opacity(0.75)], center: .center,
                           startRadius: canvas.width * 0.35, endRadius: max(size.width, size.height) * 0.8)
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

    // MARK: Scène

    private func trayOffset(_ canvas: CGSize) -> CGSize {
        CGSize(width: rig.trayTravel.width * canvas.width * trayOpen,
               height: rig.trayTravel.height * canvas.height * trayOpen)
    }

    private var trayVisibility: CGFloat { min(1, trayOpen / Stage.trayRevealFraction) }

    private func stage(_ canvas: CGSize) -> some View {
        let tray = trayOffset(canvas)
        let disc = rig.discDiameter * canvas.width
        let center = CGPoint(x: rig.discCenter.x * canvas.width + tray.width,
                             y: rig.discCenter.y * canvas.height + tray.height
                                - (1 - discDropped) * Stage.discDropHeight * canvas.height)
        return ZStack(alignment: .topLeading) {
            // Ombre de contact sous la console
            Ellipse().fill(.black.opacity(0.55)).blur(radius: canvas.width * 0.03)
                .frame(width: canvas.width * 0.9, height: canvas.height * 0.10)
                .position(x: canvas.width * 0.5, y: canvas.height * 0.97)
            layer("console")
            // Plateau du tiroir : il sort de la fente avec la façade ; ce qui est encore dans la console est caché
            if let edge = rig.trayEdge {
                trayBed(edge, canvas: canvas, travel: tray)
                    .mask(outside(edge, canvas: canvas))
            }
            if discShown {
                DiscView(cover: cover, underside: rig.discUnderside, title: game.title, spin: discSpin)
                    .frame(width: disc, height: disc)
                    .rotation3DEffect(.degrees(discTilt), axis: (x: 1, y: 0, z: 0))
                    .scaleEffect(x: 1, y: rig.discPerspective)
                    .rotationEffect(.degrees(rig.discRotation))
                    .shadow(color: .black.opacity(0.5), radius: disc * 0.04, y: disc * 0.03 * (1 - discDropped))
                    .position(center)
                    .frame(width: canvas.width, height: canvas.height)
                    // Posé dans le tiroir, le disque rentre avec lui dans la console
                    .mask(discDropped >= 1 && rig.trayEdge != nil ? AnyView(outside(rig.trayEdge!, canvas: canvas)) : AnyView(Color.black))
                    .opacity(discDropped >= 1 && rig.trayEdge == nil ? trayVisibility : 1)
                    .transition(.opacity)
            }
            layer("tray").offset(tray).opacity(rig.trayEdge == nil ? trayVisibility : 1)
            if ejectPressed { layer("eject_pressed") }
            if resetPressed { layer("reset_pressed") }
            glowing("led_red", color: .red, on: !greenLED)
            glowing("led_green", color: .green, on: greenLED)
            glowing("led_blue", color: Color(red: 0.25, green: 0.55, blue: 1), on: blueLED)
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
    }

    /// Plateau gris du tiroir avec le logement du disque, entre la fente et la façade sortie
    private func trayBed(_ edge: (CGPoint, CGPoint), canvas: CGSize, travel: CGSize) -> some View {
        let a = CGPoint(x: edge.0.x * canvas.width, y: edge.0.y * canvas.height)
        let b = CGPoint(x: edge.1.x * canvas.width, y: edge.1.y * canvas.height)
        let a2 = CGPoint(x: a.x + travel.width, y: a.y + travel.height)
        let b2 = CGPoint(x: b.x + travel.width, y: b.y + travel.height)
        let disc = rig.discDiameter * canvas.width
        return ZStack {
            Path { p in p.addLines([a, b, b2, a2]); p.closeSubpath() }
                .fill(LinearGradient(colors: [Color(white: 0.20), Color(white: 0.11)], startPoint: .top, endPoint: .bottom))
            Ellipse().fill(Color(white: 0.06))
                .frame(width: disc * 1.02, height: disc * 1.02 * rig.discPerspective)
                .rotationEffect(.degrees(rig.discRotation))
                .position(x: (a.x + b.x + a2.x + b2.x) / 4, y: (a.y + b.y + a2.y + b2.y) / 4)
        }
        .frame(width: canvas.width, height: canvas.height)
    }

    /// Tout ce qui est devant la façade (sous la ligne de la fente) : ce qui est derrière est dans la console
    private func outside(_ edge: (CGPoint, CGPoint), canvas: CGSize) -> some View {
        let a = CGPoint(x: edge.0.x * canvas.width, y: edge.0.y * canvas.height)
        let b = CGPoint(x: edge.1.x * canvas.width, y: edge.1.y * canvas.height)
        let d = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let far = canvas.width * 4
        let p1 = CGPoint(x: a.x - d.x * 4, y: a.y - d.y * 4), p2 = CGPoint(x: b.x + d.x * 4, y: b.y + d.y * 4)
        return Path { p in
            p.addLines([p1, p2, CGPoint(x: p2.x, y: far), CGPoint(x: p1.x, y: far)])
            p.closeSubpath()
        }
        .fill(Color.black)
        .frame(width: canvas.width, height: canvas.height)
    }

    /// Reflet de la console sur un sol brillant : la console retournée, fondue vers le bas
    private func reflection(_ canvas: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            layer("console")
            layer("tray").offset(trayOffset(canvas)).opacity(trayVisibility)
        }
        .frame(width: canvas.width, height: canvas.height)
        .scaleEffect(x: 1, y: -1)
        .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.45)))
        .opacity(Stage.reflectionOpacity)
        .frame(height: canvas.height * 0.45, alignment: .top)
        .clipped()
        .accessibilityHidden(true)
    }

    /// Calque de la vraie console (assets/boot/ps2/<nom>.png, toute la toile). Tant que les visuels ne sont pas
    /// fournis, une maquette provisoire tient leur place pour que la séquence reste jouée.
    @ViewBuilder
    private func layer(_ name: String) -> some View {
        if let image = rig.layers[name] {
            Image(uiImage: image).resizable().interpolation(.high)
        } else if !rig.hasArtwork {
            GeometryReader { geo in PS2Mockup.layer(name, geo.size) }
        }
    }

    /// LED allumée : son calque plus un halo (le même calque, flouté)
    private func glowing(_ name: String, color: Color, on: Bool) -> some View {
        ZStack {
            layer(name).blur(radius: 6).opacity(0.9)
            layer(name)
        }
        .shadow(color: color.opacity(0.9), radius: 10)
        .opacity(on ? 1 : 0)
    }

    // MARK: Déroulé

    private func animate(_ animation: Animation, for duration: Double, _ change: () -> Void) async {
        withAnimation(reduceMotion ? nil : animation) { change() }
        await pause(duration)
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Son facultatif fourni avec les visuels (assets/boot/<console>/<nom>.wav)
    private func sound(_ name: String) {
        guard let url = rig.sounds[name], let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.play()
        players.append(player)
    }

    private func play() async {
        withAnimation(reduceMotion ? nil : .easeOut(duration: Timing.dolly)) { camera = 1 }
        await animate(.easeOut(duration: Timing.appear), for: Timing.appear) { visible = true }
        guard !Task.isCancelled, !powered else { return }
        // Éjection : bouton enfoncé, pause mécanique, le tiroir sort, dépasse à peine sa butée et s'y cale
        ejectPressed = true
        sound("eject")
        await pause(Timing.buttonPress)
        ejectPressed = false
        await pause(Timing.mechanicalPause)
        guard !Task.isCancelled, !powered else { return }
        Haptics.tap()
        sound("tray_open")
        await animate(.easeOut(duration: Timing.trayOpen * 0.85), for: Timing.trayOpen * 0.85) { trayOpen = Stage.trayOvershoot }
        await animate(.spring(response: 0.25, dampingFraction: 0.9), for: Timing.trayOpen * 0.15) { trayOpen = 1 }
        guard !Task.isCancelled, !powered else { return }
        // Le disque du jeu apparaît au-dessus en tournant, s'incline (dessous visible) puis se pose
        withAnimation(.easeOut(duration: Timing.discAppear)) { discShown = true; discTilt = 0 }
        withAnimation(.easeOut(duration: Timing.discAppear + Timing.discDrop)) { discSpin = 360 * Stage.discSpinTurns }
        await pause(Timing.discAppear)
        guard !Task.isCancelled, !powered else { return }
        await animate(.easeIn(duration: Timing.discDrop), for: Timing.discDrop) { discDropped = 1 }
        sound("disc")
        Haptics.tap()
        guard !Task.isCancelled, !powered else { return }
        sound("tray_close")
        await animate(.spring(response: Timing.trayClose, dampingFraction: 0.86), for: Timing.trayClose) { trayOpen = 0 }
        guard !Task.isCancelled, !powered else { return }
        Haptics.tap()
        await powerOn()
    }

    /// RESET enfoncé : le moteur démarre, LED rouge → verte, puis la bleue du tiroir
    private func powerOn() async {
        guard !powered else { return }
        powered = true
        resetPressed = true
        sound("power")
        onPower()
        Haptics.tap()
        await pause(Timing.buttonPress)
        resetPressed = false
        await animate(.easeInOut(duration: Timing.ledOff + Timing.ledOn), for: Timing.ledOff + Timing.ledOn) { greenLED = true }
        await pause(Timing.blueDelay)
        withAnimation(.easeIn(duration: Timing.ledOn)) { blueLED = true }
        if engineStarted { handOff() }
    }

    /// A ou un toucher : la console se met directement en place, disque dedans, et on allume
    private func skipToPower() {
        guard !powered else { return }
        script?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            visible = true; camera = 1; trayOpen = 0; discShown = true; discDropped = 1; discTilt = 0; ejectPressed = false
        }
        script = Task { await powerOn() }
    }

    /// Le moteur tourne : la caméra plonge vers la console pendant que l'écran s'allume sur le vrai BIOS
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

/// Disque du jeu : la jaquette en étiquette, anneau transparent, trou central, reflet qui balaie la surface
/// quand il tourne ; le dessous coloré apparaît quand le disque est incliné
struct DiscView: View {
    let cover: UIImage?
    let underside: Color
    let title: String
    var spin: Double = 0
    /// Rotation confiée à Core Animation (écran de lancement), à la place de l'angle `spin`
    var coreSpin: DiscSpin? = nil
    var usesCoreSpin = false
    /// Console du jeu : sans jaquette, on montre un disque neutre avec son logo
    var console: Console? = nil
    /// Proportions d'un DVD : trou de 15 mm et anneau central d'environ 46 mm sur 120 mm
    private static let holeRatio: CGFloat = 15.0 / 120
    private static let hubRatio: CGFloat = 46.0 / 120

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().fill(underside).offset(y: d * 0.025)
                Circle().fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                if usesCoreSpin {
                    CoreSpin(spin: coreSpin) { label(d) }.frame(width: d * 0.96, height: d * 0.96)
                } else {
                    label(d).rotationEffect(.degrees(spin))
                }
                // Reflet : la lumière reste fixe pendant que le disque tourne dessous
                Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.28), .clear, .clear, .white.opacity(0.18), .clear],
                                              center: .center))
                    .blendMode(.screen)
                Circle().fill(Color.white.opacity(0.35)).frame(width: d * Self.hubRatio, height: d * Self.hubRatio)
                Circle().fill(Color.black).frame(width: d * Self.holeRatio, height: d * Self.holeRatio)
                Circle().stroke(Color.white.opacity(0.5), lineWidth: max(1, d * 0.006))
            }
            .frame(width: d, height: d)
        }
    }

    /// Étiquette : la jaquette, sinon un disque neutre avec le logo de la console. Le logo tourne avec le disque :
    /// tenu droit, rien ne bougeait et le disque passait pour une image fixe
    private func label(_ d: CGFloat) -> some View {
        Group {
            if let cover {
                Image(uiImage: cover).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color(white: 0.12)
                    if let console {
                        ConsoleEmblem(console: console, height: d * 0.14, alignment: .center).opacity(0.9)
                            .offset(y: -d * 0.32)
                    } else {
                        Text(title).font(.system(size: d * 0.07, weight: .bold)).foregroundStyle(.white)
                            .multilineTextAlignment(.center).padding(d * 0.2)
                    }
                }
            }
        }
        .frame(width: d * 0.96, height: d * 0.96)
        .clipShape(Circle())
    }
}

/// Maquette provisoire de la PS2 (formes simples) tant que les vrais calques ne sont pas dans assets/boot/ps2/ :
/// elle sert à juger le déroulé et le rythme, pas l'apparence
enum PS2Mockup {
    @ViewBuilder
    static func layer(_ name: String, _ c: CGSize) -> some View {
        switch name {
        case "console": body(c)
        case "tray": tray(c)
        case "eject_pressed": ejectPressed(c)
        case "reset_pressed": resetPressed(c)
        case "led_red": led(c, at: resetLED, color: .red)
        case "led_green": led(c, at: resetLED, color: .green)
        case "led_blue": led(c, at: ejectLED, color: Color(red: 0.2, green: 0.5, blue: 1))
        default: EmptyView()
        }
    }

    static let resetLED = CGPoint(x: 0.80, y: 0.36)
    static let ejectLED = CGPoint(x: 0.80, y: 0.42)

    static func body(_ c: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            // Dessus, vu en plongée
            Path { p in
                p.move(to: CGPoint(x: c.width * 0.14, y: c.height * 0.20))
                p.addLine(to: CGPoint(x: c.width * 0.92, y: c.height * 0.20))
                p.addLine(to: CGPoint(x: c.width * 0.88, y: c.height * 0.32))
                p.addLine(to: CGPoint(x: c.width * 0.08, y: c.height * 0.32))
                p.closeSubpath()
            }
            .fill(Color(white: 0.16))
            // Façade
            Rectangle().fill(Color(white: 0.09))
                .frame(width: c.width * 0.80, height: c.height * 0.30)
                .offset(x: c.width * 0.08, y: c.height * 0.32)
            // Fente du tiroir
            Rectangle().fill(Color.black)
                .frame(width: c.width * 0.50, height: c.height * 0.035)
                .offset(x: c.width * 0.16, y: c.height * 0.37)
            // Boutons RESET et éjection
            RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.2))
                .frame(width: c.width * 0.05, height: c.height * 0.035)
                .offset(x: c.width * 0.775, y: c.height * 0.345)
            RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.2))
                .frame(width: c.width * 0.05, height: c.height * 0.035)
                .offset(x: c.width * 0.775, y: c.height * 0.405)
        }
    }

    static func tray(_ c: CGSize) -> some View {
        Path { p in
            p.move(to: CGPoint(x: c.width * 0.17, y: c.height * 0.20))
            p.addLine(to: CGPoint(x: c.width * 0.66, y: c.height * 0.20))
            p.addLine(to: CGPoint(x: c.width * 0.66, y: c.height * 0.405))
            p.addLine(to: CGPoint(x: c.width * 0.17, y: c.height * 0.405))
            p.closeSubpath()
        }
        .fill(Color(white: 0.13))
        .overlay(alignment: .topLeading) {
            Ellipse().fill(Color(white: 0.07))
                .frame(width: c.width * 0.31, height: c.width * 0.31 * 0.42)
                .position(x: c.width * 0.42, y: c.height * 0.37)
        }
    }

    static func ejectPressed(_ c: CGSize) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.32))
            .frame(width: c.width * 0.05, height: c.height * 0.03)
            .offset(x: c.width * 0.775, y: c.height * 0.41)
    }

    static func resetPressed(_ c: CGSize) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.32))
            .frame(width: c.width * 0.05, height: c.height * 0.03)
            .offset(x: c.width * 0.775, y: c.height * 0.35)
    }

    static func led(_ c: CGSize, at point: CGPoint, color: Color) -> some View {
        Circle().fill(color)
            .frame(width: c.width * 0.012, height: c.width * 0.012)
            .position(x: c.width * point.x + c.width * 0.035, y: c.height * point.y + c.height * 0.002)
    }
}
