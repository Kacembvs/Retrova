import SwiftUI

// Réglages pilotables au doigt ET à la manette : chaque écran de réglages est décrit par des données
// (sections, lignes) et affiché par `SettingsPage`, qui gère le focus, les animations et les commandes.
// Haut / bas : ligne · Gauche / droite : changer la valeur · A : valider · B : retour.

// MARK: - Modèle

struct SettingOption: Hashable {
    let value: String
    let label: String
}

enum SettingKind {
    case toggle(Binding<Bool>)
    case choice([SettingOption], Binding<String>)
    case slider(Binding<Double>, range: ClosedRange<Double>, step: Double, format: (Double) -> String)
    case action(destructive: Bool, () -> Void)
    case link(SettingsDestination)
    case info(String)
    /// Champ de saisie (pseudo, mot de passe, clé) : au doigt, le clavier d'iOS s'ouvre
    case text(Binding<String>, placeholder: String, secure: Bool)
}

extension SettingKind {
    /// Action simple
    static func run(_ perform: @escaping () -> Void) -> SettingKind { .action(destructive: false, perform) }
    /// Action destructrice (affichée en rouge)
    static func destructive(_ perform: @escaping () -> Void) -> SettingKind { .action(destructive: true, perform) }
}

struct SettingItem: Identifiable {
    let id: String
    let title: String
    var subtitle: String?
    var icon: String?
    var tint: Color?
    /// Image de la console (illustration ES-DE ou photo) à la place de l'icône, avec le thème Linear
    var art: Console?
    /// Aperçu (capture d'un thème…) à la place de l'icône
    var preview: URL?
    var enabled = true
    /// Barre de progression sous le titre (0…1), pour un travail en cours
    var progress: Double?
    let kind: SettingKind

    /// Une ligne d'information n'est pas ciblable
    var focusable: Bool {
        if case .info = kind { return false }
        return enabled
    }
}

struct SettingSection: Identifiable {
    let id: String
    var title: String?
    var footer: String?
    let items: [SettingItem]
}

/// Écrans de réglages empilables
enum SettingsDestination: Hashable {
    case console(Console)
    case coreOptions(EmulatorCore)
    case engineOptions(Console)
    case sources
    case source(String)
    case addFolderForConsole
    case jit
    case launchScreen
    case scraper
    case identify
    case cleanup
    case misplaced
    case gameMedia
    case esdeThemes
    case esdeTheme(String)
    /// Un thème de la page principale des réglages (identifiant de sa section)
    case group(String)
}

// MARK: - Navigation (pile d'écrans + aiguillage de la manette)

@MainActor
final class SettingsNavigator: ObservableObject {
    @Published var path: [SettingsDestination] = []
    @Published var showBIOSImporter = false
    @Published var folderImport: FolderImport?
    let close: () -> Void

    struct FolderImport: Identifiable {
        let console: Console?
        var id: String { console?.rawValue ?? "collection" }
    }

    /// Réglages ouverts en ce moment (au plus une fenêtre de réglages à la fois)
    static weak var active: SettingsNavigator?

    /// Écran affiché, qui reçoit les commandes de la manette (le dernier apparu)
    private var handlers: [(id: UUID, handle: (NavCommand) -> Bool)] = []

    init(start: SettingsDestination? = nil, close: @escaping () -> Void) {
        self.close = close
        if let start { path = [start] }
        Self.active = self
    }

    func register(_ id: UUID, handler: @escaping (NavCommand) -> Bool) {
        handlers.removeAll { $0.id == id }
        handlers.append((id, handler))
    }

    func unregister(_ id: UUID) { handlers.removeAll { $0.id == id } }

    func handle(_ command: NavCommand) {
        guard folderImport == nil, !showBIOSImporter else { return }
        if handlers.last?.handle(command) == true { return }
        if command == .back { back() }
    }

    func push(_ destination: SettingsDestination) {
        FocusFeedback.shared.confirmed()
        path.append(destination)
    }

    func back() {
        if path.isEmpty { close() } else { path.removeLast() }
    }
}

// MARK: - Écran

/// Un écran de réglages : en-tête, sections, focus manette
struct SettingsPage: View {
    let title: String
    let sections: [SettingSection]
    /// Ligne choisie (manette ou doigt), pour un aperçu à côté de la liste
    var onFocus: ((String?) -> Void)?
    @EnvironmentObject private var navigator: SettingsNavigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focusID: String?
    @State private var pageID = UUID()
    /// Dernières sections affichées : la manette agit toujours sur l'écran tel qu'il est maintenant
    @State private var current = SectionsBox()

    final class SectionsBox { var sections: [SettingSection] = [] }

    private var focusable: [SettingItem] { current.sections.flatMap(\.items).filter(\.focusable) }

