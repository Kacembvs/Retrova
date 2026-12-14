import SwiftUI
import AVFoundation
import AudioToolbox

/// Animation d'ouverture de Rétrova : des pixels orange s'allument dans le noir, convergent et forment le « R » de
/// l'icône, le nom apparaît, puis une impulsion de lumière traverse le logo avant le fondu vers l'accueil (≈ 2 s).
/// Jouée une fois par lancement ; un toucher la passe. Réglage : Réglages › Interface › Animation de démarrage.
struct LaunchSplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible: Bool
    @State private var start = Date()

    private static var played = false
    /// Le « R » : une grille de pixels, la même que l'icône de l'appli
    static let glyph = ["#######.", "##....##", "##....##", "##....##", "#######.", "##.###..", "##..###.", "##...###", "##....##"]
    private static let total: Double = 2.3

    init() {
        let enabled = UserDefaults.standard.object(forKey: InterfacePreference.startAnimation) as? Bool ?? true
        let play = enabled && !Self.played
        Self.played = true
        _visible = State(initialValue: play)
    }

    var body: some View {
        Group {
            if visible {
                ZStack {
                    Color(red: 0.04, green: 0.04, blue: 0.05).ignoresSafeArea()
                    TimelineView(.animation) { context in
                        let t = context.date.timeIntervalSince(start)
                        VStack(spacing: DS.Spacing.sm) {
                            PixelLogo(time: t, reduceMotion: reduceMotion)
                                .frame(width: 168, height: 189)
                            GamepadGlyph()
                                .frame(width: 96, height: 60)
                                .opacity(Self.ease((t - 0.9) / 0.4))
                                .offset(y: (1 - Self.ease((t - 0.9) / 0.4)) * 6)
                            Text("RÉTROVA")
                                .font(.system(size: 26, weight: .heavy, design: .rounded))
                                .tracking(7)
                                .foregroundStyle(DS.Palette.brandGradient)
                                .opacity(Self.ease((t - 1.0) / 0.5))
                                .offset(y: (1 - Self.ease((t - 1.0) / 0.5)) * 8)
                        }
                    }
                }
                .transition(.opacity)
                .contentShape(Rectangle())
                .onTapGesture { finish() }
                .onAppear {
                    start = Date()
                    Self.playSound()
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.total) { finish() }
                }
                .accessibilityHidden(true)
            }
        }
    }

    static func playSound() { StartupSound.play() }

    static func ease(_ x: Double) -> Double {
        let v = min(1, max(0, x))
        return v * v * (3 - 2 * v)
    }

    private func finish() {
        guard visible else { return }
        withAnimation(.easeInOut(duration: 0.45)) { visible = false }
    }
}

/// Les pixels du « R » : chacun naît à un endroit pseudo-aléatoire, s'allume, puis glisse à sa place ; une impulsion
/// de lumière balaie ensuite le logo de gauche à droite.
private struct PixelLogo: View {
    let time: Double
    let reduceMotion: Bool

    var body: some View {
        Canvas { ctx, size in
            let rows = LaunchSplashView.glyph
            let cols = rows[0].count
            let cell = min(size.width / CGFloat(cols), size.height / CGFloat(rows.count))
            let gap = cell * 0.14
            let originX = (size.width - cell * CGFloat(cols)) / 2
            let originY = (size.height - cell * CGFloat(rows.count)) / 2
            let sweep = LaunchSplashView.ease((time - 1.35) / 0.55)
            var index = 0
            for (y, row) in rows.enumerated() {
                for (x, ch) in row.enumerated() where ch == "#" {
                    index += 1
                    let seed = Double(index)
                    // départ dispersé (déterministe), arrivée sur la grille
                    let sx = (sin(seed * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1)
                    let sy = (sin(seed * 78.233) * 24634.6345).truncatingRemainder(dividingBy: 1)
                    let delay = 0.05 + 0.4 * abs(sin(seed * 3.7))
                    let appear = LaunchSplashView.ease((time - delay) / 0.3)
                    let travel = reduceMotion ? 1 : LaunchSplashView.ease((time - delay - 0.25) / 0.7)
                    let tx = originX + CGFloat(x) * cell
                    let ty = originY + CGFloat(y) * cell
                    let fromX = tx + CGFloat(sx) * size.width * 1.1
                    let fromY = ty + CGFloat(sy) * size.height * 1.1
                    let px = fromX + (tx - fromX) * travel
                    let py = fromY + (ty - fromY) * travel
                    // impulsion : éclaircit les pixels que la lumière traverse
                    let wave = max(0, 1 - abs(CGFloat(x) / CGFloat(cols - 1) - sweep) * 4) * (sweep > 0 && sweep < 1 ? 1 : 0)
                    let level = CGFloat(y) / CGFloat(rows.count - 1)
                    let base = Color(red: 1.0 - 0.16 * level, green: 0.67 - 0.37 * level, blue: 0.24 - 0.17 * level)
                    let rect = CGRect(x: px + gap / 2, y: py + gap / 2, width: cell - gap, height: cell - gap)
                    let path = Path(roundedRect: rect, cornerRadius: cell * 0.12)
                    ctx.drawLayer { layer in
                        layer.opacity = appear
                        layer.addFilter(.shadow(color: Color.orange.opacity(0.55 * Double(appear)), radius: cell * 0.35))
                        layer.fill(path, with: .color(base))
                        if wave > 0 { layer.fill(path, with: .color(.white.opacity(0.6 * Double(wave)))) }
                    }
                }
            }
        }
    }
}

/// Petite manette au trait orange, sous le « R » : l'appli sert à jouer (même dessin que l'icône)
struct GamepadGlyph: View {
    private static let points: [CGPoint] = [(20, 4), (80, 4), (97, 44), (92, 58), (78, 58), (66, 40), (34, 40), (22, 58), (8, 58), (3, 44)]
        .map { CGPoint(x: $0.0, y: $0.1) }

