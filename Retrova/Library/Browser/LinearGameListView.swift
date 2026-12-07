import SwiftUI

/// Fiche d'une console, reprise du thème Linear d'ES-DE (assets/systemart-esde/systems.json, licence MIT)
struct SystemInfo: Decodable {
    let name: String?
    let manufacturer: String?
    let year: String?
    let releaseDate: String?
    let hardware: String?
    let description: String?
    let color: String?

    private static let all: [String: SystemInfo] = {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("assets/systemart-esde/systems.json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: SystemInfo].self, from: data) else { return [:] }
        return decoded
    }()

    static func of(_ console: Console) -> SystemInfo? {
        let names = [console.folderName, console.rawValue] + console.folderAliases.sorted()
        for name in names { if let info = all[name] ?? all[name.lowercased()] { return info } }
        return nil
    }
}

/// Liste des jeux d'une console façon ES-DE, thème Linear (variante Liste). Disposition reprise du thème
/// (gamelist, paysage, fractions de l'écran) : nom de la console en haut à gauche, liste de titres à gauche
/// (x 2 %, y 17,4 %, 37 % × 73,5 %, titre choisi en blanc avec un fin trait), image du jeu au centre (59,2 % ;
/// 41,7 %), texte dessous (40,5 % ; 67,4 %), colonne d'informations à droite (centrée à 88 %, panneaux de
/// 17 % × 8 %), logo de la console en filigrane en bas à droite, bandeau d'aides noir en bas.
/// Téléphone debout : image et informations en haut, liste dessous.
/// Même modèle que la liste classique (dossiers, recherche, favoris, manette) : seul l'affichage change.
struct LinearGameListView: View {
    @ObservedObject var model: ConsoleBrowserViewModel
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var stats = GameStatsStore.shared
    @ObservedObject private var art = ConsoleArt.shared
    @ObservedObject private var sheets = GameMetadataStore.shared
    @AppStorage(InterfacePreference.linearScheme) private var schemeName = "dark"
    @AppStorage(GameMediaSettings.marqueeKey) private var showMarquee = true
    @AppStorage(GameMediaSettings.summaryKey) private var showSummary = true
    @AppStorage(GameMediaSettings.panelsKey) private var showPanels = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var palette: LinearPalette { .named(schemeName) }
    private var console: Console { model.console }
    /// Vidéo seulement quand la liste est vraiment à l'écran (pas pendant une partie, les réglages ou un menu)
    private var mediaActive: Bool {
        router.playing == nil && !router.showSettings && router.mainMenu == nil && router.systemSheet == nil
            && model.mediaViewer == nil && !model.keyboardOpen
    }
    private var info: SystemInfo? { SystemInfo.of(console) }

    /// Couleurs propres à la liste (colors.xml, Foncé)
    private enum ListColor {
        static let unselected = Color(white: 0x77 / 255)
        static let folder = Color(white: 0xBB / 255)
        static let panel = Color(white: 0x30 / 255)
        static let label = Color(white: 0xAB / 255)
    }

    var body: some View {
        let list = model.entries
        return GeometryReader { geo in
            let size = geo.size
            let landscape = size.width > size.height
            ZStack(alignment: .topLeading) {
                palette.background.ignoresSafeArea()
                if landscape { landscapeLayout(list, size: size) } else { portraitLayout(list, size: size) }
                if model.keyboardOpen {
                    ControllerKeyboardView(keyboard: model.keyboard, text: model.search,
                                           placeholder: "Rechercher un jeu \(console.name)",
                                           keyHeight: landscape ? 30 : 40) { model.tapKey(row: $0, column: $1) }
                        .frame(maxWidth: landscape ? size.width * 0.55 : .infinity)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: landscape ? .bottomTrailing : .bottom)
                        .padding(.bottom, helpHeight(size) + DS.Spacing.xs)
                        .padding(.horizontal, DS.Spacing.sm)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                helpBar(size)
                if let game = model.mediaViewer {
                    GameMediaViewer(game: game, index: $model.mediaViewerIndex) { model.mediaViewer = nil }
                        .transition(.opacity)
                        .zIndex(2)
                }
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .toolbar(.hidden, for: .navigationBar)
        .browserDialogs(model)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.keyboardOpen)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.folder)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.mediaViewer?.key)
        .onAppear {
            // Une seule colonne : haut/bas passent au titre suivant, même si la grille est choisie ailleurs
            model.gridColumns = 1
            art.load(console)
            art.loadSystemArt(console)
        }
    }