    var body: some View {
        let _ = { current.sections = sections; HangDetector.mark("Affichage des réglages : \(title)") }()
        // Largeur imposée par l'écran : une ligne trop longue (texte d'aide, valeur) ne peut plus élargir la
        // page au-delà de l'écran (constaté en paysage : lignes vides, texte d'aide sur une seule ligne).
        return GeometryReader { geometry in
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                    ForEach(sections) { section in
                        sectionView(section)
                    }
                }
                .padding(.horizontal, DS.Spacing.md)
                .padding(.vertical, DS.Spacing.md)
                .frame(width: geometry.size.width, alignment: .leading)
            }
            .onChange(of: focusID) { id in
                onFocus?(id)
                guard let id else { return }
                withAnimation(DS.Motion.resolve(DS.Motion.focus, reduceMotion: reduceMotion)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
        }
        .background(DS.Palette.background.ignoresSafeArea())
        .toolbarBackground(DS.Theme.isLinear ? DS.Palette.background : Color.clear, for: .navigationBar)
        .toolbarBackground(DS.Theme.isLinear ? .visible : .automatic, for: .navigationBar)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("OK") { navigator.close() } }
        }
        .onAppear {
            // Le focus repère les lignes par leur identifiant : deux lignes identiques casseraient la navigation
            let ids = sections.flatMap { $0.items.map(\.id) }
            assert(Set(ids).count == ids.count, "Réglages « \(title) » : identifiants de lignes en double")
            if focusID == nil { focusID = focusable.first?.id }
            onFocus?(focusID)
            navigator.register(pageID) { handle($0) }
        }
        .onDisappear { navigator.unregister(pageID) }
    }

    private func sectionView(_ section: SettingSection) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            if let title = section.title {
                Text(title.uppercased())
                    .font(.caption.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(DS.Palette.textSecondary)
                    .padding(.horizontal, DS.Spacing.sm)
                    .accessibilityAddTraits(.isHeader)
            }
            if !section.items.isEmpty {
            VStack(spacing: 2) {
                ForEach(section.items) { item in
                    SettingRow(item: item, focused: item.id == focusID)
                        .id(item.id)
                        .onTapGesture {
                            guard item.focusable else { return }
                            focusID = item.id
                            // Durées et pourcentages : les boutons − et + changent la valeur, un toucher sur la ligne la choisit
                            if case .slider = item.kind { return }
                            activate(item, step: 1)
                        }
                }
            }
            .padding(DS.Spacing.xxs)
            .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Theme.isLinear ? 4 : DS.Radius.medium + 2))
            }
            if let footer = section.footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DS.Spacing.sm)
            }
        }
    }

    // MARK: Commandes

    /// Renvoie true si la commande a été traitée par l'écran
    private func handle(_ command: NavCommand) -> Bool {
        let items = focusable
        guard !items.isEmpty else { return false }
        let index = items.firstIndex { $0.id == focusID } ?? 0
        let grid = FocusGrid(count: items.count, columns: 1)
        switch command {
        case .up, .down:
            if let target = grid.move(from: index, command), target != index {
                focusID = items[target].id
                FocusFeedback.shared.moved()
            }
            return true
        case .left: activate(items[index], step: -1, fromDirection: true); return true
        case .right: activate(items[index], step: 1, fromDirection: true); return true
        case .confirm: activate(items[index], step: 1); return true
        default: return false
        }
    }

    /// Effet d'une ligne : bascule, valeur suivante / précédente, action, écran suivant
    private func activate(_ item: SettingItem, step: Int, fromDirection: Bool = false) {
        guard item.enabled else { return }
        switch item.kind {
        case .toggle(let binding):
            binding.wrappedValue.toggle()
            FocusFeedback.shared.moved()
        case .choice(let options, let binding):
            guard !options.isEmpty else { return }
            let current = options.firstIndex { $0.value == binding.wrappedValue } ?? 0
            binding.wrappedValue = options[(current + step + options.count) % options.count].value
            FocusFeedback.shared.moved()
        case .slider(let binding, let range, let stepSize, _):
            let value = min(range.upperBound, max(range.lowerBound, binding.wrappedValue + Double(step) * stepSize))
            binding.wrappedValue = (value / stepSize).rounded() * stepSize
            FocusFeedback.shared.moved()
        case .action(_, let perform):
            guard !fromDirection else { return }
            FocusFeedback.shared.confirmed()
            perform()
        case .link(let destination):
            guard !fromDirection || step > 0 else { return }
            navigator.push(destination)
        case .info, .text:
            break
        }
    }
}

// MARK: - Ligne

struct SettingRow: View {
    let item: SettingItem
    let focused: Bool

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            if let preview = item.preview {
                RemoteImage(url: preview, fill: true)
                .frame(width: 96, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            } else if let console = item.art {
                // Illustration d'ES-DE dans tous les thèmes (Linear et classique). Petite vue à part : seule elle se redessine quand l'image arrive, pas toute la ligne
                SettingConsoleArt(console: console, fallbackIcon: item.icon, tint: item.tint)
            } else if let icon = item.icon {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(item.tint ?? (focused ? DS.Palette.accent : DS.Palette.textSecondary))
                    .frame(width: DS.Size.touchTarget - DS.Spacing.md)
            }
            // Le titre prend la place restante et passe à la ligne ; la valeur à droite garde sa taille (raccourcie
            // si trop longue) : une ligne ne peut plus déborder de l'écran ni chevaucher la suivante
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.body.weight(focused ? .semibold : .regular))
                    .foregroundStyle(titleColor)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = item.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(DS.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let progress = item.progress {
                    ProgressView(value: min(1, max(0, progress)))
                        .tint(DS.Palette.accent)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            accessory
                .fixedSize()
        }
        .padding(.horizontal, DS.Spacing.sm)
        .padding(.vertical, DS.Spacing.xs)
        .frame(minHeight: DS.Size.touchTarget + DS.Spacing.xxs)
        .focusHighlight(focused)
        .opacity(item.enabled ? 1 : 0.45)
        .contentShape(Rectangle())

        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(focused ? [.isButton, .isSelected] : .isButton)
    }

