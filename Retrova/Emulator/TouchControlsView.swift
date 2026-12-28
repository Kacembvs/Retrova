import SwiftUI

/// Choix du joystick tactile, par console (Réglages › console › Contrôles tactiles)
enum TouchLayout {
    /// Consoles dont la manette d'origine a un stick analogique
    static func hasAnalogStick(_ console: Console) -> Bool { [.dreamcast, .ps1, .ps2, .ps3, .gamecube, .wii, .n64, .psp, .psvita, .xbox, .xbox360].contains(console) }

    /// Par défaut : joystick pour les consoles à stick, croix pour les autres
    static func defaultStick(_ console: Console) -> Bool { hasAnalogStick(console.hardware) || ArcadeCabinet.supports(console.hardware) }
}

/// Manette tactile adaptée à chaque console : joystick et/ou croix,
/// boutons de façade, gâchettes ou boutons de tranche, Start / Select.
struct TouchControlsView: View {
    let console: Console
    /// Suit le réglage en direct (sans relancer le jeu)
    @AppStorage private var useStick: Bool

    /// La console telle qu'elle est dans la bibliothèque (le skin suit sa machine)
    private let original: Console
    /// Jeu en cours : la manette d'arcade s'adapte à lui
    private let game: Game?
    /// Commandes annoncées par le moteur (Arcade, CPS)
    @ObservedObject private var coreInputs = CoreInputs.shared

    init(console: Console = .dreamcast, game: Game? = nil) {
        self.game = game
        // Disposition de la machine (une Famicom a les boutons de la NES) ; réglage du joystick propre à la console
        self.original = console
        self.console = console.hardware
        _useStick = AppStorage(wrappedValue: TouchLayout.defaultStick(console), SettingKey.touchStick(console))
    }
    @AppStorage(SettingKey.controlsOpacity) private var opacity = 0.85
    @AppStorage(SettingKey.controlsScale) private var scale = 1.0

    /// Joystick affiché (au choix du joueur) ; la croix reste là pour les consoles à vrai stick
    private var hasStick: Bool { useStick }
    private var showsDPad: Bool { !hasStick || TouchLayout.hasAnalogStick(console) }
    /// Boutons de tranche simples (L/R) plutôt que des gâchettes analogiques
    private var hasShoulders: Bool { [.snes, .gba, .psp, .nds].contains(console) }
    private var hasSelect: Bool { ![.dreamcast, .megadrive, .segacd, .sega32x, .mastersystem, .gamegear, .gamecube, .n64, .ngp, .ngpc].contains(console) }
    private var selectLabel: String { console == .wii ? "−" : (console.usesRomsets ? "COIN" : ([.xbox, .xbox360].contains(console) ? "BACK" : "SELECT")) }
    private var startLabel: String {
        switch console {
        case .wii: return "+"
        case .pcengine, .pcenginecd: return "RUN"
        case .ngp, .ngpc: return "OPTION"
        default: return "START"
        }
    }

    /// Gâchette analogique (L2 / R2 de Rétrova) : nom sur la console d'origine
    private func triggerLabel(right: Bool) -> String {
        switch console {
        case .ps1, .ps2, .ps3, .psvita: return right ? "R2" : "L2"
        case .xbox, .xbox360: return right ? "RT" : "LT"
        case .wii: return right ? "B" : "Z"      // B de la Wiimote, Z du Nunchuk
        case .n64: return "Z"                    // gâchette Z sous la manette (L2 de Rétrova)
        default: return right ? "R" : "L"
        }
    }

    /// Bouton de tranche sous la gâchette (L1 / R1 de Rétrova), s'il existe sur la console
    private func secondaryLabel(right: Bool) -> String? {
        switch console {
        case .ps1, .ps2, .ps3: return right ? "R1" : "L1"
        case .psvita: return right ? "R" : "L"
        case .xbox: return right ? "NOIR" : "BLANC"
        case .xbox360: return right ? "RB" : "LB"
        case .gamecube: return right ? "Z" : nil
        case .wii: return right ? "SECOUER" : "C"  // secousse de la Wiimote, C du Nunchuk
        case .n64: return right ? nil : "L"
        default: return nil
        }
    }

