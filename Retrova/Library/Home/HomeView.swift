import SwiftUI

/// Accueil : une grande carte par console (seulement celles qui ont des jeux), façon PS5 / ES-DE
struct HomeView: View {
    @ObservedObject var model: HomeViewModel
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var gamepads: GamepadManager
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var stats = GameStatsStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: CGFloat = 0

    /// Part du glissement suivie par la carte, et distance qui fait changer de console
    private static let dragFollow: CGFloat = 0.6
    private static let swipeThreshold: CGFloat = 60
    /// Part de l'élan du doigt prise en compte pour décider du changement de console
    private static let swipeMomentum: CGFloat = 0.3
    /// Hauteur du carrousel : part de l'écran selon l'orientation, avec un minimum
    private static let carouselRatioPortrait: CGFloat = 0.44
    /// Paysage : tout tient sur un écran, sans défilement. Gauche = carte de la console + rangée de consoles ; droite = « Reprendre »
    private static let landscapeLeftRatio: CGFloat = 0.56
    /// Carte des consoles un peu effacée quand la manette est sur la rangée « Reprendre »
    private static let unfocusedCardOpacity: Double = 0.6
    private static let recentShelfID = "recentShelf"
    private static let carouselID = "carousel"

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                ConsoleBackdrop(console: model.consoles.isEmpty ? nil : model.current)
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    topBar
                    if model.consoles.isEmpty {
                        Spacer()
                        emptyState
                        Spacer()
                    } else if landscape {
                        landscapeContent(size: geo.size)
                    } else {
                        ScrollViewReader { page in
                            ScrollView(showsIndicators: false) {
                                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                                    carousel(height: geo.size.height * Self.carouselRatioPortrait)
                                    .id(Self.carouselID)
                                    consolePills
                                    if let text = library.progressText {
                                        Text(text).font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.accent)
                                            .lineLimit(1).padding(.horizontal, DS.Spacing.lg)
                                    }
                                    recentShelf
                                }
                                .padding(.bottom, DS.Spacing.xxl * 2)
                            }
                            .onChange(of: model.zone) { zone in
                                withAnimation(DS.Motion.resolve(DS.Motion.navigate, reduceMotion: reduceMotion)) {
                                    if zone == .recent { page.scrollTo(Self.recentShelfID, anchor: .bottom) } else { page.scrollTo(Self.carouselID, anchor: .top) }
                                }
                            }
                        }
                    }
                }
                .padding(.top, DS.Spacing.xs)
                if gamepads.connectedName != nil && !model.consoles.isEmpty {
                    ControllerHintBar(hints: homeHints)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, DS.Spacing.xs)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        // Accueil classique : pas de collections sur le carrousel
        .onAppear { model.collectionsEnabled = false }
    }

    /// Aide manette selon la zone ciblée (carrousel ou rangée « Reprendre »)
    private var homeHints: [ControllerHintBar.Hint] {
        if model.zone == .recent {
            return [.init(button: "A", label: "Jouer"), .init(button: "▲", label: "Consoles"),
                    .init(button: "◀ ▶", label: "Jeu")]
        }
        var hints: [ControllerHintBar.Hint] = [.init(button: "A", label: "Ouvrir"), .init(button: "◀ ▶", label: "Console")]
        if !model.recentGames.isEmpty { hints.append(.init(button: "▼", label: "Reprendre")) }
        hints += [.init(button: "⧉", label: "Rechercher"), .init(button: "☰", label: "Réglages")]
        return hints
    }

    // MARK: En-tête

    private var topBar: some View {
        HStack(spacing: DS.Spacing.sm - 2) {
            Text("Rétrova")
                .font(.system(.largeTitle, design: .rounded).weight(.heavy))
                .foregroundStyle(DS.Palette.brandGradient)
                .accessibilityAddTraits(.isHeader)
            if let pad = gamepads.connectedName {
                StatusChip(title: pad, icon: "gamecontroller.fill")
            }
            Spacer()
            AddMenu(console: model.current)
            RoundIconButton(icon: "gearshape.fill", label: "Réglages") { router.openSettings() }
        }
        .padding(.horizontal, DS.Spacing.lg)
    }

    // MARK: Paysage

    /// Paysage : tout est visible d'un coup, sans défilement. À gauche la grande carte de la console (l'illustration remplit
    /// la hauteur) et la rangée de consoles ; à droite « Reprendre » en liste, qui défile seule si elle est longue.
    private func landscapeContent(size: CGSize) -> some View {
        let recent = model.recentGames
        let hintSpace: CGFloat = gamepads.connectedName != nil ? DS.Size.touchTarget + DS.Spacing.sm : DS.Spacing.sm
        return HStack(alignment: .top, spacing: DS.Spacing.md) {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                carousel(height: nil, landscape: true)
                consolePills
                if let text = library.progressText {
                    Text(text).font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.accent)
                        .lineLimit(1).padding(.horizontal, DS.Spacing.lg)
                }
            }
            .frame(width: recent.isEmpty ? nil : size.width * Self.landscapeLeftRatio)
            .frame(maxWidth: recent.isEmpty ? .infinity : nil)
            if !recent.isEmpty { recentColumn(recent) }
        }
        .padding(.bottom, hintSpace)
    }

    /// « Reprendre » en colonne : lignes compactes (jaquette entière, titre, console), la manette garde la même sélection
    private func recentColumn(_ recent: [Game]) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Text("Reprendre")
                .font(.title3.weight(.bold))
                .padding(.top, DS.Spacing.xs)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: DS.Spacing.xs - 2) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { index, game in
                            let focused = model.zone == .recent && index == model.recentFocus
                            Button { router.launch(game) } label: {
                                GameRow(game: game, stat: stats.stat(game), focused: focused)
                            }
                            .buttonStyle(.plain)
                            .id(game.id)
                        }
                    }
                    .padding(.bottom, DS.Spacing.xs)
                }
                .onChange(of: model.recentFocus) { index in
                    guard index < recent.count else { return }
                    withAnimation(DS.Motion.resolve(DS.Motion.focus, reduceMotion: reduceMotion)) {
                        proxy.scrollTo(recent[index].id, anchor: .center)
                    }
                }
            }
        }
        .padding(.trailing, DS.Spacing.lg)
        .frame(maxWidth: .infinity)
    }

    // MARK: Carrousel

    /// Carrousel maison : une carte à l'écran, glissée au doigt, aux pastilles ou à la manette
    private func carousel(height: CGFloat?, landscape: Bool = false) -> some View {
        let forward = model.movingForward
        let transition: AnyTransition = reduceMotion ? .opacity : .asymmetric(
            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity))
        return ZStack {
            SystemCard(console: model.current, count: library.games(for: model.current).count, landscape: landscape)
                .opacity(model.zone == .recent ? Self.unfocusedCardOpacity : 1)
                .id(model.current)
                .transition(transition)
                .offset(x: drag)
        }
        .animation(DS.Motion.resolve(DS.Motion.carousel, reduceMotion: reduceMotion), value: model.currentRaw)
        .padding(.horizontal, DS.Spacing.lg)
        .padding(.vertical, DS.Spacing.sm - 2)
        .frame(height: height)
        .frame(maxHeight: height == nil ? .infinity : nil)
        .contentShape(Rectangle())
        .onTapGesture { model.openCurrent() }
        .simultaneousGesture(
            DragGesture(minimumDistance: DS.Spacing.md)
                .onChanged { value in
                    // Glissement horizontal seulement : le défilement vertical reste à la page
                    if abs(value.translation.width) > abs(value.translation.height) {
                        drag = value.translation.width * Self.dragFollow
                    }
                }
                .onEnded { value in
                    withAnimation(DS.Motion.resolve(DS.Motion.carousel, reduceMotion: reduceMotion)) { drag = 0 }
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    let moved = value.translation.width + value.predictedEndTranslation.width * Self.swipeMomentum
                    if moved < -Self.swipeThreshold { model.step(1) } else if moved > Self.swipeThreshold { model.step(-1) }
                }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(model.current.name), \(library.games(for: model.current).count) jeux")
        .accessibilityHint("Touche deux fois pour ouvrir. Balaye vers le haut ou le bas pour changer de console.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.step(1)
            case .decrement: model.step(-1)
            @unknown default: break
            }
        }
    }

    private var consolePills: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Spacing.xs) {
                    ForEach(model.consoles) { console in
                        let selected = console == model.current
                        Button { model.select(console) } label: {
                            ConsolePillLabel(console: console, selected: selected)
                                .font(.caption.weight(selected ? .bold : .medium))
                                .padding(.horizontal, DS.Spacing.sm)
                                .padding(.vertical, DS.Spacing.xs - 2)
                                .frame(minHeight: DS.Size.touchTarget - DS.Spacing.sm)
                                .background(selected ? DS.Palette.surfaceRaised : DS.Palette.surface, in: Capsule())
                                .foregroundStyle(selected ? DS.Palette.textPrimary : DS.Palette.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(console.name)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .id(console.rawValue)
                    }
                }
                .padding(.horizontal, DS.Spacing.lg)
            }
            .onChange(of: model.currentRaw) { raw in
                withAnimation(DS.Motion.resolve(DS.Motion.navigate, reduceMotion: reduceMotion)) {
                    proxy.scrollTo(raw, anchor: .center)
                }
            }
        }
    }

    // MARK: Reprendre

    @ViewBuilder
    private var recentShelf: some View {
        let recent = model.recentGames
        if !recent.isEmpty {
            Text("Reprendre")
                .font(.title3.weight(.bold))
                .padding(.horizontal, DS.Spacing.lg)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: DS.Spacing.sm) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { index, game in
                            let focused = model.zone == .recent && index == model.recentFocus
                            Button { router.launch(game) } label: {
                                GameTile(game: game, stat: stats.stat(game), showConsole: true)
                                    .frame(width: DS.Size.shelfTileWidth)
                            }
                            .buttonStyle(.plain)
                            .focusHighlight(focused, cornerRadius: DS.Radius.medium + 2)
                            .scaleEffect(focused && !reduceMotion ? DS.Focus.scale : 1)
                            .animation(DS.Motion.resolve(DS.Motion.focus, reduceMotion: reduceMotion), value: focused)
                            .id(game.id)
                        }
                    }
                    .padding(.horizontal, DS.Spacing.lg)
                    .padding(.vertical, DS.Spacing.xs)
                }
                .onChange(of: model.recentFocus) { index in
                    guard index < recent.count else { return }
                    withAnimation(DS.Motion.resolve(DS.Motion.focus, reduceMotion: reduceMotion)) {
                        proxy.scrollTo(recent[index].id, anchor: .center)
                    }
                }
            }
            .id(Self.recentShelfID)
        }
    }

    // MARK: Bibliothèque vide

    @ViewBuilder
    private var emptyState: some View {
        if library.isScanning {
            VStack(spacing: DS.Spacing.sm) {
                ProgressView()
                Text(library.progressText ?? "Analyse de tes dossiers…")
                    .font(.subheadline)
                    .foregroundStyle(DS.Palette.textSecondary)
            }
            .frame(maxWidth: .infinity)
        } else {
            MessageCard(title: "Bienvenue dans Rétrova",
                        message: "Indique où sont tes jeux (iCloud Drive, Sur mon iPhone, clé USB…). Rétrova reconnaît chaque console et lit les jeux là où ils sont, sans rien copier.") {
                Image(systemName: "sparkles.tv").font(.system(.largeTitle)).foregroundStyle(DS.Palette.accent)
            } actions: {
                PrimaryButton(title: "Choisir mon dossier de jeux", icon: "folder.badge.plus") { router.showLinker = true }
                Button { router.showBIOSPicker = true } label: {
                    Label("Ajouter mon dossier BIOS", systemImage: "cpu").font(.subheadline.weight(.semibold))
                }
            }
        }
    }
}

