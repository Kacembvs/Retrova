import SwiftUI

/// Raison de l'ouverture du menu : pause du joueur, ou réglages modifiés à appliquer
enum PauseMenuMode {
    case pause, applySettings

    var heading: String { self == .pause ? "PAUSE" : "NOUVEAUX RÉGLAGES" }

    func actions(for console: Console) -> [PauseAction] {
        // Xbox 360 : le moteur n'a pas d'états de sauvegarde
        if !console.supportsStates {
            return self == .pause ? PauseAction.allCases.filter { ![.relaunchKeep, .saveState, .loadState].contains($0) } : [.relaunchFresh, .resume]
        }
        // PS3 : états de sauvegarde encore expérimentaux, on ne leur confie pas la partie pour relancer
        if !console.statesAreReliable {
            return self == .pause ? PauseAction.allCases.filter { $0 != .relaunchKeep } : [.relaunchFresh, .resume]
        }
        switch self {
        case .pause: return PauseAction.allCases
        case .applySettings: return [.relaunchKeep, .relaunchFresh, .resume]
        }
    }
}

/// Actions du menu pause, dans l'ordre d'affichage
enum PauseAction: CaseIterable, Identifiable {
    case resume, saveState, loadState, settings, relaunchKeep, relaunchFresh, toggleTouch, quit

    var id: Self { self }

    func title(console: Console, touchVisible: Bool, mode: PauseMenuMode = .pause) -> String {
        switch self {
        case .resume: return mode == .applySettings ? "Plus tard (garder les réglages actuels)" : "Reprendre"
        case .saveState: return "Sauvegarder l'état"
        case .loadState: return "Charger un état"
        case .settings: return "Réglages \(console.shortName)"
        case .relaunchKeep: return "Relancer en gardant ma partie"
        case .relaunchFresh: return !console.statesAreReliable ? "Relancer le jeu (dernière sauvegarde du jeu)" : "Relancer depuis le début"
        case .toggleTouch: return touchVisible ? "Masquer les contrôles tactiles" : "Afficher les contrôles tactiles"
        case .quit: return "Quitter le jeu"
        }
    }

    var icon: String {
        switch self {
        case .resume: return "play.fill"
        case .saveState: return "square.and.arrow.down"
        case .loadState: return "clock.arrow.circlepath"
        case .settings: return "slider.horizontal.3"
        case .relaunchKeep: return "arrow.clockwise.circle"
        case .relaunchFresh: return "arrow.counterclockwise"
        case .toggleTouch: return "hand.tap"
        case .quit: return "xmark.circle"
        }
    }

    var isDestructive: Bool { self == .quit }
}

/// Menu pause plein écran, façon console : jaquette et titre d'un côté, actions de l'autre.
/// Pilotable au doigt et à la manette (haut / bas, A valider, B reprendre).
struct PauseMenuView: View {
    let game: Game
    var mode: PauseMenuMode = .pause
    let touchVisible: Bool
    @Binding var focus: Int
    let onSelect: (PauseAction) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Largeur de la colonne d'actions et de la jaquette en paysage
    private static let actionsWidth: CGFloat = 380
    private static let coverWidthLandscape: CGFloat = 200
    private static let coverWidthPortrait: CGFloat = 120

    private var actions: [PauseAction] { mode.actions(for: game.console) }
    private var linear: Bool { DS.Theme.isLinear }

    /// Bandeau d'aides noir du thème Linear
    private var helpBar: some View {
        VStack(spacing: 0) {
            Spacer()
            HStack(spacing: DS.Spacing.lg) {
                Label("Choisir", systemImage: "a.circle.fill")
                Label(mode == .pause ? "Reprendre" : "Plus tard", systemImage: "b.circle.fill")
            }
            .font(.system(size: 15, weight: .light))
            .foregroundStyle(DS.Palette.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(Color.black.ignoresSafeArea(edges: .bottom))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Fine ligne blanche qui s'efface vers la droite, comme sous les titres de Linear
    private var fadingLine: some View {
        Rectangle().fill(DS.Palette.accent).frame(height: 1.5)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.7),
                                         .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
            .accessibilityHidden(true)
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                if linear {
                    // Linear : fond gris du thème (le jeu se devine à peine derrière), bandeau d'aides noir en bas
                    DS.Palette.background.opacity(0.97).ignoresSafeArea()
                } else {
                    Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
                    DS.Palette.scrim.ignoresSafeArea()
                }
                if landscape {
                    HStack(spacing: DS.Spacing.xxl) {
                        header(coverWidth: Self.coverWidthLandscape, centered: true)
                            .frame(maxWidth: .infinity)
                        actionList.frame(width: Self.actionsWidth)
                    }
                    .padding(.horizontal, DS.Spacing.xxl)
                } else {
                    VStack(spacing: DS.Spacing.xl) {
                        header(coverWidth: Self.coverWidthPortrait, centered: false)
                        actionList
                    }
                    .padding(.horizontal, DS.Spacing.lg)
                }
                if linear { helpBar }
            }
        }
        .transition(.opacity)
        .accessibilityAddTraits(.isModal)
    }