    var body: some View {
        if coreInputs.gun || (ControlSkin.enabled() && ArcadeCabinet.supports(console)) {
            let cabinet = ArcadeCabinet.forGame(game, console: console, inputs: coreInputs.list, gun: coreInputs.gun)
            SkinControlsView(console: original) { cabinet.overlay(size: $0, stick: $1) }
        } else if ControlSkin.enabled(), let skin = ControlSkin.forConsole(original) {
            SkinControlsView(skin: skin, console: original)
        } else {
            classicBody
        }
    }

    private var classicBody: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                // Gâchettes / boutons de tranche
                if TouchLayout.hasAnalogStick(console) || hasShoulders {
                    VStack {
                        HStack(alignment: .top) {
                            VStack(spacing: 8) {
                                if hasShoulders {
                                    PadButton(label: "L", button: .shoulderL, size: CGSize(width: 86, height: 40), shape: .rounded)
                                } else {
                                    TriggerButton(label: triggerLabel(right: false), right: false)
                                }
                                if let label = secondaryLabel(right: false) { PadButton(label: label, button: .shoulderL, size: CGSize(width: 86, height: 34), shape: .rounded) }
                            }
                            .scaleEffect(scale, anchor: .topLeading)
                            Spacer()
                            VStack(spacing: 8) {
                                if hasShoulders || console == .n64 {
                                    PadButton(label: "R", button: .shoulderR, size: CGSize(width: 86, height: 40), shape: .rounded)
                                } else {
                                    TriggerButton(label: triggerLabel(right: true), right: true)
                                }
                                if let label = secondaryLabel(right: true) { PadButton(label: label, button: .shoulderR, size: CGSize(width: 86, height: 34), shape: .rounded) }
                            }
                            .scaleEffect(scale, anchor: .topTrailing)
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, landscape ? 12 : geo.size.height * GameScreenLayout.controlsTopFraction)
                        Spacer()
                    }
                }

                // Bas de l'écran
                VStack {
                    Spacer()
                    HStack(alignment: .bottom) {
                        VStack(spacing: 18) {
                            if hasStick { AnalogStick(drivesDpad: console.stickDrivesDpad) }
                            if showsDPad { DPad(big: !hasStick) }
                        }
                        .scaleEffect(scale, anchor: .bottomLeading)
                        Spacer()
                        VStack(spacing: 22) {
                            FaceButtons(console: console)
                            HStack(spacing: 10) {
                                if hasSelect {
                                    PadButton(label: selectLabel, button: .select, size: CGSize(width: 70, height: 30), shape: .capsule)
                                }
                                PadButton(label: startLabel, button: .start, size: CGSize(width: 70, height: 30), shape: .capsule)
                            }
                        }
                        .scaleEffect(scale, anchor: .bottomTrailing)
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, landscape ? 14 : 34)
                }
            }
        }
        .ignoresSafeArea(.keyboard)
        .opacity(opacity)
    }
}

// MARK: - Boutons

enum PadShape { case circle, capsule, rounded }

struct PadButton: View {
    let label: String
    let button: RetrovaPadButton
    var size = CGSize(width: 58, height: 58)
    var shape: PadShape = .circle
    var color: Color = .white
    @State private var pressed = false