/// Grande carte d'une console dans le carrousel : couleur du constructeur, vrai logo de la console
/// en grand et semi-transparent derrière, et en badge dans le coin inférieur gauche.
struct SystemCard: View {
    let console: Console
    let count: Int
    /// Paysage : carte plus basse, l'illustration prend presque toute la hauteur
    var landscape = false
    @ObservedObject private var art = ConsoleArt.shared
    /// Filigrane : logo agrandi (proportions gardées), ou pictogramme générique s'il n'existe aucun logo
    private static let watermarkSize: CGFloat = 200
    private static let watermarkAngle: Double = -14
    private static let watermarkOpacity: Double = 0.12
    private static let watermarkWidth: CGFloat = 0.80
    private static let watermarkHeight: CGFloat = 0.40
    private static let watermarkCenterY: CGFloat = 0.32

    var body: some View {
        RoundedRectangle(cornerRadius: DS.Radius.hero)
            .fill(LinearGradient(colors: console.cardColors + [Color.black.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                if let image = art.systemArt[console] {
                    // Illustration de la console (ES-DE) en grand, dans la moitié haute de la carte
                    GeometryReader { geo in
                        Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            .frame(width: geo.size.width * (landscape ? 0.9 : 0.78), height: geo.size.height * (landscape ? 0.66 : 0.56))
                            .position(x: geo.size.width / 2, y: geo.size.height * (landscape ? 0.36 : 0.34))
                    }
                    .accessibilityHidden(true)
                } else if let logo = art.logos[console] {
                    // Filigrane entièrement dans la carte : centré dans sa moitié haute, avec une marge tout autour
                    GeometryReader { geo in
                        Image(uiImage: logo).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            .frame(width: geo.size.width * Self.watermarkWidth, height: geo.size.height * Self.watermarkHeight)
                            .opacity(Self.watermarkOpacity)
                            .position(x: geo.size.width / 2, y: geo.size.height * Self.watermarkCenterY)
                    }
                    .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) {
                if art.logos[console] == nil && art.systemArt[console] == nil {
                    ConsoleArtIcon(console: console, size: Self.watermarkSize * 1.6, opacity: 0.18)
                        .rotationEffect(.degrees(Self.watermarkAngle))
                        .offset(x: DS.Spacing.xxl + DS.Spacing.xs, y: -DS.Spacing.sm)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: DS.Spacing.sm - 2) {
                    // L'illustration d'ES-DE porte déjà le logo et l'année : le logo en couleur est sur la rangée de consoles
                    if art.systemArt[console] == nil || !art.systemArtLabeled.contains(console) {
                        ConsoleEmblem(console: console, height: landscape ? DS.Size.emblemMedium : DS.Size.emblemLarge)
                    }
                    Text("\(console.maker) · \(console.year)")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.8))
                    HStack(spacing: DS.Spacing.sm) {
                        Label("\(count) jeu\(count > 1 ? "x" : "")", systemImage: "square.stack.fill")
                        if let core = console.core { Label(core.displayName, systemImage: "cpu") }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                }
                .padding(landscape ? DS.Spacing.md : DS.Spacing.xl + 2)
            }
            .onAppear { art.load(console); art.loadSystemArt(console) }
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.hero))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.hero).stroke(DS.Palette.stroke, lineWidth: 1))
            .shadow(color: console.cardColors[0].opacity(DS.Elevation.glowOpacity), radius: DS.Elevation.glowRadius, y: DS.Elevation.glowOffset)
    }
}


/// Intérieur d'une pastille de la rangée de consoles : le logo de la console (le nom en texte seulement s'il n'y a pas de logo)
struct ConsolePillLabel: View {
    let console: Console
    let selected: Bool
    @ObservedObject private var art = ConsoleArt.shared
    private static let logoHeight: CGFloat = 24

    var body: some View {
        Group {
            if let logo = art.logos[console] {
                Image(uiImage: logo).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(maxWidth: Self.logoHeight * 4, maxHeight: Self.logoHeight)
                    .opacity(selected ? 1 : 0.7)
            } else {
                Text(console.shortName)
            }
        }
        .onAppear { art.load(console) }
    }
}
