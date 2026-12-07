import SwiftUI

/// Liste d'une collection (Favoris, Derniers joués, Tous les jeux), même mise en page que la liste des jeux
/// Linear : titres à gauche avec la console de chaque jeu, jaquette au centre, informations à droite,
/// bandeau d'aides noir en bas. Debout : jaquette et informations en haut, liste dessous.
struct LinearCollectionView: View {
    @ObservedObject var model: CollectionListModel
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var stats = GameStatsStore.shared
    @AppStorage(InterfacePreference.linearScheme) private var schemeName = "dark"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var palette: LinearPalette { .named(schemeName) }

    private enum ListColor {
        static let unselected = Color(white: 0x77 / 255)
        static let panel = Color(white: 0x30 / 255)
        static let label = Color(white: 0xAB / 255)
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let landscape = size.width > size.height
            ZStack(alignment: .topLeading) {
                palette.background.ignoresSafeArea()
                if landscape { landscapeLayout(size) } else { portraitLayout(size) }
                helpBar(size)
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { model.reload() }
    }

    private var safeBottom: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first?.safeAreaInsets.bottom ?? 0
    }

    private func helpHeight(_ size: CGSize) -> CGFloat { max(40, min(size.width, size.height) * 0.06) }

    // MARK: Mises en page

    private func landscapeLayout(_ size: CGSize) -> some View {
        let w = size.width, h = size.height - helpHeight(size) - safeBottom
        let game = model.focusedGame
        return ZStack(alignment: .topLeading) {
            header(landscape: true, height: h)
                .frame(width: w * 0.6, alignment: .leading)
                .position(x: w * 0.03 + w * 0.3, y: h * 0.075)
            counter(h)
                .frame(width: w * 0.3, alignment: .trailing)
                .position(x: w * 0.96 - w * 0.15, y: h * 0.075)
            fadingLine(width: w * 0.36).position(x: w * 0.03 + w * 0.18, y: h * 0.155)
            gameList(fontSize: max(13, h * 0.035), rowHeight: max(20, h * 0.035 * 1.5))
                .frame(width: w * 0.37, height: h * 0.735)
                .position(x: w * 0.02 + w * 0.185, y: h * 0.174 + h * 0.3675)
            cover(game)
                .frame(maxWidth: w * 0.377, maxHeight: h * 0.485)
                .position(x: w * 0.592, y: h * 0.417)
            details(game, fontSize: max(11, h * 0.032))
                .frame(width: w * 0.374, height: h * 0.268, alignment: .topLeading)
                .position(x: w * 0.405 + w * 0.187, y: h * 0.674 + h * 0.134)
            fadingLine(width: w * 0.17, centered: true).position(x: w * 0.88, y: h * 0.155)
            panels(game, height: h, compact: false)
                .frame(width: w * 0.17)
                .position(x: w * 0.88, y: h * 0.174 + h * (0.08 * 6 + 0.003 * 5) / 2)
        }
        .frame(width: w, height: size.height, alignment: .top)
    }

