import SwiftUI
import UniformTypeIdentifiers

/// Réglages › JIT : méthode d'activation, fichier d'appairage, vérification, dépannage.
struct JITSettingsPage: View {
    @ObservedObject private var jit = BuiltInJIT.shared
    @State private var importing = false
    @State private var importError: String?

    /// Résumé affiché sur la page d'accueil des réglages
    @MainActor static var summary: String {
        if RetrovaIsJITEnabled() { return "Actif" }
        let jit = BuiltInJIT.shared
        if jit.method == .stikDebug { return "Avec StikDebug" }
        return jit.hasPairingFile ? "Intégré, prêt à l'emploi" : "Intégré : fichier d'appairage à importer"
    }

    var body: some View {
        SettingsPage(title: "JIT", sections: sections)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .item], allowsMultipleSelection: false) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                do { try jit.importPairingFile(from: url) } catch { importError = error.localizedDescription }
            }
            .alert(importError ?? "", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("OK", role: .cancel) {}
            }
    }

    private var methodBinding: Binding<String> {
        Binding(get: { jit.method.rawValue },
                set: { jit.method = BuiltInJIT.Method(rawValue: $0) ?? .builtIn })
    }

    private var sections: [SettingSection] {
        let active = RetrovaIsJITEnabled()
        var result = [
            SettingSection(id: "state", title: "État", items: [
                SettingItem(id: "active", title: active ? "Le JIT est actif" : "Le JIT n'est pas actif",
                            subtitle: active ? "Les consoles lourdes tournent à pleine vitesse" : "Il s'active au lancement d'un jeu qui en a besoin",
                            icon: active ? "bolt.fill" : "bolt.slash.fill", tint: active ? DS.Palette.success : DS.Palette.warning,
                            kind: .info("")),
                SettingItem(id: "method", title: "Méthode", icon: "switch.2",
                            kind: .choice(BuiltInJIT.Method.allCases.map { SettingOption(value: $0.rawValue, label: $0.label) }, methodBinding))
            ])
        ]
        if jit.method == .builtIn {
            result += builtInSections
        } else {
            result.append(SettingSection(id: "stik", title: "StikDebug",
                                         footer: "Au lancement d'un jeu, Rétrova ouvre StikDebug, qui active le JIT (script universal.js) puis te ramène dans Rétrova. StikDebug et LocalDevVPN doivent être installés.",
                                         items: []))
        }
        return result
    }

    private var builtInSections: [SettingSection] {
        if let reason = jit.unavailableReason {
            return [SettingSection(id: "unavailable", title: "Intégré", items: [
                SettingItem(id: "reason", title: "Indisponible", subtitle: reason, icon: "exclamationmark.triangle.fill",
                            tint: DS.Palette.warning, kind: .info(""))
            ])]
        }
        let date = jit.pairingDate.map { "Importé le " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "Aucun fichier pour l'instant"
        return [
            SettingSection(id: "pairing", title: "Fichier d'appairage",
                           footer: "Une seule fois. C'est le fichier qui prouve à l'iPhone que Rétrova est « de confiance » (le même que celui de StikDebug : Fichiers › Sur mon iPhone › StikDebug › pairingFile.plist). Tu peux aussi le déposer dans Fichiers › Rétrova › StikJIT. À refaire seulement après une mise à jour ou une réinitialisation d'iOS.",
                           items: [
                SettingItem(id: "import", title: jit.hasPairingFile ? "Remplacer le fichier d'appairage" : "Importer le fichier d'appairage",
                            subtitle: date, icon: "doc.badge.plus", tint: jit.hasPairingFile ? DS.Palette.success : DS.Palette.warning,
                            kind: .run { importing = true })
            ]),
            SettingSection(id: "check", title: "Vérification",
                           footer: "À chaque utilisation : LocalDevVPN connecté (App Store, il peut rester allumé) et iPhone en Wi-Fi, ou en mode avion après avoir connecté le VPN. Le mode développeur doit être activé (Réglages › Confidentialité et sécurité). La première fois, Rétrova télécharge l'image développeur d'Apple (quelques minutes).",
                           items: [
                SettingItem(id: "prepare", title: "Vérifier maintenant", subtitle: readinessText, icon: "checkmark.shield",
                            tint: readinessTint, enabled: jit.readiness != .checking, kind: .run { jit.prepare() }),
                SettingItem(id: "txm", title: "Protection TXM", subtitle: txmText, icon: "cpu", kind: .info("")),
                SettingItem(id: "force", title: "Toujours appliquer le script JIT",
                            subtitle: "Seulement si le JIT s'active mais que les jeux plantent", icon: "wrench.adjustable",
                            kind: .toggle($jit.forceScript)),
                SettingItem(id: "reset", title: "Réinitialiser l'image développeur",
                            subtitle: "Si la vérification échoue après une mise à jour d'iOS", icon: "arrow.counterclockwise",
                            enabled: jit.readiness != .checking, kind: .destructive { jit.resetDeveloperDiskImage() })
            ])
        ]
    }

    private var readinessText: String {
        switch jit.readiness {
        case .unknown: return "Pas encore vérifié"
        case .checking: return "Vérification en cours…"
        case .ready: return "Prêt : le JIT s'activera au lancement des jeux"
        case .unreachable(let reason): return "Injoignable : " + reason
        case .failed(let reason): return "Pas prêt : " + reason
        }
    }

    private var readinessTint: Color? {
        switch jit.readiness {
        case .ready: return DS.Palette.success
        case .unreachable, .failed: return DS.Palette.warning
        default: return nil
        }
    }

    private var txmText: String {
        switch jit.txmPresent {
        case .some(true): return "Présente : Rétrova applique le script universal.js"
        case .some(false): return "Absente : le débogueur suffit"
        case .none: return "Inconnue (vérifie pour le savoir)"
        }
    }
}

