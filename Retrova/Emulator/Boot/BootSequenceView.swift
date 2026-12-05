import SwiftUI

/// Séquence de démarrage de la PS2 (modèle des autres consoles) :
/// apparition en veille (LED rouge) → éjection, le tiroir sort → le disque du jeu (sa jaquette en étiquette)
/// se pose → le tiroir rentre → RESET : LED rouge → verte, puis bleue → le vrai BIOS émulé prend la suite.
/// Le moteur ne démarre qu'à « Power » (`onPower`) ; la séquence ne s'efface qu'au signal réel du moteur
/// (`engineStarted`), sans délai deviné. A (ou un toucher) saute à « Power », B annule.
struct BootSequenceView: View {
    let game: Game
    let rig: BootRig
    /// Le moteur tourne (signal réel) : la console s'efface sur l'écran du jeu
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
        static let handOff = 0.4
    }
    /// Hauteur d'arrivée du disque au-dessus du tiroir, en fraction de la toile
    private static let discDropHeight: CGFloat = 0.22
    /// Le tiroir sort de la fente : il devient visible sur ce début de course
    private static let trayRevealFraction: CGFloat = 0.15
    /// Part de la largeur d'écran occupée par la console (paysage / portrait)
    private static let widthFractionLandscape: CGFloat = 0.70
    private static let widthFractionPortrait: CGFloat = 0.92

    @State private var visible = false
    @State private var trayOpen: CGFloat = 0           // 0 fermé … 1 sorti
    @State private var discShown = false
    @State private var discDropped: CGFloat = 0        // 0 au-dessus … 1 posé
    @State private var discTilt: Double = 35           // inclinaison à l'apparition (laisse voir le dessous bleu)
    @State private var ejectPressed = false
    @State private var resetPressed = false
    @State private var greenLED = false
    @State private var blueLED = false
    @State private var powered = false
    @State private var fading = false
    @State private var cover: UIImage?
    @State private var script: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let width = min(geo.size.width * (landscape ? Self.widthFractionLandscape : Self.widthFractionPortrait),
                            geo.size.height * 0.8 * rig.canvasAspect)
            let canvas = CGSize(width: width, height: width / rig.canvasAspect)
            ZStack {
                LinearGradient(colors: [Color(red: 0.05, green: 0.09, blue: 0.28), Color(red: 0.01, green: 0.02, blue: 0.07)],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [.clear, .black.opacity(0.7)], center: .center,
                               startRadius: canvas.width * 0.3, endRadius: max(geo.size.width, geo.size.height) * 0.8)
                stage(canvas)
                    .frame(width: canvas.width, height: canvas.height)
                    .scaleEffect(visible ? 1 : 1.08)
                    .opacity(visible ? 1 : 0)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .opacity(fading ? 0 : 1)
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

    // MARK: Scène

    private func stage(_ canvas: CGSize) -> some View {
        let tray = CGSize(width: rig.trayTravel.width * canvas.width * trayOpen,
                          height: rig.trayTravel.height * canvas.height * trayOpen)
        let trayVisibility = min(1, trayOpen / Self.trayRevealFraction)
        let disc = rig.discDiameter * canvas.width
        let center = CGPoint(x: rig.discCenter.x * canvas.width + tray.width,
                             y: rig.discCenter.y * canvas.height + tray.height
                                - (1 - discDropped) * Self.discDropHeight * canvas.height)
        return ZStack(alignment: .topLeading) {
            reflection(canvas)
            layer("console") { PS2Mockup.body(canvas) }
            layer("tray") { PS2Mockup.tray(canvas) }
                .offset(tray)
                .opacity(trayVisibility)
            if discShown {
                DiscView(cover: cover, underside: rig.discUnderside, title: game.title)
                    .frame(width: disc, height: disc)
                    .rotation3DEffect(.degrees(discTilt), axis: (x: 1, y: 0, z: 0))
                    .scaleEffect(x: 1, y: rig.discPerspective)
                    .position(center)
                    .opacity(discDropped >= 1 ? trayVisibility : 1)
                    .transition(.opacity)
            }
            if ejectPressed { layer("eject_pressed") { PS2Mockup.ejectPressed(canvas) } }
            if resetPressed { layer("reset_pressed") { PS2Mockup.resetPressed(canvas) } }
            layer("led_red") { PS2Mockup.led(canvas, at: PS2Mockup.resetLED, color: .red) }
                .opacity(greenLED ? 0 : 1)
                .shadow(color: .red.opacity(0.8), radius: canvas.width * 0.01)
            layer("led_green") { PS2Mockup.led(canvas, at: PS2Mockup.resetLED, color: .green) }
                .opacity(greenLED ? 1 : 0)
                .shadow(color: .green.opacity(0.9), radius: canvas.width * 0.015)
            layer("led_blue") { PS2Mockup.led(canvas, at: PS2Mockup.ejectLED, color: Color(red: 0.2, green: 0.5, blue: 1)) }
                .opacity(blueLED ? 1 : 0)
                .shadow(color: .blue.opacity(0.8), radius: canvas.width * 0.01)
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
    }

    /// Calque fourni (assets/boot/ps2/<nom>.png, toute la toile), sinon la maquette provisoire
    @ViewBuilder
    private func layer<Placeholder: View>(_ name: String, @ViewBuilder placeholder: () -> Placeholder) -> some View {
        if let image = rig.layers[name] {
            Image(uiImage: image).resizable().interpolation(.high)
        } else if !rig.hasArtwork {
            placeholder()
        }
    }

    /// Léger reflet de la console au sol
    private func reflection(_ canvas: CGSize) -> some View {
        Ellipse()
            .fill(RadialGradient(colors: [.white.opacity(0.10), .clear], center: .center, startRadius: 0, endRadius: canvas.width * 0.45))
            .frame(width: canvas.width * 0.95, height: canvas.height * 0.22)
            .offset(x: canvas.width * 0.025, y: canvas.height * 0.82)
    }

    // MARK: Déroulé

    private func animate(_ duration: Double, _ curve: (Double) -> Animation = Animation.easeInOut(duration:),
                         _ change: () -> Void) async {
        withAnimation(reduceMotion ? nil : curve(duration)) { change() }
        await pause(duration)
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func play() async {
        await animate(Timing.appear, Animation.easeOut(duration:)) { visible = true }
        guard !Task.isCancelled, !powered else { return }
        // Éjection : bouton enfoncé, pause mécanique, le tiroir sort et ralentit en fin de course
        ejectPressed = true
        await pause(Timing.buttonPress)
        ejectPressed = false
        await pause(Timing.mechanicalPause)
        guard !Task.isCancelled, !powered else { return }
        Haptics.tap()
        await animate(Timing.trayOpen, Animation.easeOut(duration:)) { trayOpen = 1 }
        guard !Task.isCancelled, !powered else { return }
        // Le disque du jeu apparaît au-dessus, s'incline (dessous bleu) puis se pose dans le tiroir
        withAnimation(.easeOut(duration: Timing.discAppear)) { discShown = true; discTilt = 0 }
        await pause(Timing.discAppear)
        guard !Task.isCancelled, !powered else { return }
        await animate(Timing.discDrop, Animation.easeIn(duration:)) { discDropped = 1 }
        Haptics.tap()
        guard !Task.isCancelled, !powered else { return }
        await animate(Timing.trayClose, Animation.easeInOut(duration:)) { trayOpen = 0 }
        guard !Task.isCancelled, !powered else { return }
        Haptics.tap()
        await powerOn()
    }

    /// RESET enfoncé : le moteur démarre, LED rouge → verte, puis la bleue du tiroir
    private func powerOn() async {
        guard !powered else { return }
        powered = true
        resetPressed = true
        onPower()
        Haptics.tap()
        await pause(Timing.buttonPress)
        resetPressed = false
        await animate(Timing.ledOff + Timing.ledOn, Animation.easeInOut(duration:)) { greenLED = true }
        await pause(Timing.blueDelay)
        withAnimation(.easeIn(duration: Timing.ledOn)) { blueLED = true }
        if engineStarted { handOff() }
    }

    /// A ou un toucher : la console se met directement en place, disque dedans, et on allume
    private func skipToPower() {
        guard !powered else { return }
        script?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            visible = true; trayOpen = 0; discShown = true; discDropped = 1; discTilt = 0; ejectPressed = false
        }
        script = Task { await powerOn() }
    }

    /// Le moteur affiche sa première image : fondu au noir, l'écran du jeu (et le vrai BIOS) prend la suite
    private func handOff() {
        guard !fading else { return }
        withAnimation(.easeIn(duration: Timing.handOff)) { fading = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + Timing.handOff) { onFinished() }
    }
}

/// Disque du jeu : la jaquette en étiquette, anneau transparent, trou central ; le dessous coloré
/// apparaît quand le disque est incliné
struct DiscView: View {
    let cover: UIImage?
    let underside: Color
    let title: String
    /// Proportions d'un DVD : trou de 15 mm et anneau central d'environ 46 mm sur 120 mm
    private static let holeRatio: CGFloat = 15.0 / 120
    private static let hubRatio: CGFloat = 46.0 / 120

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().fill(underside).offset(y: d * 0.025)
                Circle().fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Group {
                    if let cover {
                        Image(uiImage: cover).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            Color(white: 0.12)
                            Text(title).font(.system(size: d * 0.07, weight: .bold)).foregroundStyle(.white)
                                .multilineTextAlignment(.center).padding(d * 0.2)
                        }
                    }
                }
                .frame(width: d * 0.96, height: d * 0.96)
                .clipShape(Circle())
                Circle().fill(Color.white.opacity(0.35)).frame(width: d * Self.hubRatio, height: d * Self.hubRatio)
                Circle().fill(Color.black).frame(width: d * Self.holeRatio, height: d * Self.holeRatio)
                Circle().stroke(Color.white.opacity(0.5), lineWidth: max(1, d * 0.006))
            }
            .frame(width: d, height: d)
        }
    }
}

/// Maquette provisoire de la PS2 (formes simples) tant que les vrais calques ne sont pas dans assets/boot/ps2/ :
/// elle sert à juger le déroulé et le rythme, pas l'apparence
enum PS2Mockup {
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