    private func portraitLayout(_ size: CGSize) -> some View {
        let w = size.width, h = size.height
        let game = model.focusedGame
        return VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack(alignment: .top) {
                header(landscape: false, height: h)
                Spacer(minLength: DS.Spacing.sm)
                counter(h)
            }
            .padding(.horizontal, DS.Spacing.md)
            .padding(.top, DS.Spacing.xs)
            HStack(alignment: .top, spacing: DS.Spacing.md) {
                cover(game).frame(width: w * 0.4, height: h * 0.24)
                panels(game, height: h, compact: true).frame(maxWidth: .infinity)
            }
            .padding(.horizontal, DS.Spacing.md)
            fadingLine(width: w - DS.Spacing.md * 2).padding(.horizontal, DS.Spacing.md)
            gameList(fontSize: 17, rowHeight: 34)
                .padding(.horizontal, DS.Spacing.xs)
                .padding(.bottom, helpHeight(size) + safeBottom)
        }
        .frame(width: w, height: h, alignment: .top)
    }

    // MARK: Éléments

    private func header(landscape: Bool, height: CGFloat) -> some View {
        HStack(spacing: DS.Spacing.sm) {
            Button { router.closeCollection() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: landscape ? max(16, height * 0.04) : 20, weight: .light))
                    .foregroundStyle(palette.primary)
                    .frame(minWidth: 32, minHeight: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Retour")
            VStack(alignment: .leading, spacing: 2) {
                Text(model.kind.title)
                    .font(.system(size: landscape ? max(20, height * 0.05) : 26, weight: .light))
                    .foregroundStyle(palette.primary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text("Collection")
                    .font(.system(size: landscape ? max(12, height * 0.03) : 14, weight: .light))
                    .foregroundStyle(palette.secondary)
            }
        }
    }

    private func counter(_ height: CGFloat) -> some View {
        Text(model.games.isEmpty ? "" : "\(model.focus + 1) / \(model.games.count)")
            .font(.system(size: max(12, height * 0.032), weight: .light))
            .foregroundStyle(palette.primary)
            .monospacedDigit()
    }

    private func fadingLine(width: CGFloat, centered: Bool = false) -> some View {
        Rectangle()
            .fill(palette.primary)
            .frame(width: width, height: 1.5)
            .mask(LinearGradient(stops: centered
                                 ? [.init(color: .clear, location: 0), .init(color: .black, location: 0.25),
                                    .init(color: .black, location: 0.75), .init(color: .clear, location: 1)]
                                 : [.init(color: .black, location: 0), .init(color: .black, location: 0.75),
                                    .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            .accessibilityHidden(true)
    }

    private func gameList(fontSize: CGFloat, rowHeight: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(model.games.enumerated()), id: \.element.id) { index, game in
                        row(game, focused: index == model.focus, fontSize: fontSize)
                            .frame(height: rowHeight)
                            .contentShape(Rectangle())
                            .id(game.id)
                            .onTapGesture { model.tap(index) }
                            .contextMenu {
                                Button { router.launch(game) } label: { Label("Jouer", systemImage: "play.fill") }
                                Button { model.toggleFavorite(game) } label: {
                                    Label(stats.stat(game).favorite ? "Retirer des favoris" : "Ajouter aux favoris",
                                          systemImage: stats.stat(game).favorite ? "star.slash" : "star")
                                }
                            }
                    }
                }
            }
            .onAppear { if let game = model.focusedGame { proxy.scrollTo(game.id, anchor: .center) } }
            .onChange(of: model.focus) { index in
                guard index < model.games.count else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                    proxy.scrollTo(model.games[index].id, anchor: .center)
                }
            }
            .overlay {
                if model.games.isEmpty {
                    Text(model.kind == .favorites ? "Aucun favori : X sur un jeu pour l'ajouter" : "Aucun jeu pour l'instant")
                        .font(.system(size: fontSize, weight: .light))
                        .foregroundStyle(palette.secondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }

    private func row(_ game: Game, focused: Bool, fontSize: CGFloat) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(focused ? palette.primary : .clear).frame(width: 3).padding(.vertical, 4)
            Text(game.title).lineLimit(1)
            Spacer(minLength: 4)
            if stats.stat(game).favorite && model.kind != .favorites {
                Image(systemName: "star.fill").font(.system(size: fontSize * 0.7)).accessibilityLabel("Favori")
            }
            Text(game.console.shortName)
                .font(.system(size: fontSize * 0.72, weight: .light))
                .foregroundStyle(focused ? palette.secondary : ListColor.unselected)
                .lineLimit(1)
        }
        .font(.system(size: fontSize, weight: focused ? .regular : .light))
        .foregroundStyle(focused ? palette.primary : ListColor.unselected)
        .padding(.trailing, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(focused ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private func cover(_ game: Game?) -> some View {
        if let game {
            BareCover(game: game)
                .id(game.id)
                .transition(.opacity)
                .onTapGesture { router.launch(game) }
                .accessibilityLabel("Jouer à \(game.title)")
                .accessibilityAddTraits(.isButton)
        } else if let image = model.kind.image {
            Image(uiImage: image).resizable().scaledToFit().padding(30).opacity(0.8)
        }
    }

    private func details(_ game: Game?, fontSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let game {
                Text(game.title)
                    .font(.system(size: fontSize * 1.1, weight: .regular))
                    .foregroundStyle(palette.primary)
                    .lineLimit(2)
                HStack(spacing: DS.Spacing.sm) {
                    ConsoleEmblem(console: game.console, height: fontSize * 1.3)
                    if let year = SystemInfo.of(game.console)?.year {
                        Text(year).font(.system(size: fontSize, weight: .light)).foregroundStyle(palette.secondary)
                    }
                }
            }
            Text(model.kind.summary)
                .font(.system(size: fontSize, weight: .light))
                .foregroundStyle(palette.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func panels(_ game: Game?, height h: CGFloat, compact: Bool) -> some View {
        let panelHeight = compact ? 40 : h * 0.08
        let labelSize = compact ? 11 : max(10, h * 0.03 * 0.85)
        let valueSize = compact ? 13 : max(11, h * 0.03)
        let stat = game.map { stats.stat($0) }
        let items: [(String, String)] = [
            ("Console", game?.console.name ?? " "),
            ("Format", game?.format ?? " "),
            ("Taille", game.map { $0.size > 0 ? ByteCountFormatter.string(fromByteCount: $0.size, countStyle: .file) : "—" } ?? " "),
            ("Favori", stat.map { $0.favorite ? "Oui" : "Non" } ?? " "),
            ("Dernière partie", stat?.lastPlayed.map { Self.dateFormatter.string(from: $0) } ?? (game == nil ? " " : "Jamais")),
            ("Temps de jeu", stat.map { $0.playSeconds > 0 ? GameStatsStore.format($0.playSeconds) : "—" } ?? " ")
        ]
        return VStack(spacing: compact ? 3 : h * 0.003) {
            ForEach(items, id: \.0) { label, value in
                VStack(spacing: compact ? 1 : h * 0.006) {
                    Text(label).font(.system(size: labelSize, weight: .light)).foregroundStyle(ListColor.label)
                    Text(value).font(.system(size: valueSize, weight: .light)).foregroundStyle(palette.primary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
                .frame(height: panelHeight)
                .background(ListColor.panel)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .short
        f.timeStyle = .none
        return f
    }()

    private func helpBar(_ size: CGSize) -> some View {
        let height = helpHeight(size)
        return VStack(spacing: 0) {
            Spacer()
            HStack(spacing: DS.Spacing.lg) {
                helpEntry("a.circle.fill", "Jouer") { model.activate() }
                helpEntry("b.circle.fill", "Retour") { router.closeCollection() }
                helpEntry("x.circle.fill", "Favori") { if let game = model.focusedGame { model.toggleFavorite(game) } }
                helpEntry("line.3.horizontal.circle.fill", "Menu") { router.openMenu() }
            }
            .font(.system(size: max(13, height * 0.36), weight: .light))
            .foregroundStyle(palette.primary)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .padding(.bottom, safeBottom)
            .background(palette.helpPanel.ignoresSafeArea(edges: .horizontal))
        }
    }

    private func helpEntry(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { HStack(spacing: 6) { Image(systemName: symbol); Text(label) } }
            .buttonStyle(.plain)
    }
}