    var body: some View {
        Text(label)
            .font(.system(size: shape == .capsule ? 12 : 20, weight: .bold, design: .rounded))
            .foregroundStyle(color.opacity(0.9))
            .frame(width: size.width, height: size.height)
            .background(background)
            .scaleEffect(pressed ? 0.9 : 1)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !pressed {
                        pressed = true
                        RetrovaSetButton(0, button, true)
                        Haptics.tap()
                    }
                }
                .onEnded { _ in
                    pressed = false
                    RetrovaSetButton(0, button, false)
                })
    }

    @ViewBuilder private var background: some View {
        let fill = Color.white.opacity(pressed ? 0.35 : 0.14)
        switch shape {
        case .circle: Circle().fill(fill).overlay(Circle().stroke(color.opacity(0.35), lineWidth: 1.5))
        case .capsule: Capsule().fill(fill)
        case .rounded: RoundedRectangle(cornerRadius: 10).fill(fill)
        }
    }
}

struct FaceButtons: View {
    var console: Console = .dreamcast

    var body: some View {
        switch console {
        case .megadrive, .segacd, .sega32x:
            // Mega Drive, Mega-CD, 32X : A B C en ligne (Genesis Plus GX et PicoDrive : Y→A, B→B, A→C)
            HStack(alignment: .bottom, spacing: 10) {
                PadButton(label: "A", button: .faceLeft, size: CGSize(width: 62, height: 62))
                PadButton(label: "B", button: .faceBottom, size: CGSize(width: 62, height: 62)).offset(y: -18)
                PadButton(label: "C", button: .faceRight, size: CGSize(width: 62, height: 62)).offset(y: -36)
            }
        case .mastersystem, .gamegear:
            // Master System / Game Gear : boutons 1 et 2
            HStack(alignment: .bottom, spacing: 18) {
                PadButton(label: "1", button: .faceBottom, size: CGSize(width: 66, height: 66))
                PadButton(label: "2", button: .faceRight, size: CGSize(width: 66, height: 66)).offset(y: -30)
            }
        case .cps1, .cps2, .cps3, .arcade:
            // Arcade 6 boutons (Street Fighter…) : poings en haut, pieds en bas (disposition FBNeo)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    PadButton(label: "LP", button: .faceLeft, size: CGSize(width: 52, height: 52), color: .blue)
                    PadButton(label: "MP", button: .faceTop, size: CGSize(width: 52, height: 52), color: .yellow)
                    PadButton(label: "HP", button: .shoulderL, size: CGSize(width: 52, height: 52), color: .red)
                }
                HStack(spacing: 8) {
                    PadButton(label: "LK", button: .faceBottom, size: CGSize(width: 52, height: 52), color: .blue)
                    PadButton(label: "MK", button: .faceRight, size: CGSize(width: 52, height: 52), color: .yellow)
                    PadButton(label: "HK", button: .shoulderR, size: CGSize(width: 52, height: 52), color: .red)
                }
            }
        case .gba, .gbc, .gb, .nes, .ngp, .ngpc:
            HStack(alignment: .bottom, spacing: 18) {
                PadButton(label: "B", button: .faceBottom, size: CGSize(width: 66, height: 66), color: console == .nes ? .red : .white)
                PadButton(label: "A", button: .faceRight, size: CGSize(width: 66, height: 66), color: console == .nes ? .red : .white).offset(y: -30)
            }
        case .pcengine, .pcenginecd:
            // PC Engine : II à gauche, I à droite (Beetle PCE : B→II, A→I)
            HStack(alignment: .bottom, spacing: 18) {
                PadButton(label: "II", button: .faceBottom, size: CGSize(width: 66, height: 66))
                PadButton(label: "I", button: .faceRight, size: CGSize(width: 66, height: 66)).offset(y: -30)
            }
        case .n64:
            // Nintendo 64 : A bleu, B vert, quatre boutons C jaunes (stick droit de Rétrova, comme Mupen64Plus)
            HStack(alignment: .bottom, spacing: 12) {
                VStack(spacing: 10) {
                    PadButton(label: "B", button: .faceLeft, size: CGSize(width: 56, height: 56), color: .green)
                    PadButton(label: "A", button: .faceBottom, size: CGSize(width: 66, height: 66), color: .blue).offset(x: 24)
                }
                CButtons()
            }
        case .gamecube:
            // GameCube : gros A vert, B rouge à gauche, X et Y en haricots à droite et en haut (positions Dolphin)
            VStack(spacing: 4) {
                PadButton(label: "Y", button: .faceTop, size: CGSize(width: 48, height: 48), color: .gray)
                HStack(spacing: 14) {
                    PadButton(label: "B", button: .faceLeft, size: CGSize(width: 48, height: 48), color: .red)
                    PadButton(label: "A", button: .faceBottom, size: CGSize(width: 76, height: 76), color: .green)
                    PadButton(label: "X", button: .faceRight, size: CGSize(width: 48, height: 48), color: .gray)
                }
            }
        case .wii:
            // Wiimote : A en bas, B à droite, 1 à gauche, 2 en haut (mêmes positions que la manette)
            VStack(spacing: 4) {
                PadButton(label: "2", button: .faceTop, color: .gray)
                HStack(spacing: 50) {
                    PadButton(label: "1", button: .faceLeft, color: .gray)
                    PadButton(label: "B", button: .faceRight, color: .blue)
                }
                PadButton(label: "A", button: .faceBottom, color: .blue)
            }
        case .neogeo:
            // Neo Geo : A B C D (FBNeo : B→A, A→B, Y→C, X→D)
            HStack(alignment: .bottom, spacing: 8) {
                PadButton(label: "A", button: .faceBottom, size: CGSize(width: 56, height: 56), color: .red)
                PadButton(label: "B", button: .faceRight, size: CGSize(width: 56, height: 56), color: .yellow).offset(y: -22)
                PadButton(label: "C", button: .faceLeft, size: CGSize(width: 56, height: 56), color: .green).offset(y: -30)
                PadButton(label: "D", button: .faceTop, size: CGSize(width: 56, height: 56), color: .blue).offset(y: -22)
            }
        default:
            // Même position physique partout :
            // Dreamcast Y/X/B/A, PlayStation △/□/○/✕, Super Nintendo X/Y/A/B (haut/gauche/droite/bas)
            let ps = [.ps1, .ps2, .ps3, .psp, .psvita].contains(console)
            // DS : mêmes lettres et positions que la Super Nintendo (melonDS : X haut, Y gauche, A droite, B bas)
            let snes = console == .snes || console == .nds
            VStack(spacing: 4) {
                PadButton(label: ps ? "△" : (snes ? "X" : "Y"), button: .faceTop, color: ps ? .green : (snes ? .blue : .yellow))
                HStack(spacing: 50) {
                    PadButton(label: ps ? "□" : (snes ? "Y" : "X"), button: .faceLeft, color: ps ? .pink : (snes ? .green : .blue))
                    PadButton(label: ps ? "○" : (snes ? "A" : "B"), button: .faceRight, color: .red)
                }
                PadButton(label: ps ? "✕" : (snes ? "B" : "A"), button: .faceBottom, color: ps ? .blue : (snes ? .yellow : .green))
            }
        }
    }
}

