import SwiftUI

/// Réglages de l'écran de lancement (carte avec la jaquette et le disque ou la cartouche), demande de Kacem du
/// 6 déc. : « réglable plutôt que figé ». Lus par LaunchCard à chaque lancement.
enum LaunchSettings {
    static let enabledKey = "retrova.launch.enabled"
    static let stillKey = "retrova.launch.still"
    static let spinPeriodKey = "retrova.launch.spinPeriod"
    static let minimumSpinKey = "retrova.launch.minimumSpin"
    static let cartridgeKey = "retrova.launch.cartridge"

    static let defaultStill: Double = 1.6
    static let defaultSpinPeriod: Double = 2.2
    static let defaultMinimumSpin: Double = 2.6
    static let defaultCartridge: Double = 2.6

    private static func value(_ key: String, _ fallback: Double) -> Double {
        UserDefaults.standard.object(forKey: key) as? Double ?? fallback
    }

    /// Carte de lancement affichée (sinon le jeu démarre directement)
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    /// Réglage propre à une console : « follow » (réglage général), « on » ou « off »
    static func consoleKey(_ console: Console) -> String { "retrova.launch.console.\(console.rawValue)" }
    /// Carte de lancement affichée pour cette console : son réglage s'il y en a un, sinon le réglage général
    static func enabled(for console: Console) -> Bool {
        switch UserDefaults.standard.string(forKey: consoleKey(console)) {
        case "on": return true
        case "off": return false
        default: return enabled
        }
    }
    /// Disque immobile après son arrivée, avant de tourner
    static var stillDuration: Double { value(stillKey, defaultStill) }
    /// Durée d'un tour de disque (plus court = plus rapide)
    static var spinPeriod: Double { max(0.6, value(spinPeriodKey, defaultSpinPeriod)) }
    /// Rotation minimale, même si le jeu est prêt avant
    static var minimumSpin: Double { value(minimumSpinKey, defaultMinimumSpin) }
    /// Durée minimale de la carte pour une cartouche
    static var cartridgeDuration: Double { value(cartridgeKey, defaultCartridge) }

    static var summary: String {
        guard enabled else { return "Désactivé" }
        return "Disque : \(seconds(stillDuration)) immobile, puis \(seconds(minimumSpin)) de rotation au moins"
    }