    // MARK: Paysage

    private func landscapeLayout(_ list: [ConsoleBrowserViewModel.Entry], size: CGSize) -> some View {
        // Les proportions du thème s'appliquent à la zone au-dessus du bandeau d'aides
        let w = size.width, h = size.height - helpHeight(size) - safeBottom
        let focused = model.focusedGame(in: list)
        return ZStack(alignment: .topLeading) {
            header(size, landscape: true)
                .frame(width: w * 0.6, alignment: .leading)
                .position(x: w * 0.03 + w * 0.3, y: h * 0.075)
            topRight(size)
                .frame(width: w * 0.36, alignment: .trailing)
                .position(x: w * 0.96 - w * 0.18, y: h * 0.075)
            fadingLine(width: w * 0.36).position(x: w * 0.03 + w * 0.18, y: h * 0.155)
            gameList(list, fontSize: max(13, h * 0.035), rowHeight: max(20, h * 0.035 * 1.5))
                .frame(width: w * 0.37, height: h * 0.735)
                .position(x: w * 0.02 + w * 0.185, y: h * 0.174 + h * 0.3675)
            mediaView(list, focused: focused)
                .frame(maxWidth: w * 0.377, maxHeight: h * 0.485)
                .position(x: w * 0.592, y: h * 0.417)
            descriptionView(focused, fontSize: max(11, h * 0.032))
                .frame(width: w * 0.374, height: h * 0.268, alignment: .topLeading)
                .position(x: w * 0.405 + w * 0.187, y: h * 0.674 + h * 0.134)
            fadingLine(width: w * 0.17, centered: true).position(x: w * 0.88, y: h * 0.155)
            metadataColumn(focused, size: CGSize(width: w, height: h))
                .frame(width: w * 0.17)
                .position(x: w * 0.88, y: h * 0.174 + metadataHeight(CGSize(width: w, height: h)) / 2)
            watermark(CGSize(width: w, height: h)).position(x: w * 0.88, y: h * 0.887)
        }
        .frame(width: w, height: size.height, alignment: .top)
    }

    // MARK: Téléphone debout

