import SwiftUI
import MachO
import UniformTypeIdentifiers

/// Affichage des jeux : grandes jaquettes, ou liste de titres avec la jaquette du jeu choisi à côté
enum LibraryLayout: String { case grid, list }
/// Parcours : par dossiers (ton rangement) ou tous les jeux d'un coup
enum LibraryScope: String { case folders, all }

struct LibraryView: View {
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var gamepads: GamepadManager
    @AppStorage("retrova.selectedConsole") private var selectedRaw = Console.dreamcast.rawValue
    @AppStorage("retrova.layout") private var layoutRaw = LibraryLayout.grid.rawValue
    @AppStorage("retrova.scope") private var scopeRaw = LibraryScope.folders.rawValue
    @State private var showImporter = false
    @State private var importFolder = false
    @State private var showLinker = false
    @State private var showBIOSPicker = false
    @State private var showJITHelp = false
    @State private var playing: Game?
    @State private var jitEnabled = RetrovaIsJITEnabled()
    @State private var search = ""
    @State private var showSettings = false
    @State private var showSources = false
    /// Dossier ouvert pour chaque console (chemin complet), nil = racine
    @State private var openFolder: [Console: String] = [:]
    @State private var selectedGame: Game?
    @ObservedObject private var stats = GameStatsStore.shared