/// Boutons C de la Nintendo 64 : chacun pousse le stick droit dans sa direction (plusieurs à la fois s'additionnent)
struct CButtons: View {
    @State private var held: Set<Direction> = []
    enum Direction: CaseIterable { case up, left, right, down }

    private func vector(_ d: Direction) -> (Float, Float) {
        switch d {
        case .up: return (0, -1)
        case .down: return (0, 1)
        case .left: return (-1, 0)
        case .right: return (1, 0)
        }
    }

    private func send() {
        let x = held.map { vector($0).0 }.reduce(0, +), y = held.map { vector($0).1 }.reduce(0, +)
        RetrovaSetAnalog(0, 1, max(-1, min(1, x)), max(-1, min(1, y)))
    }

    private func button(_ d: Direction, _ label: String) -> some View {
        let pressed = held.contains(d)
        return Text(label)
            .font(.system(size: 14, weight: .bold, design: .rounded))
            .foregroundStyle(Color.yellow.opacity(0.9))
            .frame(width: 42, height: 42)
            .background(Circle().fill(Color.white.opacity(pressed ? 0.35 : 0.14))
                .overlay(Circle().stroke(Color.yellow.opacity(0.4), lineWidth: 1.5)))
            .scaleEffect(pressed ? 0.9 : 1)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !held.contains(d) else { return }
                    held.insert(d); send(); Haptics.tap()
                }
                .onEnded { _ in held.remove(d); send() })
    }

    var body: some View {
        VStack(spacing: 2) {
            button(.up, "C▲")
            HStack(spacing: 40) { button(.left, "C◀"); button(.right, "C▶") }
            button(.down, "C▼")
        }
    }
}