    private func header(coverWidth: CGFloat, centered: Bool) -> some View {
        let content = Group {
            if linear {
                // Jaquette seule, à ses proportions, sans halo coloré
                BareCover(game: game)
                    .frame(width: coverWidth, height: coverWidth / DS.Size.coverAspect * 1.05)
            } else {
                Color.clear
                    .aspectRatio(DS.Size.coverAspect, contentMode: .fit)
                    .overlay { CoverArtwork(game: game, cornerRadius: DS.Radius.medium) }
                    .frame(width: coverWidth)
                    .shadow(color: game.console.primaryColor.opacity(DS.Elevation.glowOpacity),
                            radius: DS.Elevation.glowRadius, y: DS.Elevation.glowOffset)
            }
            VStack(alignment: centered ? .center : .leading, spacing: DS.Spacing.xs) {
                Text(mode.heading)
                    .font(linear ? .system(size: 13, weight: .light) : .caption.weight(.heavy))
                    .tracking(linear ? 3 : 2)
                    .foregroundStyle(linear ? DS.Palette.textSecondary : DS.Palette.accent)
                Text(game.title)
                    .font(linear ? .system(size: 26, weight: .light) : .title2.weight(.bold))
                    .foregroundStyle(DS.Palette.textPrimary)
                    .multilineTextAlignment(centered ? .center : .leading).lineLimit(3)
                ConsoleEmblem(console: game.console, height: DS.Size.emblemSmall, alignment: centered ? .center : .leading)
                if linear { fadingLine.padding(.top, DS.Spacing.xs) }
            }
        }
        return Group {
            if centered {
                VStack(spacing: DS.Spacing.md) { content }
            } else {
                HStack(alignment: .center, spacing: DS.Spacing.md) { content }
            }
        }
    }

    private var actionList: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: DS.Spacing.xxs) {
                    ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                        row(action, focused: index == focus)
                            .id(action)
                            .onTapGesture {
                                focus = index
                                onSelect(action)
                            }
                    }
                }
                .padding(.vertical, DS.Spacing.lg)
                .padding(.bottom, linear ? 44 : 0)
                // Marge intérieure : le contour et l'agrandissement de la ligne ciblée ne sont pas rognés
                .padding(.horizontal, DS.Spacing.sm)
            }
            .onChange(of: focus) { value in
                guard value < actions.count else { return }
                withAnimation(DS.Motion.resolve(DS.Motion.focus, reduceMotion: reduceMotion)) {
                    proxy.scrollTo(actions[value], anchor: .center)
                }
            }
        }
    }

    private func row(_ action: PauseAction, focused: Bool) -> some View {
        let tint = action.isDestructive ? DS.Palette.danger : DS.Palette.textPrimary
        return HStack(spacing: DS.Spacing.md) {
            Image(systemName: action.icon)
                .font(.headline)
                .frame(width: DS.Size.touchTarget - DS.Spacing.sm)
                .foregroundStyle(focused ? DS.Palette.accent : tint)
            Text(action.title(console: game.console, touchVisible: touchVisible, mode: mode))
                .font(linear ? .system(size: 18, weight: focused ? .regular : .light) : .headline.weight(focused ? .bold : .medium))
                .foregroundStyle(linear && !focused && !action.isDestructive ? Color(white: 0xC2 / 255) : tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Spacing.md)
        .frame(minHeight: DS.Size.touchTarget + DS.Spacing.xs)
        .focusHighlight(focused, cornerRadius: DS.Radius.medium)
        .scaleEffect(focused && !reduceMotion && !linear ? DS.Focus.rowScale : 1)
        .animation(DS.Motion.resolve(DS.Motion.focus, reduceMotion: reduceMotion), value: focused)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(focused ? [.isButton, .isSelected] : .isButton)
    }
}