    static func seconds(_ value: Double) -> String {
        let text = value.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "fr_FR")))
        return "\(text) s"
    }

    static func resetToDefaults() {
        for key in [enabledKey, stillKey, spinPeriodKey, minimumSpinKey, cartridgeKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

struct LaunchScreenSettingsPage: View {
    @EnvironmentObject private var library: GameLibrary
    @AppStorage(LaunchSettings.enabledKey) private var enabled = true
    @AppStorage(LaunchSettings.stillKey) private var still = LaunchSettings.defaultStill
    @AppStorage(LaunchSettings.spinPeriodKey) private var spinPeriod = LaunchSettings.defaultSpinPeriod
    @AppStorage(LaunchSettings.minimumSpinKey) private var minimumSpin = LaunchSettings.defaultMinimumSpin
    @AppStorage(LaunchSettings.cartridgeKey) private var cartridge = LaunchSettings.defaultCartridge
    @AppStorage private var ps2Sequence: Bool
    @State private var preview: Game?

    init() {
        _ps2Sequence = AppStorage(wrappedValue: true, BootRig.settingKey(.ps2))
    }

    var body: some View {
        SettingsPage(title: "Écran de lancement", sections: sections)
            .fullScreenCover(item: $preview) { game in
                LaunchPreview(game: game) { preview = nil }
            }
    }

    private var discGame: Game? {
        library.games.first { LaunchCard.usesDisc($0.console) && !$0.inCloud } ?? library.games.first
    }

    private var cartridgeGame: Game? {
        library.games.first { !LaunchCard.usesDisc($0.console) && !$0.inCloud }
    }

    private var sections: [SettingSection] {
        var previewItems: [SettingItem] = []
        if let game = discGame {
            previewItems.append(SettingItem(id: "previewDisc", title: "Aperçu avec un disque", subtitle: game.title,
                                            icon: "play.circle", enabled: enabled, kind: .run { preview = game }))
        }
        if let game = cartridgeGame {
            previewItems.append(SettingItem(id: "previewCart", title: "Aperçu avec une cartouche", subtitle: game.title,
                                            icon: "play.rectangle", enabled: enabled, kind: .run { preview = game }))
        }
        return [
            SettingSection(id: "main", footer: "La jaquette et le disque (ou la cartouche) du jeu s'affichent pendant que la console démarre.", items: [
                SettingItem(id: "enabled", title: "Écran de lancement", icon: "rectangle.on.rectangle", kind: .toggle($enabled))
            ]),
            SettingSection(id: "disc", title: "Disque",
                           footer: "Le disque arrive, reste immobile, puis tourne pendant le chargement — au moins la durée choisie, même si le jeu est prêt avant.",
                           items: [
                SettingItem(id: "still", title: "Disque immobile", icon: "opticaldisc", enabled: enabled,
                            kind: .slider($still, range: 0...4, step: 0.2, format: LaunchSettings.seconds)),
                SettingItem(id: "spinPeriod", title: "Un tour de disque en", subtitle: "Plus court = plus rapide", icon: "arrow.clockwise",
                            enabled: enabled, kind: .slider($spinPeriod, range: 0.6...5, step: 0.2, format: LaunchSettings.seconds)),
                SettingItem(id: "minimumSpin", title: "Rotation minimale", icon: "timer", enabled: enabled,
                            kind: .slider($minimumSpin, range: 0...8, step: 0.2, format: LaunchSettings.seconds))
            ]),
            SettingSection(id: "cartridge", title: "Cartouche", items: [
                SettingItem(id: "cartridge", title: "Durée minimale", icon: "memorychip", enabled: enabled,
                            kind: .slider($cartridge, range: 0.6...6, step: 0.2, format: LaunchSettings.seconds))
            ]),
            SettingSection(id: "ps2", title: "PlayStation 2",
                           footer: "La PS2 s'allume en photos après le disque : bouton, tiroir, disque posé, puis le jeu.", items: [
                SettingItem(id: "ps2Sequence", title: "Séquence de démarrage PS2", icon: "play.tv", kind: .toggle($ps2Sequence))
            ]),
            SettingSection(id: "preview", title: "Essayer", items: previewItems + [
                SettingItem(id: "reset", title: "Rétablir par défaut", icon: "arrow.uturn.backward", kind: .run {
                    LaunchSettings.resetToDefaults()
                    enabled = true
                    still = LaunchSettings.defaultStill
                    spinPeriod = LaunchSettings.defaultSpinPeriod
                    minimumSpin = LaunchSettings.defaultMinimumSpin
                    cartridge = LaunchSettings.defaultCartridge
                    ps2Sequence = true
                })
            ])
        ]
    }
}

/// Aperçu de la carte de lancement avec les réglages du moment : elle se ferme seule après sa durée minimale,
/// ou d'un toucher
private struct LaunchPreview: View {
    let game: Game
    let onClose: () -> Void
    @State private var visible = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if visible {
                LaunchCard(game: game, engineReady: false)
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onClose)
        .onAppear {
            let total = LaunchCard.minimumDuration(for: game.console)
            DispatchQueue.main.asyncAfter(deadline: .now() + total) {
                withAnimation(.easeInOut(duration: LaunchCard.exitDuration)) { visible = false }
                DispatchQueue.main.asyncAfter(deadline: .now() + LaunchCard.exitDuration + 0.1) { onClose() }
            }
        }
        .accessibilityLabel("Aperçu de l'écran de lancement, touche pour fermer")
    }
}