    var body: some View {
        Canvas { ctx, size in
            let u = min(size.width / 100, size.height / 62)
            let ox = (size.width - 100 * u) / 2
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * u, y: y * u) }
            let line = Color(red: 1.0, green: 0.59, blue: 0.2)
            let light = Color(red: 1.0, green: 0.67, blue: 0.24)
            var body = Path()
            body.move(to: p(Self.points[0].x, Self.points[0].y))
            for pt in Self.points.dropFirst() { body.addLine(to: p(pt.x, pt.y)) }
            body.closeSubpath()
            ctx.drawLayer { layer in
                layer.addFilter(.shadow(color: Color.orange.opacity(0.5), radius: 5))
                layer.stroke(body, with: .color(line), style: StrokeStyle(lineWidth: 3.4 * u, lineJoin: .round))
                var cross = Path()
                cross.addRect(CGRect(x: p(22, 19.7).x, y: p(22, 19.7).y, width: 14 * u, height: 2.6 * u))
                cross.addRect(CGRect(x: p(28.7, 14).x, y: p(28.7, 14).y, width: 2.6 * u, height: 14 * u))
                layer.fill(cross, with: .color(light))
                for (bx, by) in [(72.0, 13.0), (72.0, 27.0), (65.0, 20.0), (79.0, 20.0)] {
                    let c = p(bx, by)
                    layer.stroke(Path(ellipseIn: CGRect(x: c.x - 3.1 * u, y: c.y - 3.1 * u, width: 6.2 * u, height: 6.2 * u)),
                                 with: .color(line), lineWidth: 1.6 * u)
                }
            }
        }
    }
}

/// Sons d'ouverture (assets/sounds/*.wav, synthétisés par scripts/make_startup_sounds.py)
enum StartupSound {
    struct Choice { let value: String, label: String, file: String }
    static let choices = [
        Choice(value: "retrova", label: "Rétrova (montée + impact)", file: "startup"),
        Choice(value: "arcade", label: "Arcade (puces 8 bits)", file: "arcade"),
        Choice(value: "cinema", label: "Cinéma (grave et ample)", file: "cinema"),
        Choice(value: "cristal", label: "Cristal (cloches douces)", file: "cristal")
    ]
    private static var player: AVAudioPlayer?

    /// Joue le son choisi. `force` : aperçu depuis les Réglages (ignore l'interrupteur « son de démarrage »).
    /// Le journal Fichiers › Rétrova › Journaux › son.log dit ce qui s'est passé (utile sous LiveContainer).
    static func play(force: Bool = false) {
        let d = UserDefaults.standard
        guard force || (d.object(forKey: InterfacePreference.startSound) as? Bool ?? true) else { return }
        let name = d.string(forKey: InterfacePreference.startSoundName) ?? "retrova"
        let file = (choices.first { $0.value == name } ?? choices[0]).file
        // Chemin direct d'abord (comme pour les autres ressources) : sous LiveContainer, la recherche par nom peut échouer
        let direct = Bundle.main.resourceURL?.appendingPathComponent("assets/sounds/\(file).wav")
        let found = direct.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            ?? Bundle.main.url(forResource: file, withExtension: "wav", subdirectory: "assets/sounds")
        guard let url = found else {
            note("fichier \(file).wav introuvable dans \(Bundle.main.bundlePath)"); return
        }
        // Mode silencieux ignoré si demandé, ou si la catégorie « ambiante » est refusée (cas de LiveContainer)
        let ignoreSilent = d.bool(forKey: InterfacePreference.startSoundLoud)
        let session = AVAudioSession.sharedInstance()
        var started = false
        for category in ignoreSilent ? [AVAudioSession.Category.playback] : [.ambient, .playback] {
            do {
                try session.setCategory(category, options: [.mixWithOthers])
                try session.setActive(true)
                player = try AVAudioPlayer(contentsOf: url)
                player?.volume = 1.0
                started = player?.play() ?? false
                note("\(file) catégorie \(category.rawValue) lecture \(started) volume système \(session.outputVolume) sortie \(session.currentRoute.outputs.map(\.portType.rawValue))")
                if started { break }
            } catch {
                note("\(file) catégorie \(category.rawValue) erreur \(error.localizedDescription)")
            }
        }
        if !started {
            var id: SystemSoundID = 0
            if AudioServicesCreateSystemSoundID(url as CFURL, &id) == noErr { AudioServicesPlaySystemSound(id); note("repli : son système") }
        }
    }

    private static func note(_ line: String) {
        let url = Storage.logs.appendingPathComponent("son.log")
        try? FileManager.default.createDirectory(at: Storage.logs, withIntermediateDirectories: true)
        let text = "\(Date()) \(line)\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close() }
        else { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }
}
