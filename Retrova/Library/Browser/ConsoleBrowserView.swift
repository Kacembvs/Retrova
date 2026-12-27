import SwiftUI

/// Page d'une console, façon ES-DE : liste + détails du jeu (ou grille de jaquettes), dossiers,
/// recherche. Toute la logique est dans `ConsoleBrowserViewModel`.
struct ConsoleBrowserView: View {
    @ObservedObject var model: ConsoleBrowserViewModel
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var gamepads: GamepadManager
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var stats = GameStatsStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Portrait : la fiche se replie en barre quand la liste défile, et se redéploie en haut de la liste
    @State private var detailCollapsed = false
    /// Hauteurs de la fiche (au repos / repliée), qui suivent la taille du texte
    @ScaledMetric(relativeTo: .title3) private var detailHeight = DS.Size.detailCompactHeight
    @ScaledMetric(relativeTo: .title3) private var detailCollapsedHeight = DS.Size.detailCollapsedHeight
    /// Proportion des tuiles de la grille, relevée à l'ouverture (0 = pas encore) pour qu'elles ne changent pas en défilant
    @State private var gridAspect: CGFloat = 0

    /// Part de la largeur occupée par la liste en paysage
    private static let landscapeListRatio: CGFloat = 0.44
    /// Défilement (en points) à partir duquel la fiche se replie, et en dessous duquel elle se redéploie (écart anti-clignotement)
    private static let collapseOffset: CGFloat = 48
    private static let expandOffset: CGFloat = 8
    /// Hauteur des touches du clavier manette
    private static let keyHeightPortrait: CGFloat = 40
    private static let keyHeightLandscape: CGFloat = 30

    private var console: Console { model.console }