    static func clamp(_ value: Double, _ range: ClosedRange<Double>, _ step: Double) -> Double {
        let bounded = min(range.upperBound, max(range.lowerBound, value))
        return (bounded / step).rounded() * step
    }

    /// Bouton rond − ou + des réglages à durée ou pourcentage (cercle fin, façon Linear)
    private func stepButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            FocusFeedback.shared.moved()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Palette.textPrimary)
                .frame(width: 32, height: 32)
                .overlay(Circle().stroke(DS.Palette.textSecondary.opacity(0.6), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled || !item.enabled)
        .opacity(enabled ? 1 : 0.3)
        .accessibilityLabel(label)
    }

    /// Valeur affichée à droite, raccourcie pour laisser la place au titre
    static func short(_ text: String, max: Int = 18) -> String {
        text.count > max ? String(text.prefix(max - 1)).trimmingCharacters(in: .whitespaces) + "…" : text
    }

    private var titleColor: Color {
        if case .action(true, _) = item.kind { return DS.Palette.danger }
        return DS.Palette.textPrimary
    }

    @ViewBuilder
    private var accessory: some View {
        switch item.kind {
        case .toggle(let binding):
            Toggle("", isOn: binding).labelsHidden().tint(DS.Palette.toggleOn).allowsHitTesting(false)
        case .choice(let options, let binding):
            Menu {
                ForEach(options, id: \.self) { option in
                    Button(option.label) { binding.wrappedValue = option.value }
                }
            } label: {
                HStack(spacing: DS.Spacing.xxs) {
                    if focused { Image(systemName: "chevron.left").font(.caption2.weight(.bold)) }
                    Text(Self.short(options.first { $0.value == binding.wrappedValue }?.label ?? binding.wrappedValue))
                        .lineLimit(1)
                    Image(systemName: focused ? "chevron.right" : "chevron.up.chevron.down").font(.caption2.weight(.bold))
                }
                .font(.subheadline)
                .foregroundStyle(focused ? DS.Palette.accent : DS.Palette.textSecondary)
            }
        case .slider(let binding, let range, let step, let format):
            // − valeur + : toucher les boutons pour diminuer ou augmenter (à la manette : gauche / droite)
            HStack(spacing: DS.Spacing.xs) {
                stepButton("minus", label: "Diminuer", enabled: binding.wrappedValue > range.lowerBound + step / 2) {
                    binding.wrappedValue = Self.clamp(binding.wrappedValue - step, range, step)
                }
                Text(format(binding.wrappedValue))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(focused ? DS.Palette.accent : DS.Palette.textSecondary)
                    .frame(minWidth: 52)
                stepButton("plus", label: "Augmenter", enabled: binding.wrappedValue < range.upperBound - step / 2) {
                    binding.wrappedValue = Self.clamp(binding.wrappedValue + step, range, step)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityValue(format(binding.wrappedValue))
            .accessibilityAdjustableAction { direction in
                let delta = direction == .increment ? step : -step
                binding.wrappedValue = Self.clamp(binding.wrappedValue + delta, range, step)
            }
        case .link:
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(DS.Palette.textSecondary)
        case .text(let binding, let placeholder, let secure):
            Group {
                if secure {
                    SecureField(placeholder, text: binding)
                } else {
                    TextField(placeholder, text: binding)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .font(.subheadline)
            .multilineTextAlignment(.trailing)
            .foregroundStyle(DS.Palette.textPrimary)
            .frame(width: 170)
        case .info(let value):
            Text(Self.short(value, max: 24)).font(.subheadline).foregroundStyle(DS.Palette.textSecondary).lineLimit(1)
        case .action:
            EmptyView()
        }
    }
}

/// Illustration d'une console dans une ligne de réglages (tous les thèmes), chargée à l'affichage
private struct SettingConsoleArt: View {
    let console: Console
    let fallbackIcon: String?
    let tint: Color?
    @ObservedObject private var art = ConsoleArt.shared

    var body: some View {
        Group {
            if let image = art.systemArt[console] {
                Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
            } else if let icon = fallbackIcon {
                Image(systemName: icon).font(.title3).foregroundStyle(tint ?? DS.Palette.textSecondary)
            }
        }
        .frame(width: 58, height: 42)
        .accessibilityHidden(true)
        .onAppear { art.loadSystemArt(console) }
    }
}