/// Fenêtre d'attente pendant l'activation du JIT intégré, puis le jeu se lance tout seul
struct JITActivationOverlay: View {
    @ObservedObject private var jit = BuiltInJIT.shared
    let gameTitle: String?
    let onRetry: () -> Void
    let onSettings: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: DS.Spacing.md) {
                Image(systemName: failure == nil ? "bolt.fill" : "bolt.slash.fill")
                    .font(.system(.largeTitle))
                    .foregroundStyle(failure == nil ? DS.Palette.accent : DS.Palette.warning)
                Text(failure == nil ? "Activation du JIT" : "Le JIT ne s'est pas activé")
                    .font(.title3.weight(.bold))
                if let gameTitle { Text(gameTitle).font(.subheadline).foregroundStyle(DS.Palette.textSecondary).lineLimit(1) }
                if let failure {
                    ScrollView {
                        Text(failure).font(.footnote).multilineTextAlignment(.center).foregroundStyle(DS.Palette.textPrimary)
                    }
                    .frame(maxHeight: 160)
                    HStack(spacing: DS.Spacing.sm) {
                        Button("Réglages JIT", action: onSettings).buttonStyle(.bordered)
                        Button("Réessayer", action: onRetry).buttonStyle(.borderedProminent)
                    }
                } else {
                    if let fraction = progress { ProgressView(value: fraction) } else { ProgressView() }
                    Text(stepText).font(.footnote).foregroundStyle(DS.Palette.textSecondary).multilineTextAlignment(.center)
                }
                Button("Annuler", role: .cancel, action: onCancel).font(.subheadline.weight(.semibold))
            }
            .padding(DS.Spacing.lg)
            .frame(maxWidth: DS.Size.messageCardMaxWidth)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.large))
            .padding(DS.Spacing.lg)
        }
        .accessibilityElement(children: .contain)
    }

    private var failure: String? {
        if case .failed(let reason) = jit.phase { return reason }
        return nil
    }

    private var stepText: String {
        if case .working(let text, _) = jit.phase { return text }
        return "Démarrage…"
    }

    private var progress: Double? {
        if case .working(_, let fraction) = jit.phase { return fraction }
        return nil
    }
}

/// Passage d'un moteur lourd à un autre (PS2, GameCube / Wii, Dreamcast) : Rétrova doit redémarrer,
/// puis le jeu choisi se lance tout seul à la réouverture.
struct EngineRestartOverlay: View {
    let game: Game
    let from: Console
    let onRestart: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: DS.Spacing.md) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(.largeTitle)).foregroundStyle(DS.Palette.accent)
                Text("Redémarrage nécessaire").font(.title3.weight(.bold))
                Text("La \(from.name) et la \(game.console.name) ne peuvent pas tourner l'une après l'autre dans la même session : chaque moteur prépare la mémoire et le JIT à sa façon.\n\nRétrova va se fermer. Rouvre-la : « \(game.title) » se lancera tout seul.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(DS.Palette.textPrimary)
                HStack(spacing: DS.Spacing.sm) {
                    Button("Annuler", role: .cancel, action: onCancel).buttonStyle(.bordered)
                    Button("Redémarrer Rétrova", action: onRestart).buttonStyle(.borderedProminent)
                }
                Text("A : redémarrer · B : annuler").font(.caption).foregroundStyle(DS.Palette.textSecondary)
            }
            .padding(DS.Spacing.lg)
            .frame(maxWidth: DS.Size.messageCardMaxWidth)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.large))
            .padding(DS.Spacing.lg)
        }
        .accessibilityElement(children: .contain)
    }
}