    var body: some View {
        let list = model.entries
        return GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                ConsoleBackdrop(console: console)
                VStack(spacing: 0) {
                    header
                    content(list, size: geo.size, landscape: landscape)
                }
                // La barre du bas réserve sa place : le bouton Jouer et la liste ne passent jamais dessous
                .safeAreaInset(edge: .bottom, spacing: DS.Spacing.xs) {
                    if model.selecting {
                        selectionBar.padding(.bottom, DS.Spacing.xs)
                    } else {
                        VStack(spacing: DS.Spacing.xs) {
                            // Clavier manette : en bas en portrait ; en paysage, à droite sur les détails,
                            // pour que la liste filtrée reste visible à gauche
                            if model.keyboardOpen {
                                ControllerKeyboardView(keyboard: model.keyboard, text: model.search,
                                                       placeholder: "Rechercher un jeu \(console.name)",
                                                       keyHeight: landscape ? Self.keyHeightLandscape : Self.keyHeightPortrait) {
                                    model.tapKey(row: $0, column: $1)
                                }
                                .frame(maxWidth: landscape ? geo.size.width * (1 - Self.landscapeListRatio) : .infinity,
                                       alignment: .center)
                                .frame(maxWidth: .infinity, alignment: landscape ? .trailing : .center)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                            if gamepads.connectedName != nil {
                                ControllerHintBar(hints: hints)
                            }
                        }
                        .padding(.bottom, DS.Spacing.xs)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .browserDialogs(model)
        .animation(DS.Motion.resolve(DS.Motion.navigate, reduceMotion: reduceMotion), value: model.selecting)
        .animation(DS.Motion.resolve(DS.Motion.navigate, reduceMotion: reduceMotion), value: model.keyboardOpen)
        .animation(DS.Motion.resolve(DS.Motion.navigate, reduceMotion: reduceMotion), value: model.folder)
        .animation(DS.Motion.resolve(DS.Motion.navigate, reduceMotion: reduceMotion), value: model.layout)
    }

    /// Barre du mode sélection : tout cocher, nombre de jeux, convertir, annuler
    private var selectionBar: some View {
        HStack(spacing: DS.Spacing.sm) {
            Button("Annuler") { model.stopSelecting() }
                .font(.subheadline.weight(.semibold))
            Button("Tout") { model.toggleAllVisible() }
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: DS.Spacing.xs)
            PrimaryButton(title: "Convertir (\(model.selection.count))", icon: "arrow.down.right.and.arrow.up.left") {
                model.requestConversion(model.selectedGames)
            }
            .disabled(model.selection.isEmpty)
            .opacity(model.selection.isEmpty ? 0.5 : 1)
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.xs)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.horizontal, DS.Spacing.md)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var hints: [ControllerHintBar.Hint] {
        if model.keyboardOpen {
            return [.init(button: "A", label: "Taper"), .init(button: "B", label: "Effacer"),
                    .init(button: "X", label: "Espace"), .init(button: "Y", label: "Tout effacer"),
                    .init(button: "☰", label: "Valider")]
        }
        return [.init(button: "A", label: "Jouer"), .init(button: "B", label: "Retour"),
                .init(button: "⧉", label: "Rechercher"), .init(button: "X", label: "Favori"),
                .init(button: "Y", label: model.layout == .list ? "Grille" : "Liste"),
                .init(button: "L1 R1", label: "Console")]
    }

    // MARK: Contenu

    @ViewBuilder
    private func content(_ list: [ConsoleBrowserViewModel.Entry], size: CGSize, landscape: Bool) -> some View {
        if model.allGames.isEmpty {
            Spacer()
            MessageCard(title: "Aucun jeu \(console.name) pour l'instant",
                        message: "Choisis le dossier où sont tes jeux : Rétrova les lit là où ils sont, sans copie.") {
                ConsoleEmblem(console: console, height: DS.Size.emblemMedium)
            } actions: {
                PrimaryButton(title: "Choisir mon dossier \(console.name)", icon: "folder.badge.plus") {
                    router.importRequest = .init(console: console, folder: true)
                }
            }
            Spacer()
        } else if list.isEmpty {
            Spacer()
            Text("Aucun jeu ne correspond").foregroundStyle(DS.Palette.textSecondary).frame(maxWidth: .infinity)
            Spacer()
        } else if model.layout == .list {
            let detail = DetailPanel(game: model.focusedGame(in: list), console: console, landscape: landscape,
                                     collapsed: !landscape && detailCollapsed) { router.launch($0) }
            if landscape {
                HStack(spacing: 0) {
                    gameList(list).frame(width: size.width * Self.landscapeListRatio)
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                // La fiche est posée AU-DESSUS de la liste (la liste réserve sa place en haut) : la replier ne déplace
                // aucune ligne, donc pas de saut de contenu ni de perte de position pendant le défilement
                ZStack(alignment: .top) {
                    gameList(list, topInset: detailHeight)
                    detail
                        .frame(height: detailCollapsed ? detailCollapsedHeight : detailHeight)
                        .clipped()
                        .background {
                            Rectangle().fill(.ultraThinMaterial).overlay(DS.Palette.background.opacity(0.55))
                        }
                        .overlay(alignment: .bottom) { Divider().overlay(DS.Palette.stroke) }
                        .animation(DS.Motion.resolve(DS.Motion.navigate, reduceMotion: reduceMotion), value: detailCollapsed)
                }
            }
        } else {
            gameGrid(list, width: size.width)
        }
    }

    // MARK: En-tête

    private var header: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm - 2) {
            HStack(spacing: DS.Spacing.sm - 2) {
                RoundIconButton(icon: "chevron.left", label: "Retour") { model.goBack() }
                ConsoleEmblem(console: console, height: DS.Size.emblemSmall)
                    .accessibilityLabel(console.name)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                RoundIconButton(icon: "magnifyingglass", label: "Rechercher") { model.toggleSearch() }
                RoundIconButton(icon: model.layout == .list ? "square.grid.2x2.fill" : "list.bullet",
                                label: model.layout == .list ? "Afficher en grille" : "Afficher en liste") { model.toggleLayout() }
                optionsMenu
            }
            HStack(spacing: DS.Spacing.xs) {
                ConsoleStatusChips(console: console)
                Spacer()
                if library.isScanning || library.isImporting { ProgressView().controlSize(.small) }
                Text(GameAccessibility.count(model.uniqueGames.count))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.Palette.textSecondary)
            }
            if model.searching && !model.keyboardOpen { searchField }
            if model.showsBreadcrumb { breadcrumb }
            if let text = library.progressText {
                Text(text).font(.caption.weight(.semibold)).foregroundStyle(DS.Palette.accent).lineLimit(1)
            }
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.top, DS.Spacing.xs - 2)
        .padding(.bottom, DS.Spacing.xs)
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
                    Button { model.startSelecting() } label: {
                        Label("Choisir des jeux à convertir…", systemImage: "checklist")
                    }
                    Button { model.requestConversion(model.convertibleInScope) } label: {
                        Label(model.folder == nil ? "Convertir toute la \(console.shortName)" : "Convertir ce dossier",
                              systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                }
            }
            // PS2 intégrée : démarrer la console sans jeu (menu de la PS2 : langue, heure, cartes mémoire)
            if console.core?.runsInPS2Kit == true {
                Button { router.launch(.ps2SystemMenu) } label: {
                    Label("Menu de la console PS2", systemImage: "playstation.logo")
                }
            }
            Button { router.openSettings() } label: { Label("Réglages", systemImage: "gearshape") }
        } label: {
            RoundMenuLabel(icon: "ellipsis")
        }
        .accessibilityLabel("Options")
    }

    private var searchField: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(DS.Palette.textSecondary)
            TextField("Rechercher un jeu \(console.name)", text: $model.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !model.search.isEmpty {
                Button { model.search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(DS.Palette.textSecondary)
                }
                .accessibilityLabel("Effacer la recherche")
            }
        }
        .padding(DS.Spacing.sm - 2)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.medium - 2))
    }

    private var breadcrumb: some View {
        let trail = model.trail
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Spacing.xs - 2) {
                Button { model.enter(nil) } label: { Image(systemName: "house.fill") }
                    .accessibilityLabel("Racine \(console.name)")
                ForEach(trail, id: \.path) { node in
                    let current = node.path == model.folder
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(DS.Palette.textSecondary)
                        .accessibilityHidden(true)
                    Button { model.enter(node.path) } label: {
                        Text(node.displayName).fontWeight(current ? .bold : .regular)
                    }
                    .foregroundStyle(current ? DS.Palette.textPrimary : DS.Palette.accent)
                }
            }
            .font(.subheadline)
        }
    }

    // MARK: Liste et grille

    private func gameList(_ list: [ConsoleBrowserViewModel.Entry], topInset: CGFloat = 0) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: DS.Spacing.xs - 2) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                        if let letter = Self.sectionLetter(at: index, in: list) { LetterHeader(letter: letter) }
                        Group {
                            switch entry {
                            case .folder(let node): FolderRow(node: node, console: console, focused: index == model.focus)
                            case .game(let game): GameRow(game: game, stat: stats.stat(game), focused: index == model.focus,
                                                          checked: model.checkState(game))
                            }
                        }
                        .id(entry.id)
                        .onTapGesture { model.tap(index, in: list) }
                        .contextMenu { EntryMenu(entry: entry, model: model) }
                    }
                }
                .padding(.horizontal, DS.Spacing.sm - 2)
                .padding(.top, topInset + DS.Spacing.xs - 2)
                .padding(.bottom, DS.Spacing.xxl * 2)
                .background(GeometryReader { geo in
                    Color.clear.preference(key: ListScrollOffsetKey.self,
                                           value: -geo.frame(in: .named(Self.listSpace)).minY)
                })
            }
            .coordinateSpace(name: Self.listSpace)
            .onPreferenceChange(ListScrollOffsetKey.self) { updateCollapse(offset: $0) }
            .trackingScrollOffset { updateCollapse(offset: $0) }
            // Tirer la liste vers le bas : relecture complète des dossiers
            .refreshable { await library.refreshFully() }
            .onAppear { scroll(proxy, to: model.focus, in: list, animated: false) }
            .onChange(of: model.focus) { scroll(proxy, to: $0, in: list, animated: true) }
        }
    }

    private static let listSpace = "libraryList"

    /// Replie la fiche quand on descend dans la liste, la redéploie en haut. Replier la fiche agrandit la liste mais ne change pas
    /// la position de défilement : pas de saut, pas de boucle ; l'état ne change qu'au franchissement d'un seuil.
    private func updateCollapse(offset: CGFloat) {
        if !detailCollapsed, offset > Self.collapseOffset {
            detailCollapsed = true
        } else if detailCollapsed, offset < Self.expandOffset {
            detailCollapsed = false
        }
    }

    /// Lettre à afficher avant ce jeu : seulement quand elle change par rapport au jeu précédent (les dossiers n'en ont pas)
    private static func sectionLetter(at index: Int, in list: [ConsoleBrowserViewModel.Entry]) -> String? {
        guard case .game(let game) = list[index] else { return nil }
        let letter = letter(of: game.title)
        if index > 0, case .game(let previous) = list[index - 1], Self.letter(of: previous.title) == letter { return nil }
        return letter
    }

    private static func letter(of title: String) -> String {
        guard let first = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased().first,
              first.isLetter else { return "#" }
        return String(first)
    }

    private func gameGrid(_ list: [ConsoleBrowserViewModel.Entry], width: CGFloat) -> some View {
        // Colonnes selon la largeur réellement disponible (et un cran de moins aux très grandes tailles de texte)
        let spacing = DS.Spacing.md - 6
        let available = width - DS.Spacing.sm * 2
        var columns = max(2, Int((available + spacing) / (DS.Size.gridTileWidth + spacing)))
        if typeSize.isAccessibilitySize { columns = max(2, columns - 1) }
        let aspect = gridAspect > 0 ? gridAspect : CoverAspect.aspect(for: console)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns),
                          alignment: .leading, spacing: DS.Spacing.md) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                        let focused = index == model.focus
                        Group {
                            switch entry {
                            case .folder(let node): FolderTile(node: node, console: console, aspect: aspect, titleLines: 1)
                            case .game(let game): GameTile(game: game, stat: stats.stat(game), aspect: aspect, titleLines: 1,
                                                           checked: model.checkState(game))
                            }
                        }
                        .padding(DS.Spacing.xxs)
                        .focusHighlight(focused, cornerRadius: DS.Radius.medium + 2)
                        .scaleEffect(focused && !reduceMotion ? DS.Focus.scale : 1)
                        .animation(DS.Motion.resolve(DS.Motion.focus, reduceMotion: reduceMotion), value: focused)
                        .id(entry.id)
                        .onTapGesture { model.tap(index, in: list) }
                        .contextMenu { EntryMenu(entry: entry, model: model) }
                    }
                }
                .padding(.horizontal, DS.Spacing.sm)
                .padding(.top, DS.Spacing.xs - 2)
                .padding(.bottom, DS.Spacing.xxl * 2)
            }
            .refreshable { await library.refreshFully() }
            .onAppear {
                if gridAspect == 0 { gridAspect = CoverAspect.aspect(for: console) }
                model.gridColumns = columns
                scroll(proxy, to: model.focus, in: list, animated: false)
            }
            .onChange(of: columns) { model.gridColumns = $0 }
            .onChange(of: console) { gridAspect = CoverAspect.aspect(for: $0) }
            .onChange(of: model.focus) { scroll(proxy, to: $0, in: list, animated: true) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, to index: Int, in list: [ConsoleBrowserViewModel.Entry], animated: Bool) {
        guard index < list.count else { return }
        if animated {
            withAnimation(DS.Motion.resolve(DS.Motion.focus, reduceMotion: reduceMotion)) { proxy.scrollTo(list[index].id, anchor: .center) }
        } else {
            proxy.scrollTo(list[index].id, anchor: .center)
        }
    }
}

