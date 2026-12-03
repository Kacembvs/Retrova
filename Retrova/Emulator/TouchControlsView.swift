import SwiftUI

/// Manette Dreamcast tactile : stick analogique, croix, A/B/X/Y, gâchettes L/R et Start.
struct TouchControlsView: View {
    var console: Console = .dreamcast
    @AppStorage(SettingKey.controlsOpacity) private var opacity = 0.85
    @AppStorage(SettingKey.controlsScale) private var scale = 1.0

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                // Gâchettes
                VStack {
                    HStack(alignment: .top) {
                        VStack(spacing: 8) {
                            TriggerButton(label: console == .ps1 ? "L2" : "L", right: false)
                            if console == .ps1 { PadButton(label: "L1", button: .shoulderL, size: CGSize(width: 86, height: 34), shape: .rounded) }
                        }
                        .scaleEffect(scale, anchor: .topLeading)
                        Spacer()
                        VStack(spacing: 8) {
                            TriggerButton(label: console == .ps1 ? "R2" : "R", right: true)
                            if console == .ps1 { PadButton(label: "R1", button: .shoulderR, size: CGSize(width: 86, height: 34), shape: .rounded) }
                        }
                        .scaleEffect(scale, anchor: .topTrailing)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, landscape ? 12 : geo.size.height * 0.52)
                    Spacer()
                }

                // Bas de l'écran
                VStack {
                    Spacer()
                    HStack(alignment: .bottom) {
                        VStack(spacing: 18) {
                            AnalogStick()
                            DPad()
                        }
                        .scaleEffect(scale, anchor: .bottomLeading)
                        Spacer()
                        VStack(spacing: 22) {
                            FaceButtons(console: console)
                            HStack(spacing: 10) {
                                if console == .ps1 {
                                    PadButton(label: "SELECT", button: .select, size: CGSize(width: 70, height: 30), shape: .capsule)
                                }
                                PadButton(label: "START", button: .start, size: CGSize(width: 70, height: 30), shape: .capsule)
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
        // Même position physique sur les deux consoles :
        // Dreamcast Y/X/B/A, PlayStation △/□/○/✕ (haut/gauche/droite/bas)
        let ps = console == .ps1
        VStack(spacing: 4) {
            PadButton(label: ps ? "△" : "Y", button: .faceTop, color: ps ? .green : .yellow)
            HStack(spacing: 50) {
                PadButton(label: ps ? "□" : "X", button: .faceLeft, color: ps ? .pink : .blue)
                PadButton(label: ps ? "○" : "B", button: .faceRight, color: .red)
            }
            PadButton(label: ps ? "✕" : "A", button: .faceBottom, color: ps ? .blue : .green)
        }
    }
}

struct DPad: View {
    var body: some View {
        VStack(spacing: 0) {
            PadButton(label: "▲", button: .up, size: CGSize(width: 46, height: 46), shape: .rounded)
            HStack(spacing: 46) {
                PadButton(label: "◀", button: .left, size: CGSize(width: 46, height: 46), shape: .rounded)
                PadButton(label: "▶", button: .right, size: CGSize(width: 46, height: 46), shape: .rounded)
            }
            PadButton(label: "▼", button: .down, size: CGSize(width: 46, height: 46), shape: .rounded)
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
    private let radius: CGFloat = 52
    @State private var offset: CGSize = .zero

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
            }
            .onEnded { _ in
                withAnimation(.spring(response: 0.2)) { offset = .zero }
                RetrovaSetAnalog(0, 0, 0, 0)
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