    private func portraitLayout(_ list: [ConsoleBrowserViewModel.Entry], size: CGSize) -> some View {
        let w = size.width, h = size.height
        let focused = model.focusedGame(in: list)
        return VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack(alignment: .top) {
                header(size, landscape: false)
                Spacer(minLength: DS.Spacing.sm)
                topRight(size)
            }
            .padding(.horizontal, DS.Spacing.md)
            .padding(.top, DS.Spacing.xs)
            HStack(alignment: .top, spacing: DS.Spacing.md) {
                mediaView(list, focused: focused)
                    .frame(width: w * 0.4, height: h * 0.24)
                metadataColumn(focused, size: size, compact: true)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, DS.Spacing.md)
            fadingLine(width: w - DS.Spacing.md * 2).padding(.horizontal, DS.Spacing.md)
            gameList(list, fontSize: 17, rowHeight: 34)
                .padding(.horizontal, DS.Spacing.xs)
                .padding(.bottom, helpHeight(size))
        }
        .frame(width: w, height: h, alignment: .top)
    }

    // MARK: En-tête

    /// Nom de la console (ou du dossier ouvert), et dessous le dossier ou la recherche en cours
    private func header(_ size: CGSize, landscape: Bool) -> some View {
        let h = size.height
        return HStack(alignment: .center, spacing: DS.Spacing.sm) {
            Button { model.goBack() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: landscape ? max(16, h * 0.04) : 20, weight: .light))
                    .foregroundStyle(palette.primary)
                    .frame(minWidth: 32, minHeight: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Retour")
            VStack(alignment: .leading, spacing: 2) {
                Button { router.systemSheet = console } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(info?.name ?? console.name)
                            .font(.system(size: landscape ? max(20, h * 0.05) : 26, weight: .light))
                            .lineLimit(1)
                        Image(systemName: "info.circle")
                            .font(.system(size: landscape ? max(13, h * 0.03) : 16, weight: .light))
                            .foregroundStyle(palette.secondary)
                    }
                    .foregroundStyle(palette.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(info?.name ?? console.name), fiche de la console")
                .accessibilityAddTraits(.isHeader)
                if model.searching && !model.keyboardOpen {
                    searchField
                } else if let subtitle {
                    Text(subtitle)
                        .font(.system(size: landscape ? max(12, h * 0.03) : 14, weight: .light))
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var subtitle: String? {
        if !model.query.isEmpty { return "Recherche : « \(model.query) »" }
        if model.showsBreadcrumb, let last = model.trail.last { return last.displayName }
        if let text = library.progressText { return text }
        return [info?.manufacturer, info?.year].compactMap { $0 }.joined(separator: " · ").nilIfEmpty
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
            TextField("Rechercher", text: $model.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !model.search.isEmpty {
                Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("Effacer la recherche")
            }
        }
        .font(.subheadline)
        .foregroundStyle(palette.primary)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(ListColor.panel, in: RoundedRectangle(cornerRadius: 6))
        .frame(maxWidth: 280)
    }

    /// En haut à droite : position dans la liste, recherche, options
    private func topRight(_ size: CGSize) -> some View {
        let list = model.entries
        return HStack(spacing: DS.Spacing.sm) {
            if library.isScanning || library.isImporting { ProgressView().controlSize(.small).tint(palette.primary) }
            if !list.isEmpty {
                Text("\(min(model.focus + 1, list.count)) / \(list.count)")
                    .font(.system(size: max(12, min(size.width, size.height) * 0.032), weight: .light))
                    .foregroundStyle(palette.primary)
                    .monospacedDigit()
            }
            Button { model.toggleSearch() } label: { Image(systemName: "magnifyingglass") }
                .accessibilityLabel("Rechercher")
            optionsMenu
        }
        .font(.system(size: 17, weight: .light))
        .foregroundStyle(palette.primary)
        .buttonStyle(.plain)
    }

    private var optionsMenu: some View {
        Menu {
            Picker("Affichage", selection: $model.scope) {
                Label("Par dossiers", systemImage: "folder").tag(LibraryScope.folders)
                Label("Tous les jeux (A→Z)", systemImage: "textformat").tag(LibraryScope.all)
            }
            Divider()
            Button { router.importRequest = .init(console: console, folder: true) } label: {
                Label("Ajouter un dossier de jeux", systemImage: "folder.badge.plus")
            }
            Button { library.refresh(full: true) } label: { Label("Actualiser la liste", systemImage: "arrow.clockwise") }
            if let format = console.compressedFormat {
                Section("Format \(format.label) (gain de place)") {
                    Button { model.startSelecting() } label: { Label("Choisir des jeux à convertir…", systemImage: "checklist") }
                    Button { model.requestConversion(model.convertibleInScope) } label: {
                        Label(model.folder == nil ? "Convertir toute la \(console.shortName)" : "Convertir ce dossier",
                              systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                }
            }
            if console.core?.runsInPS2Kit == true {
                Button { router.launch(.ps2SystemMenu) } label: { Label("Menu de la console PS2", systemImage: "playstation.logo") }
            }
            Button { router.systemSheet = console } label: { Label("Fiche de la console", systemImage: "info.circle") }
            Button { router.openSettings(.gameMedia) } label: { Label("Affichage des jeux (image, vidéo)", systemImage: "play.rectangle") }
            Button { router.openSettings(.console(console)) } label: { Label("Réglages de la \(console.shortName)", systemImage: "slider.horizontal.3") }
            Button { router.openSettings() } label: { Label("Réglages", systemImage: "gearshape") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Options")
    }

    /// Fine ligne qui s'efface vers la droite (ou des deux côtés)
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

    // MARK: Liste des titres

    private func gameList(_ list: [ConsoleBrowserViewModel.Entry], fontSize: CGFloat, rowHeight: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                        row(entry, focused: index == model.focus, fontSize: fontSize)
                            .frame(height: rowHeight)
                            .contentShape(Rectangle())
                            .id(entry.id)
                            .onTapGesture { model.tap(index, in: list) }
                            .contextMenu { EntryMenu(entry: entry, model: model) }
                    }
                }
            }
            .refreshable { await library.refreshFully() }
            .onAppear { if model.focus < list.count { proxy.scrollTo(list[model.focus].id, anchor: .center) } }
            .onChange(of: model.focus) { index in
                guard index < list.count else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { proxy.scrollTo(list[index].id, anchor: .center) }
            }
            .overlay {
                if list.isEmpty {
                    Text(model.allGames.isEmpty ? "Aucun jeu \(console.name) pour l'instant" : "Aucun jeu ne correspond")
                        .font(.system(size: fontSize, weight: .light))
                        .foregroundStyle(palette.secondary)
                }
            }
        }
    }

    private func row(_ entry: ConsoleBrowserViewModel.Entry, focused: Bool, fontSize: CGFloat) -> some View {
        HStack(spacing: 8) {
            // Sélecteur : fin trait blanc devant le titre choisi
            Rectangle()
                .fill(focused ? palette.primary : .clear)
                .frame(width: 3)
                .padding(.vertical, 4)
            switch entry {
            case .folder(let node):
                Image(systemName: "folder").font(.system(size: fontSize * 0.85, weight: .light))
                Text(node.displayName).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(node.gameCount)").monospacedDigit().opacity(0.8)
            case .game(let game):
                if let checked = model.checkState(game) {
                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                }
                Text(game.title).lineLimit(1)
                Spacer(minLength: 4)
                if stats.stat(game).favorite {
                    Image(systemName: "star.fill").font(.system(size: fontSize * 0.7)).accessibilityLabel("Favori")
                }
                if game.inCloud {
                    Image(systemName: "icloud").font(.system(size: fontSize * 0.7)).accessibilityLabel("Dans iCloud")
                }
            }
        }
        .font(.system(size: fontSize, weight: focused ? .regular : .light))
        .foregroundStyle(focused ? palette.primary : (entry.isFolder ? ListColor.folder : ListColor.unselected))
        .padding(.trailing, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(focused ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Image, texte et informations du jeu choisi

    @ViewBuilder
    private func mediaView(_ list: [ConsoleBrowserViewModel.Entry], focused: Game?) -> some View {
        if let game = focused {
            GameMediaView(game: game, active: mediaActive)
                .id(game.id)
                .transition(.opacity)
                .onLongPressGesture(minimumDuration: 0.45) { model.openMediaViewer() }
                .onTapGesture { router.launch(game) }
                .accessibilityLabel("Jouer à \(game.title)")
                .accessibilityAddTraits(.isButton)
        } else if model.focus < list.count, case .folder(let node) = list[model.focus] {
            VStack(spacing: 8) {
                Image(systemName: "folder.fill").font(.system(size: 64, weight: .ultraLight))
                Text(node.displayName).font(.system(size: 18, weight: .light)).lineLimit(2).multilineTextAlignment(.center)
                Text("\(node.gameCount) jeu\(node.gameCount > 1 ? "x" : "")").font(.system(size: 14, weight: .light))
                    .foregroundStyle(palette.secondary)
            }
            .foregroundStyle(palette.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            systemArtFallback
        }
    }

    @ViewBuilder
    private var systemArtFallback: some View {
        if let image = art.systemArt[console] {
            Image(uiImage: image).resizable().aspectRatio(contentMode: .fit).padding(20)
        } else {
            ConsoleEmblem(console: console, height: 40, alignment: .center)
        }
    }

    /// Sous l'image : le résumé du jeu (fiche du scraper), à défaut la description de la console
    private func descriptionView(_ game: Game?, fontSize: CGFloat) -> some View {
        let sheet = game.flatMap { sheets.metadata(for: $0) }
        let summary = showSummary ? (sheet?.summary ?? info?.description) : nil
        let logo = showMarquee ? game.flatMap { sheets.mediaURL(sheet?.logo, console: $0.console) } : nil
        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 6) {
                if let game {
                    if let logo {
                        // Logo du jeu (marquee d'ES-DE) à la place du titre
                        MediaFileImage(url: logo, maxPixel: 600)
                            .frame(maxWidth: fontSize * 14, maxHeight: fontSize * 3.2, alignment: .leading)
                            .accessibilityLabel(game.title)
                    } else {
                        Text(game.title)
                            .font(.system(size: fontSize * 1.1, weight: .regular))
                            .foregroundStyle(palette.primary)
                            .lineLimit(2)
                    }
                }
                if let description = summary {
                    Text(description)
                        .font(.system(size: fontSize, weight: .light))
                        .lineSpacing(fontSize * 0.2)
                        .foregroundStyle(palette.secondary)
                }
                if showSummary, sheet?.summary != nil, let source = sheet?.summarySource {
                    Text("Résumé : \(source) (CC BY-SA)")
                        .font(.system(size: fontSize * 0.7, weight: .light))
                        .foregroundStyle(Color(white: 0x77 / 255))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Informations de la colonne de droite : les huit panneaux de Linear quand le jeu a une fiche du scraper
    /// (note, sortie, joueurs, genre, développeur, éditeur, dernière partie, temps de jeu), sinon le fichier
    private func panelItems(_ game: Game?, compact: Bool) -> [(String, String)] {
        guard let game else {
            return ["Format", "Taille", "Emplacement", "Favori", "Dernière partie", "Temps de jeu"].map { ($0, " ") }
        }
        let stat = stats.stat(game)
        let lastPlayed: String = stat.lastPlayed.map { Self.dateFormatter.string(from: $0) } ?? "Jamais"
        let playTime: String = stat.playSeconds > 0 ? GameStatsStore.format(stat.playSeconds) : "—"
        if let meta = sheets.metadata(for: game) {
            var full: [(String, String)] = []
            full.append(("Note", meta.ratingDisplay ?? "—"))
            full.append(("Sortie", meta.releaseDisplay ?? "—"))
            full.append(("Joueurs", meta.players ?? "—"))
            full.append(("Genre", meta.genre ?? "—"))
            full.append(("Développeur", meta.developer ?? "—"))
            full.append(("Éditeur", meta.publisher ?? "—"))
            full.append(("Dernière partie", lastPlayed))
            full.append(("Temps de jeu", playTime))
            // Debout : six panneaux suffisent à côté de la jaquette
            return compact ? [full[3], full[2], full[1], full[4], full[0], full[6]] : full
        }
        let size: String = game.size > 0 ? ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file) : "—"
        let place: String = game.inCloud ? "iCloud" : (game.isLinked ? "Mes dossiers" : "Rétrova")
        var items: [(String, String)] = []
        items.append(("Format", game.format))
        items.append(("Taille", size))
        items.append(("Emplacement", place))
        items.append(("Favori", stat.favorite ? "Oui" : "Non"))
        items.append(("Dernière partie", lastPlayed))
        items.append(("Temps de jeu", playTime))
        return items
    }

    private func metadataHeight(_ size: CGSize) -> CGFloat {
        let count: CGFloat = model.focusedGame(in: model.entries).flatMap { sheets.metadata(for: $0) } == nil ? 6 : 8
        return size.height * (0.08 * count + 0.003 * (count - 1))
    }

    /// Colonne d'informations : un panneau par information, étiquette grise au-dessus de la valeur
    private func metadataColumn(_ game: Game?, size: CGSize, compact: Bool = false) -> some View {
        let h = size.height
        let panelHeight = compact ? 40 : h * 0.08
        let labelSize = compact ? 11 : max(10, h * 0.03 * 0.85)
        let valueSize = compact ? 13 : max(11, h * 0.03)
        let items = showPanels ? panelItems(game, compact: compact) : []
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

    /// Logo de la console en filigrane, en bas à droite
    private func watermark(_ size: CGSize) -> some View {
        ConsoleEmblem(console: console, height: size.height * 0.07, alignment: .center)
            .frame(maxWidth: size.width * 0.145)
            .opacity(0.3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: Bandeau d'aides

    private func helpHeight(_ size: CGSize) -> CGFloat { max(40, min(size.width, size.height) * 0.06) }

    private func helpBar(_ size: CGSize) -> some View {
        let height = helpHeight(size)
        let focusedGame = model.focusedGame(in: model.entries)
        return VStack(spacing: 0) {
            Spacer()
            HStack(spacing: DS.Spacing.lg) {
                helpEntry("a.circle.fill", "Jouer") {
                    let list = model.entries
                    if model.focus < list.count { model.activate(list[model.focus]) }
                }
                helpEntry("b.circle.fill", "Retour") { model.goBack() }
                helpEntry("x.circle.fill", "Favori") { if let game = focusedGame { model.toggleFavorite(game) } }
                helpEntry("y.circle.fill", "Médias") { model.openMediaViewer() }
                helpEntry("magnifyingglass.circle.fill", "Rechercher") { model.toggleSearch() }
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

    private var safeBottom: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first?.safeAreaInsets.bottom ?? 0
    }

    private func helpEntry(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) { Image(systemName: symbol); Text(label) }
        }
        .buttonStyle(.plain)
    }
}

private extension ConsoleBrowserViewModel.Entry {
    var isFolder: Bool { if case .folder = self { return true } else { return false } }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Jaquette seule, à ses propres proportions (sans le fond flou de la liste classique), comme dans Linear
struct BareCover: View {
    let game: Game
    var cornerRadius: CGFloat = 6
    @State private var cover: UIImage?
    @ObservedObject private var sheets = GameMetadataStore.shared

    var body: some View {
        Group {
            if let cover {
                Image(uiImage: cover).resizable().interpolation(.high).scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 8)
            } else {
                // Pas encore de jaquette : carte sobre aux couleurs de la console, avec le titre
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(game.console.gradient)
                    .aspectRatio(DS.Size.coverAspect, contentMode: .fit)
                    .overlay {
                        VStack(spacing: DS.Spacing.xs) {
                            Image(systemName: game.console.symbol).font(.title).foregroundStyle(.white.opacity(0.35))
                            Text(game.title).font(.callout.weight(.semibold)).multilineTextAlignment(.center)
                                .foregroundStyle(.white.opacity(0.8)).padding(.horizontal, DS.Spacing.sm).lineLimit(3)
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
        .task(id: "\(game.key)#\(sheets.revision)") { cover = await CoverLoader.shared.cover(for: game, size: .large) }
    }
}

/// Fiche d'une console façon Linear : son illustration, fabricant, sortie, type, nombre de jeux, place occupée,
/// temps de jeu total et sa description (fiches du thème Linear pour ES-DE, licence MIT)
struct LinearSystemSheet: View {
    let console: Console
    @EnvironmentObject private var library: GameLibrary
    @ObservedObject private var art = ConsoleArt.shared
    @ObservedObject private var stats = GameStatsStore.shared
    @AppStorage(InterfacePreference.linearScheme) private var schemeName = "dark"
    @Environment(\.dismiss) private var dismiss

    private var palette: LinearPalette { .named(schemeName) }
    private var info: SystemInfo? { SystemInfo.of(console) }

    private static let releaseFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .long
        f.timeStyle = .none
        return f
    }()

    private var release: String? {
        guard let raw = info?.releaseDate else { return info?.year }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        return parser.date(from: raw).map { Self.releaseFormatter.string(from: $0) } ?? info?.year
    }

    private var rows: [(String, String)] {
        let games = library.games(for: console)
        let bytes = games.reduce(Int64(0)) { $0 + $1.size }
        let seconds = games.reduce(0.0) { $0 + stats.stat($1).playSeconds }
        var list: [(String, String)] = []
        if let maker = info?.manufacturer { list.append(("Fabricant", maker)) }
        if let release { list.append(("Sortie", release)) }
        if let kind = info?.hardware { list.append(("Type", kind)) }
        list.append(("Jeux", "\(games.count)"))
        if bytes > 0 { list.append(("Place occupée", ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))) }
        list.append(("Temps de jeu", seconds > 0 ? GameStatsStore.format(seconds) : "—"))
        return list
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack(alignment: .topTrailing) {
                palette.background.ignoresSafeArea()
                ScrollView(showsIndicators: false) {
                    if landscape {
                        HStack(alignment: .top, spacing: DS.Spacing.xl) {
                            VStack(spacing: DS.Spacing.md) { illustration(height: geo.size.height * 0.45); facts }
                                .frame(width: geo.size.width * 0.36)
                            details
                        }
                        .padding(DS.Spacing.xl)
                    } else {
                        VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                            illustration(height: geo.size.height * 0.22).frame(maxWidth: .infinity)
                            facts
                            details
                        }
                        .padding(DS.Spacing.lg)
                    }
                }
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .light))
                        .foregroundStyle(palette.primary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Fermer")
                .padding(DS.Spacing.sm)
            }
        }
        .onAppear { art.load(console); art.loadSystemArt(console) }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private func illustration(height: CGFloat) -> some View {
        if let image = art.systemArt[console] {
            Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
                .frame(maxHeight: height)
                .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
                .accessibilityHidden(true)
        } else {
            ConsoleEmblem(console: console, height: 48, alignment: .center).frame(height: height)
        }
    }

    private var facts: some View {
        VStack(spacing: 3) {
            ForEach(rows, id: \.0) { label, value in
                HStack {
                    Text(label).foregroundStyle(Color(white: 0xAB / 255))
                    Spacer(minLength: DS.Spacing.sm)
                    Text(value).foregroundStyle(palette.primary).multilineTextAlignment(.trailing)
                }
                .font(.system(size: 15, weight: .light))
                .padding(.horizontal, DS.Spacing.md)
                .frame(minHeight: 40)
                .background(Color(white: 0x30 / 255))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text(info?.name ?? console.name)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(palette.primary)
                .accessibilityAddTraits(.isHeader)
            Rectangle().fill(palette.primary).frame(height: 1.5)
                .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .leading, endPoint: .trailing))
            if let text = info?.description {
                Text(text)
                    .font(.system(size: 16, weight: .light))
                    .lineSpacing(4)
                    .foregroundStyle(palette.secondary)
            }
            Text("Fiche et illustration : thème Linear pour ES-DE (licence MIT).")
                .font(.caption2).foregroundStyle(Color(white: 0x77 / 255))
                .padding(.top, DS.Spacing.sm)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