/// Appui long sur un jeu ou un dossier (liste classique et liste Linear)
struct EntryMenu: View {
    let entry: ConsoleBrowserViewModel.Entry
    @ObservedObject var model: ConsoleBrowserViewModel
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        switch entry {
        case .folder(let node):
            Button { library.setHidden(true, folder: URL(fileURLWithPath: node.path)) } label: {
                Label("Masquer ce dossier", systemImage: "eye.slash")
            }
        case .game(let game):
            Button { router.launch(game) } label: { Label("Jouer", systemImage: "play.fill") }
            Button { model.toggleFavorite(game) } label: {
                Label(model.isFavorite(game) ? "Retirer des favoris" : "Ajouter aux favoris",
                      systemImage: model.isFavorite(game) ? "star.slash" : "star")
            }
            Button { ScraperService.shared.scrape([game], force: true) } label: {
                Label("Récupérer la fiche (scraper)", systemImage: "square.and.arrow.down")
            }
            if game.isLinked {
                if game.inCloud {
                    Button { Task { _ = await library.prepareForLaunch(game) } } label: {
                        Label("Télécharger sur l'iPhone", systemImage: "icloud.and.arrow.down")
                    }
                } else if library.canFreeSpace(game) {
                    Button { library.freeSpace(game) } label: {
                        Label("Libérer l'espace (garder dans iCloud)", systemImage: "icloud.and.arrow.up")
                    }
                }
                if GameLibrary.isCompressible(game), let format = game.console.compressedFormat {
                    Button { library.compressLinked([game]) } label: {
                        Label("Convertir en \(format.label) (remplace l'original)", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            }
            Divider()
            Button(role: .destructive) { model.pendingDeletion = game } label: { Label("Supprimer", systemImage: "trash") }
        }
    }
}

/// BIOS / JIT / moteur de la console, en pastilles
struct ConsoleStatusChips: View {
    let console: Console
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var router: AppRouter
    /// Vérifié une fois (accès disque), pas à chaque rafraîchissement de l'écran
    @State private var biosOK: Bool?

    var body: some View {
        HStack(spacing: DS.Spacing.xs - 2) {
            if console.needsJIT {
                StatusChip(title: router.jitEnabled ? "JIT actif" : "Activer le JIT",
                           icon: router.jitEnabled ? "bolt.fill" : "bolt.slash.fill",
                           tone: router.jitEnabled ? .success : .warning) {
                    if router.jitEnabled { router.showJITHelp = true } else { router.activateJIT() }
                }
            }
            if !Storage.needsNoBIOS(console), let biosOK {
                StatusChip(title: biosOK ? "BIOS OK" : "BIOS manquant",
                           icon: biosOK ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                           tone: biosOK ? .success : .warning) { router.showBIOSPicker = true }
            }
            // BIOS facultatif (GameCube, DS…) : signalé quand même, il apporte l'intro et le logo de la console
            else if Storage.hasOptionalBIOS(console), let biosOK {
                StatusChip(title: biosOK ? "BIOS OK" : "Sans BIOS : pas d'intro",
                           icon: biosOK ? "checkmark.seal.fill" : "info.circle.fill",
                           tone: biosOK ? .success : .neutral) { router.showBIOSPicker = true }
            }
            // Moteur utilisé : un toucher ouvre les réglages de la console pour en changer
            if let core = console.core {
                StatusChip(title: core.displayName, icon: "cpu") { router.openSettings(.console(console)) }
            }
        }
        .task(id: library.biosRevision) {
            if console == .gamecube && GCKit.isEmbedded { Storage.syncGameCubeIPLs() }
            var found = !Storage.biosFiles(for: console).isEmpty
            // PS3, PS Vita : présent dans un dossier BIOS du joueur, Rétrova ira le prendre au premier lancement
            if !found, let firmware = SystemFirmware.required(by: console) {
                found = await Task.detached(priority: .utility) { BIOSFolders.withFirmware(firmware) { _ in true } ?? false }.value
            }
            biosOK = found
        }
    }
}

/// Confirmations de la page d'une console (conversion CHD / RVZ, suppression), communes aux deux styles de liste
struct BrowserDialogs: ViewModifier {
    @ObservedObject var model: ConsoleBrowserViewModel
    private var console: Console { model.console }

    private var conversionTitle: String {
        let count = model.pendingConversion?.count ?? 0
        return "Convertir \(GameAccessibility.count(count)) en \(console.compressedFormat?.label ?? "CHD") ?"
    }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(conversionTitle, isPresented: Binding(
            get: { model.pendingConversion != nil },
            set: { if !$0 { model.pendingConversion = nil } }), titleVisibility: .visible) {
            Button("Convertir et remplacer les originaux") { model.confirmConversion() }
            Button("Annuler", role: .cancel) { model.pendingConversion = nil }
        } message: {
            Text("Chaque jeu est téléchargé, converti, contrôlé octet par octet, puis le .\(console.compressedFormat?.fileExtension ?? "chd") remplace l'original (gardé 30 jours dans « Supprimés récemment » d'iCloud). Mieux vaut être en Wi-Fi.")
        }
            .confirmationDialog(model.pendingDeletion.map { "Supprimer « \($0.title) » ?" } ?? "", isPresented: Binding(
            get: { model.pendingDeletion != nil },
            set: { if !$0 { model.pendingDeletion = nil } }), titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { model.confirmDeletion() }
            Button("Annuler", role: .cancel) { model.pendingDeletion = nil }
        } message: {
            Text(model.pendingDeletion?.isLinked == true
                 ? "Le jeu est supprimé de ton dossier (pistes et disques compris). Dans iCloud Drive, il reste 30 jours dans « Supprimés récemment ». Tes sauvegardes et états sont gardés."
                 : "Le jeu est supprimé de Rétrova. Tes sauvegardes et états sont gardés.")
        }
    }
}

extension View {
    func browserDialogs(_ model: ConsoleBrowserViewModel) -> some View { modifier(BrowserDialogs(model: model)) }
}

/// Position de défilement de la liste portrait (0 en haut), lue pour replier la fiche du jeu
private struct ListScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

extension View {
    /// Position de défilement lue par l'API d'iOS (iOS 18+) : plus fiable que la mesure par géométrie, qui sert de repli avant
    @ViewBuilder
    fileprivate func trackingScrollOffset(_ onChange: @escaping (CGFloat) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                onChange(offset)
            }
        } else {
            self
        }
    }
}
