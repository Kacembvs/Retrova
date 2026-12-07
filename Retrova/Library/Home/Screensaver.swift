import SwiftUI

/// Écran de veille façon ES-DE : après quelques minutes sans toucher l'écran ni la manette (hors jeu),
/// un diaporama des jaquettes de la bibliothèque (ou un écran noir). Le premier toucher ou bouton le ferme
/// sans rien déclencher d'autre. Délai et type : Réglages › Interface.
@MainActor
final class Screensaver: ObservableObject {
    static let shared = Screensaver()

    @Published private(set) var active = false
    private var lastActivity = Date()
    private var timer: Timer?
    /// Le reste de l'app dit si l'écran de veille peut se lancer (pas de jeu, pas de fenêtre ouverte)
    var canStart: () -> Bool = { true }

    static var delayMinutes: Int {
        Int(UserDefaults.standard.string(forKey: InterfacePreference.screensaverDelay) ?? "5") ?? 5
    }

    static var dimOnly: Bool {
        UserDefaults.standard.string(forKey: InterfacePreference.screensaverType) == "dim"
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// Toucher ou bouton : repousse l'écran de veille
    func noteActivity() { lastActivity = Date() }

    /// Bouton de manette : s'il était affiché, l'écran de veille se ferme et le bouton s'arrête là
    func consumeWake() -> Bool {
        lastActivity = Date()
        guard active else { return false }
        withAnimation(.easeOut(duration: 0.3)) { active = false }
        return true
    }

    func wake() {
        lastActivity = Date()
        guard active else { return }
        withAnimation(.easeOut(duration: 0.3)) { active = false }
    }

    private func tick() {
        let minutes = Self.delayMinutes
        guard !active, minutes > 0, canStart() else { return }
        if Date().timeIntervalSince(lastActivity) >= Double(minutes) * 60 {
            withAnimation(.easeIn(duration: 1.0)) { active = true }
        }
    }
}

/// Diaporama : une jaquette à la fois, en grand, qui dérive lentement, avec le titre et le logo de la console ;
/// change toutes les 8 secondes en fondu
struct ScreensaverView: View {
    let games: [Game]
    let onWake: () -> Void
    @State private var current: Game?
    @State private var drift = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let interval: TimeInterval = 8

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !Screensaver.dimOnly, let game = current {
                GeometryReader { geo in
                    let landscape = geo.size.width > geo.size.height
                    let coverHeight = geo.size.height * (landscape ? 0.62 : 0.42)
                    VStack(spacing: DS.Spacing.md) {
                        BareCover(game: game)
                            .frame(width: coverHeight * DS.Size.coverAspect * 1.1, height: coverHeight)
                            .scaleEffect(drift && !reduceMotion ? 1.06 : 1)
                            .offset(x: drift && !reduceMotion ? 12 : -12)
                        Text(game.title)
                            .font(.system(size: 22, weight: .light))
                            .foregroundStyle(.white.opacity(0.9))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        ConsoleEmblem(console: game.console, height: 22, alignment: .center)
                            .opacity(0.8)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(DS.Spacing.lg)
                }
                .id(game.id)
                .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onWake)
        .gesture(DragGesture(minimumDistance: 0).onEnded { _ in onWake() })
        .onAppear { next() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.interval * 1_000_000_000))
                next()
            }
        }
        .accessibilityLabel("Écran de veille, touche pour revenir")
        .accessibilityAddTraits(.isButton)
    }

    private func next() {
        guard !games.isEmpty else { return }
        let choice = games.randomElement()
        withAnimation(.easeInOut(duration: 1.2)) { current = choice }
        drift = false
        withAnimation(reduceMotion ? nil : .linear(duration: Self.interval)) { drift = true }
    }
}