    private var selectedConsole: Console {
        get { Console(rawValue: selectedRaw) ?? .dreamcast }
    }
    private var layout: LibraryLayout { LibraryLayout(rawValue: layoutRaw) ?? .grid }
    private var scope: LibraryScope { LibraryScope(rawValue: scopeRaw) ?? .folders }

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14)]

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let landscape = geo.size.width > geo.size.height
                ZStack {
                    Theme.background.ignoresSafeArea()
                    HStack(spacing: 0) {
                        mainScroll(landscape: landscape)
                        if layout == .list && landscape && selectedConsole.available {
                            CoverPanel(game: selectedGame ?? visibleGames.first, compact: false) { launch($0) }
                                .frame(width: geo.size.width * 0.4)
                                .padding(.trailing, 12)
                        }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: importFolder ? [.folder] : [.item],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { library.importFiles(urls, console: selectedConsole) }
        }
        .background {
            // Lier une collection complète (les jeux restent où ils sont)
            Color.clear.fileImporter(isPresented: $showLinker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first { library.link(url) }
            }
        }
        .background {
            // BIOS : un dossier entier (ou des fichiers), chaque BIOS est reconnu et rangé tout seul
            Color.clear.fileImporter(isPresented: $showBIOSPicker, allowedContentTypes: [.folder, .item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { library.importBIOS(urls) }
            }
        }
        .overlay {
            if let preparing = library.preparing { PreparingOverlay(state: preparing) { library.cancelPreparation() } }
        }
        .sheet(isPresented: $showJITHelp) { JITHelpView() }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(library) }
        .sheet(isPresented: $showSources) { NavigationStack { SourcesView() }.environmentObject(library) }
        .fullScreenCover(item: $playing) { game in
            EmulatorScreen(game: game)
                .environmentObject(gamepads)
                .environmentObject(library)
        }
        .alert(library.lastImportMessage ?? "", isPresented: Binding(
            get: { library.lastImportMessage != nil },
            set: { if !$0 { library.lastImportMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            jitEnabled = RetrovaIsJITEnabled()
        }
    }

    private func mainScroll(landscape: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18, pinnedViews: [.sectionHeaders]) {
                header
                consolePicker
                if selectedConsole.available {
                    ConsoleHero(console: selectedConsole, count: consoleGames.count)
                    statusRow
                    Section {
                        gamesSection
                    } header: {
                        if layout == .list && !landscape, let game = selectedGame ?? visibleGames.first {
                            CoverPanel(game: game, compact: true) { launch($0) }
                                .padding(.vertical, 6)
                                .background(Color(red: 0.04, green: 0.04, blue: 0.07).opacity(0.96))
                        }
                    }
                } else {
                    comingSoon
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 40)
        }
    }

    // MARK: - En-tête

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Rétrova")
                    .font(.system(size: 38, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [Theme.accent, .pink], startPoint: .leading, endPoint: .trailing))
                Text("Toutes tes consoles, une seule app · build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Réglages")
            Menu {
                Section("Sans copie : les jeux restent où ils sont") {
                    Button { importFolder = true; showImporter = true } label: {
                        Label("Ajouter un dossier de jeux \(selectedConsole.name)", systemImage: "folder.badge.plus")
                    }
                    Button { importFolder = false; showImporter = true } label: {
                        Label("Ajouter des jeux \(selectedConsole.name)", systemImage: "doc.badge.plus")
                    }
                    Button { showLinker = true } label: {
                        Label("Lier toute ma collection (toutes consoles)", systemImage: "link.badge.plus")
                    }
                }
                Button { showBIOSPicker = true } label: {
                    Label("Ajouter mon dossier BIOS (tri automatique)", systemImage: "cpu")
                }
                Button { showSources = true } label: {
                    Label("Mes sources de jeux", systemImage: "externaldrive.connected.to.line.below")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.title3.weight(.bold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Ajouter des jeux")
        }
        .padding(.top, 12)
    }

    private var consolePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Console.allCases) { console in
                    Button {
                        withAnimation(.spring(response: 0.3)) {
                            selectedRaw = console.rawValue
                            selectedGame = nil
                            search = ""
                        }
                    } label: {
                        ConsoleChip(console: console, selected: selectedConsole == console,
                                    count: library.games(for: console).count)
                    }
                }
            }
        }
    }

    // MARK: - JIT / BIOS / manette

    private var statusRow: some View {
        VStack(spacing: 10) {
            if selectedConsole.needsJIT {
                Button { if jitEnabled { showJITHelp = true } else { enableJIT() } } label: {
                    StatusPill(icon: jitEnabled ? "bolt.fill" : "bolt.slash.fill",
                               title: jitEnabled ? "JIT actif" : "Activer le JIT",
                               detail: jitEnabled ? "Prêt à jouer à pleine vitesse" : "Touche ici : StikDebug l'active et te ramène ici",
                               color: jitEnabled ? .green : .orange)
                }
            }
            HStack(spacing: 10) {
                let _ = library.ps1BIOS   // se redessine après un import
                let found = Storage.biosFiles(for: selectedConsole)
                if Storage.needsNoBIOS(selectedConsole) {
                    StatusPill(icon: "checkmark.seal.fill", title: "Aucun BIOS requis",
                               detail: "Ajoute directement tes jeux", color: .green)
                } else {
                    Button { showBIOSPicker = true } label: {
                        StatusPill(icon: found.isEmpty ? "plus.circle.fill" : "checkmark.seal.fill",
                                   title: found.isEmpty ? "Ajouter le BIOS" : "BIOS trouvé",
                                   detail: found.isEmpty ? selectedConsole.biosHint : found.joined(separator: ", "),
                                   color: found.isEmpty ? (selectedConsole == .neogeo ? .red : .orange) : .green)
                    }
                }
                StatusPill(icon: "gamecontroller.fill",
                           title: gamepads.connectedName ?? "Tactile",
                           detail: gamepads.connectedName == nil ? "Aucune manette" : "Manette connectée",
                           color: gamepads.connectedName == nil ? .gray : .blue)
            }
        }
    }

    // MARK: - Jeux

    private var consoleGames: [Game] { library.games(for: selectedConsole) }

    /// Tous les jeux, un même jeu rangé dans plusieurs dossiers n'apparaissant qu'une fois
    private var uniqueGames: [Game] {
        var seen = Set<String>()
        return consoleGames.filter { seen.insert("\($0.title.lowercased())|\($0.size)").inserted }
    }

    private var searching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    private var currentFolder: String? {
        guard scope == .folders, !searching, let path = openFolder[selectedConsole] else { return nil }
        return path
    }

    /// Contenu du dossier ouvert : sous-dossiers et jeux qui y sont directement
    private var folderContents: (folders: [FolderNode], games: [Game]) {
        FolderNode.contents(of: currentFolder, games: consoleGames, internalName: "Dans Rétrova")
    }

    private var visibleGames: [Game] {
        if searching {
            let trimmed = search.trimmingCharacters(in: .whitespaces)
            return uniqueGames.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
        }
        return scope == .all ? uniqueGames : folderContents.games
    }

    @ViewBuilder
    private var gamesSection: some View {
        HStack(spacing: 10) {
            Picker("", selection: $scopeRaw) {
                Text("Dossiers").tag(LibraryScope.folders.rawValue)
                Text("Tous").tag(LibraryScope.all.rawValue)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 200)
            Spacer()
            if library.isImporting || library.isScanning { ProgressView().tint(Theme.accent) }
            Button {
                withAnimation { layoutRaw = layout == .grid ? LibraryLayout.list.rawValue : LibraryLayout.grid.rawValue }
            } label: {
                Image(systemName: layout == .grid ? "list.bullet.rectangle" : "square.grid.2x2")
                    .font(.headline)
                    .frame(width: 40, height: 36)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
            }
            .accessibilityLabel(layout == .grid ? "Afficher en liste" : "Afficher en grille")
        }
        if let text = library.progressText {
            Label(text, systemImage: "arrow.triangle.2.circlepath")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
        }
        if consoleGames.isEmpty {
            EmptyLibraryCard(console: selectedConsole,
                             onAddFolder: { importFolder = true; showImporter = true },
                             onLinkCollection: { showLinker = true })
        } else {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Rechercher parmi \(uniqueGames.count) jeux", text: $search)
                if searching {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                }
            }
            .padding(12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))

            if !searching && (scope == .all || currentFolder == nil) {
                shelf("Continuer", games: recentGames)
                shelf("Favoris", games: favoriteGames)
            }
            if scope == .folders && !searching {
                breadcrumb
                let folders = folderContents.folders
                if !folders.isEmpty { folderList(folders) }
            }
            let list = visibleGames
            if !list.isEmpty {
                Text(searching ? "Résultats · \(list.count)" : (scope == .all ? "Tous les jeux · \(list.count)" : "Jeux · \(list.count)"))
                    .font(.headline).foregroundStyle(.secondary)
            }
            if layout == .grid {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(list) { game in gameCell(game) }
                }
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(list) { game in gameRow(game) }
                }
            }
        }
    }

    // Fil d'Ariane du dossier ouvert
    @ViewBuilder
    private var breadcrumb: some View {
        if let path = currentFolder {
            let trail = FolderNode.trail(to: path, games: consoleGames, internalName: "Dans Rétrova")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button { openFolder[selectedConsole] = nil } label: {
                        Label(selectedConsole.name, systemImage: "house.fill").font(.subheadline.weight(.semibold))
                    }
                    ForEach(trail) { node in
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                        Button { openFolder[selectedConsole] = node.path } label: {
                            Text(node.displayName).font(.subheadline.weight(node.path == path ? .bold : .regular))
                        }
                        .foregroundStyle(node.path == path ? .white : Theme.accent)
                    }
                }
            }
        }
    }

    private func folderList(_ folders: [FolderNode]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: layout == .grid ? 150 : 280), spacing: 10)], spacing: 10) {
            ForEach(folders) { node in
                Button { withAnimation(.easeOut(duration: 0.2)) { openFolder[selectedConsole] = node.path; selectedGame = nil } } label: {
                    FolderCard(node: node, console: selectedConsole)
                }
                .contextMenu {
                    if node.isFolderOnDisk {
                        Button { library.setHidden(true, folder: URL(fileURLWithPath: node.path)) } label: {
                            Label("Masquer ce dossier", systemImage: "eye.slash")
                        }
                    }
                }
            }
        }
    }

    private var recentGames: [Game] {
        consoleGames
            .filter { stats.stat($0).lastPlayed != nil }
            .sorted { (stats.stat($0).lastPlayed ?? .distantPast) > (stats.stat($1).lastPlayed ?? .distantPast) }
            .prefix(8).map { $0 }
    }

    private var favoriteGames: [Game] {
        consoleGames.filter { stats.stat($0).favorite }
    }

    @ViewBuilder
    private func shelf(_ title: String, games: [Game]) -> some View {
        if !games.isEmpty {
            Text(title).font(.headline).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(games) { game in
                        gameCell(game).frame(width: 130)
                    }
                }
            }
        }
    }

    private func gameCell(_ game: Game) -> some View {
        GameCard(game: game, stat: stats.stat(game))
            .onTapGesture { launch(game) }
            .contextMenu { gameMenu(game) }
    }

    private func gameRow(_ game: Game) -> some View {
        let selected = (selectedGame ?? visibleGames.first)?.id == game.id
        return GameRow(game: game, stat: stats.stat(game), selected: selected)
            .onTapGesture {
                if selected { launch(game) } else { withAnimation(.easeOut(duration: 0.15)) { selectedGame = game } }
            }
            .contextMenu { gameMenu(game) }
    }

    @ViewBuilder
    private func gameMenu(_ game: Game) -> some View {
        Button { launch(game) } label: { Label("Jouer", systemImage: "play.fill") }
        Button { stats.toggleFavorite(game) } label: {
            Label(stats.stat(game).favorite ? "Retirer des favoris" : "Ajouter aux favoris",
                  systemImage: stats.stat(game).favorite ? "star.slash" : "star")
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
            if game.console.chdConvertible.contains(game.url.pathExtension.lowercased()) {
                Button { library.convertLinkedToCHD([game]) } label: {
                    Label("Convertir en CHD (remplace l'original)", systemImage: "arrow.triangle.2.circlepath")
                }
            }
        } else {
            Button(role: .destructive) { library.delete(game) } label: { Label("Supprimer", systemImage: "trash") }
        }
    }

    private func launch(_ game: Game) {
        if !game.missingTracks.isEmpty {
            library.lastImportMessage = "Il manque des pistes pour \(game.title) : \(game.missingTracks.joined(separator: ", ")).\n\nAjoute plutôt le dossier qui contient le .cue et ses .bin (+ › Ajouter un dossier de jeux)."
            return
        }
        jitEnabled = RetrovaIsJITEnabled()
        guard !game.console.needsJIT || jitEnabled else { enableJIT(); return }
        guard library.preparing == nil else { return }
        Task {
            // Dossier lié : téléchargement iCloud et extraction éventuels avant de lancer
            if let ready = await library.prepareForLaunch(game) { playing = ready }
        }
    }

    /// Demande à StikDebug d'activer le JIT sur CETTE instance de Rétrova (pid), avec universal.js,
    /// puis StikDebug nous ramène dans l'app.
    private func enableJIT() {
        var components = URLComponents()
        components.scheme = "stikdebug"
        components.host = "enable-jit"
        components.queryItems = [
            URLQueryItem(name: "pid", value: String(ProcessInfo.processInfo.processIdentifier)),
            URLQueryItem(name: "bundle-id", value: HostApp.bundleIdentifier),
            URLQueryItem(name: "script-name", value: "universal.js")
        ]
        guard let url = components.url else { return }
        UIApplication.shared.open(url) { opened in
            if !opened { showJITHelp = true }
        }
    }

    private var comingSoon: some View {
        VStack(spacing: 14) {
            ConsoleEmblem(console: selectedConsole, height: 54)
            Text("\(selectedConsole.name) arrive bientôt")
                .font(.title3.weight(.bold))
            Text("Cette console sera ajoutée quand elle tournera parfaitement sur iPhone.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(30)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22))
        .padding(.top, 20)
    }
}

// MARK: - Composants

struct StatusPill: View {
    let icon: String
    let title: String
    let detail: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct GameCard: View {
    let game: Game
    var stat = GameStat()
    @State private var cover: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 16)
                    .fill(LinearGradient(colors: game.console.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                if let cover {
                    Image(uiImage: cover)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                } else {
                    Image(systemName: game.console.symbol)
                        .font(.system(size: 64))
                        .foregroundStyle(.white.opacity(0.15))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HStack(spacing: 4) {
                    Text(game.missingTracks.isEmpty ? game.format : "PISTES MANQUANTES")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(game.missingTracks.isEmpty ? Color.black.opacity(0.45) : Color.orange, in: Capsule())
                    if game.inCloud {
                        Image(systemName: "icloud")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(Color.black.opacity(0.45), in: Circle())
                    }
                    if stat.favorite {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(.yellow)
                            .padding(4)
                            .background(Color.black.opacity(0.45), in: Circle())
                    }
                }
                .padding(8)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            Text(game.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .foregroundStyle(.white)
            if stat.playSeconds > 0 {
                Text(GameStatsStore.format(stat.playSeconds))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .task(id: game.key) {
            cover = await CoverLoader.shared.cover(for: game)
        }
    }
}

struct EmptyLibraryCard: View {
    var console: Console = .dreamcast
    let onAddFolder: () -> Void
    let onLinkCollection: () -> Void

    private var formats: String {
        switch console {
        case .dreamcast: return "CHD (recommandé), CDI, GDI (avec ses pistes), CUE, M3U, zip, 7z"
        case .ps1: return "CHD (recommandé), CUE + BIN, PBP, ISO, M3U, zip, 7z"
        case .ps2: return "ISO, CHD, CSO"
        case .snes: return "SFC, SMC, zip, 7z"
        case .megadrive: return "MD, GEN, SMD, BIN, et Master System / Game Gear (SMS, GG), zip, 7z"
        case .gba: return "GBA, et Game Boy / Game Boy Color (GB, GBC), zip, 7z"
        case .neogeo: return "zip FBNeo (mslug.zip, kof98.zip…) + le BIOS neogeo.zip"
        default: return "bientôt"
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            ConsoleEmblem(console: console, height: 40)
            Text("Ajoute tes jeux \(console.name)")
                .font(.headline)
            Text("Rétrova lit tes jeux là où ils sont (iCloud Drive, Sur mon iPhone, clé USB…) : rien n'est copié.\nFormats : \(formats).")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button(action: onAddFolder) {
                Label("Choisir mon dossier \(console.name)", systemImage: "folder.badge.plus")
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
            Button(action: onLinkCollection) {
                Label("Ou lier toute ma collection (toutes consoles)", systemImage: "link")
                    .font(.subheadline.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(26)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22))
    }
}

/// L'app « hôte » réelle du processus : Rétrova elle-même, ou LiveContainer quand Rétrova tourne dedans.
/// StikDebug a besoin de son identifiant pour nous ramener dans la bonne app après avoir activé le JIT.
enum HostApp {
    static var executableBundle: Bundle? {
        guard let image = _dyld_get_image_name(0) else { return nil }
        let appPath = (String(cString: image) as NSString).deletingLastPathComponent
        return Bundle(path: appPath)
    }

    static var isInsideLiveContainer: Bool {
        guard let host = executableBundle else { return false }
        return host.bundleURL.standardizedFileURL != Bundle.main.bundleURL.standardizedFileURL
    }

    static var bundleIdentifier: String {
        executableBundle?.bundleIdentifier ?? Bundle.main.bundleIdentifier ?? "com.kacembvs.retrova"
    }
}

/// Téléchargement iCloud / extraction en cours avant de lancer un jeu
struct PreparingOverlay: View {
    let state: GameLibrary.PreparingGame
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "icloud.and.arrow.down")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.accent)
                Text(state.title).font(.headline).multilineTextAlignment(.center)
                if let fraction = state.fraction {
                    ProgressView(value: fraction).tint(Theme.accent)
                } else {
                    ProgressView().tint(Theme.accent)
                }
                Text(state.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Annuler", role: .cancel, action: onCancel)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(24)
            .frame(maxWidth: 340)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22))
        }
    }
}
