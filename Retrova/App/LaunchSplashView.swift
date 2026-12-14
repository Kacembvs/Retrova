import SwiftUI

/// Animation d'ouverture de Rétrova : le mot s'écrit lettre après lettre sur une lueur aux couleurs d'accent, un filet
/// s'étire dessous, puis l'écran se fond dans l'appli. Jouée une fois par lancement ; un toucher la passe.
/// Réglage : Réglages › Interface › Animation de démarrage.
struct LaunchSplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible: Bool
    @State private var shown = false

    private static var played = false
    private static let word = Array("Rétrova")
    /// Durée totale avant le fondu de sortie, délai entre deux lettres
    private static let hold: Double = 2.0
    private static let letterDelay: Double = 0.07
    private static let wordSize: CGFloat = 56
    private static let glowSize: CGFloat = 320
    private static let lineWidth: CGFloat = 150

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
                    DS.Palette.background.ignoresSafeArea()
                    Circle()
                        .fill(RadialGradient(colors: [DS.Palette.accent.opacity(0.35), .clear],
                                             center: .center, startRadius: 0, endRadius: Self.glowSize / 2))
                        .frame(width: Self.glowSize, height: Self.glowSize)
                        .scaleEffect(shown ? 1.15 : 0.55)
                        .opacity(shown ? 1 : 0)
                        .animation(.easeOut(duration: 1.2), value: shown)
                    VStack(spacing: DS.Spacing.sm) {
                        wordmark.opacity(0).overlay { DS.Palette.brandGradient.mask(wordmark) }
                        Capsule()
                            .fill(DS.Palette.brandGradient)
                            .frame(width: shown ? Self.lineWidth : 0, height: 3)
                            .opacity(shown ? 1 : 0)
                            .animation(.easeOut(duration: 0.8).delay(0.5), value: shown)
                    }
                }
                .transition(.opacity)
                .contentShape(Rectangle())
                .onTapGesture { finish() }
                .onAppear {
                    shown = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.hold) { finish() }
                }
                .accessibilityHidden(true)
            }
        }
    }

    /// Les lettres arrivent une à une (fondu seul si « Réduire les animations » est activé)
    private var wordmark: some View {
        HStack(spacing: 0) {
            ForEach(Array(Self.word.enumerated()), id: \.offset) { index, letter in
                Text(String(letter))
                    .font(.system(size: Self.wordSize, design: .rounded).weight(.heavy))
                    .opacity(shown ? 1 : 0)
                    .offset(y: shown || reduceMotion ? 0 : 26)
                    .scaleEffect(shown || reduceMotion ? 1 : 0.8)
                    .animation(reduceMotion ? .easeOut(duration: 0.4)
                               : .spring(response: 0.55, dampingFraction: 0.7).delay(Double(index) * Self.letterDelay),
                               value: shown)
            }
        }
    }

    private func finish() {
        guard visible else { return }
        withAnimation(.easeInOut(duration: 0.45)) { visible = false }
    }
}