struct DPad: View {
    /// Croix plus grande quand il n'y a pas de stick (consoles 2D)
    var big = false

    var body: some View {
        let side: CGFloat = big ? 58 : 46
        VStack(spacing: 0) {
            PadButton(label: "▲", button: .up, size: CGSize(width: side, height: side), shape: .rounded)
            HStack(spacing: side) {
                PadButton(label: "◀", button: .left, size: CGSize(width: side, height: side), shape: .rounded)
                PadButton(label: "▶", button: .right, size: CGSize(width: side, height: side), shape: .rounded)
            }
            PadButton(label: "▼", button: .down, size: CGSize(width: side, height: side), shape: .rounded)
        }
    }
}

struct TriggerButton: View {
    let label: String
    let right: Bool
    @State private var pressed = false

    var body: some View {
        Text(label)
            .font(.system(size: 18, weight: .bold, design: .rounded))
            .frame(width: 86, height: 40)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(pressed ? 0.35 : 0.14)))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !pressed {
                        pressed = true
                        RetrovaSetTrigger(0, right, 1)
                        RetrovaSetButton(0, right ? .triggerR : .triggerL, true)
                        Haptics.tap()
                    }
                }
                .onEnded { _ in
                    pressed = false
                    RetrovaSetTrigger(0, right, 0)
                    RetrovaSetButton(0, right ? .triggerR : .triggerL, false)
                })
    }
}

struct AnalogStick: View {
    /// Le joystick appuie aussi sur la croix (consoles 2D, Naomi…)
    var drivesDpad = false
    private let radius: CGFloat = 52
    /// Inclinaison qui compte comme un appui sur la croix
    private static let dpadThreshold: CGFloat = 0.45
    @State private var offset: CGSize = .zero

    private func pressDpad(x: CGFloat, y: CGFloat) {
        guard drivesDpad else { return }
        let t = Self.dpadThreshold
        RetrovaSetButton(0, .up, y < -t)
        RetrovaSetButton(0, .down, y > t)
        RetrovaSetButton(0, .left, x < -t)
        RetrovaSetButton(0, .right, x > t)
    }

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.10))
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1.5))
                .frame(width: radius * 2, height: radius * 2)
            Circle().fill(Color.white.opacity(0.35))
                .frame(width: 50, height: 50)
                .offset(offset)
        }
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                var dx = value.location.x - radius
                var dy = value.location.y - radius
                let dist = sqrt(dx * dx + dy * dy)
                if dist > radius { dx *= radius / dist; dy *= radius / dist }
                offset = CGSize(width: dx, height: dy)
                RetrovaSetAnalog(0, 0, Float(dx / radius), Float(dy / radius))
                pressDpad(x: dx / radius, y: dy / radius)
            }
            .onEnded { _ in
                withAnimation(.spring(response: 0.2)) { offset = .zero }
                RetrovaSetAnalog(0, 0, 0, 0)
                pressDpad(x: 0, y: 0)
            })
        .frame(width: radius * 2, height: radius * 2)
    }
}

enum Haptics {
    static func tap() {
        let enabled = UserDefaults.standard.object(forKey: SettingKey.haptics) as? Bool ?? true
        if enabled { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }
}
