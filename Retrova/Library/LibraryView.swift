import SwiftUI
import MachO
import UniformTypeIdentifiers

/// Affichage des jeux : liste de titres avec la jaquette à côté (façon ES-DE), ou grille de jaquettes
enum LibraryLayout: String { case list, grid }
/// Parcours : par dossiers (ton rangement) ou tous les jeux d'un coup
enum LibraryScope: String { case folders, all }

/// Navigation, fenêtres et lancement des jeux, partagés par l'accueil et les pages de consoles
@MainActor
final class AppRouter: ObservableObject {
    @Published var path: [Console] = []
    @Published var playing: Game?
    @Published var showSettings = false
    @Published var showSources = false
    @Published var showJITHelp = false
    @Published var showBIOSPicker = false
    @Published var showLinker = false
    @Published var importRequest: ImportRequest?
    @Published var jitEnabled = RetrovaIsJITEnabled()

    struct ImportRequest: Identifiable {
        let console: Console
        let folder: Bool
        var id: String { "\(console.rawValue)-\(folder)" }
    }

    var importerShown: Binding<Bool> {
        Binding(get: { self.importRequest != nil }, set: { if !$0 { self.importRequest = nil } })
    }

    /// Une fenêtre couvre l'écran : la manette ne pilote plus la bibliothèque
    var modalOpen: Bool {
        playing != nil || showSettings || showSources || showJITHelp || showBIOSPicker || showLinker || importRequest != nil
    }

    func launch(_ game: Game, library: GameLibrary) {
        if !game.missingTracks.isEmpty {
            library.lastImportMessage = "Il manque des pistes pour \(game.title) : \(game.missingTracks.joined(separator: ", ")).\n\nAjoute plutôt le dossier qui contient le .cue et ses .bin."
            return
        }
        jitEnabled = RetrovaIsJITEnabled()
        guard !game.console.needsJIT || jitEnabled else { enableJIT(); return }
        guard library.preparing == nil else { return }
        Task {
            // Source liée : téléchargement iCloud et extraction éventuels avant de lancer
            if let ready = await library.prepareForLaunch(game) { playing = ready }
        }
    }

    /// Demande à StikDebug d'activer le JIT sur CETTE instance de Rétrova (pid), avec universal.js,
    /// puis StikDebug nous ramène dans l'app.
    func enableJIT() {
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
            if !opened { self.showJITHelp = true }
        }
    }
}

/// Consoles affichées : seulement celles qui ont des jeux, chacune séparément
@MainActor
func consolesWithGames(_ library: GameLibrary) -> [Console] {
    Console.allCases.filter { !library.games(for: $0).isEmpty }
}

struct LibraryView: View {
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var gamepads: GamepadManager
    @StateObject private var router = AppRouter()

    var body: some View {
        NavigationStack(path: $router.path) {
            HomeView()
                .navigationDestination(for: Console.self) { console in
                    ConsoleView(console: console)
                }
        }
        .environmentObject(router)
        .fileImporter(isPresented: router.importerShown,
                      allowedContentTypes: router.importRequest?.folder == true ? [.folder] : [.item],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, let request = router.importRequest {
                library.importFiles(urls, console: request.console)
            }
        }
        .background {
            Color.clear.fileImporter(isPresented: $router.showLinker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first { library.link(url) }
            }
        }
        .background {
            Color.clear.fileImporter(isPresented: $router.showBIOSPicker, allowedContentTypes: [.folder, .item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { library.importBIOS(urls) }
            }
        }
        .overlay {
            if let preparing = library.preparing { PreparingOverlay(state: preparing) { library.cancelPreparation() } }
        }
        .sheet(isPresented: $router.showJITHelp) { JITHelpView() }
        .sheet(isPresented: $router.showSettings) { SettingsView().environmentObject(library) }
        .sheet(isPresented: $router.showSources) { NavigationStack { SourcesView() }.environmentObject(library) }
        .fullScreenCover(item: $router.playing) { game in
            EmulatorScreen(game: game)
                .environmentObject(gamepads)
                .environmentObject(library)
        }
        .alert(library.lastImportMessage ?? "", isPresented: Binding(
            get: { library.lastImportMessage != nil },
            set: { if !$0 { library.lastImportMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .onReceive(gamepads.commands) { command in
            // Message affiché : A ou B le ferme
            if library.lastImportMessage != nil, command == .confirm || command == .back {
                library.lastImportMessage = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            router.jitEnabled = RetrovaIsJITEnabled()
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Accueil : le carrousel des consoles

struct HomeView: View {
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var gamepads: GamepadManager
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var stats = GameStatsStore.shared
    @AppStorage("retrova.homeConsole") private var currentRaw = Console.dreamcast.rawValue
    @State private var forward = true
    @State private var drag: CGFloat = 0

    private var consoles: [Console] { consolesWithGames(library) }

    private var current: Console {
        let list = consoles
        return list.first { $0.rawValue == currentRaw } ?? list.first ?? .dreamcast
    }

    /// Derniers jeux lancés : lus dans les statistiques (quelques dizaines), pas dans les milliers de jeux
    private var recentGames: [Game] {
        stats.stats
            .compactMap { key, stat in stat.lastPlayed.map { (key, $0) } }
            .sorted { $0.1 > $1.1 }
            .lazy
            .compactMap { library.game(forKey: $0.0) }
            .prefix(12)
            .map { $0 }
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                ConsoleBackdrop(console: consoles.isEmpty ? nil : current)
                VStack(alignment: .leading, spacing: 12) {
                    topBar
                    if consoles.isEmpty {
                        Spacer()
                        if library.isScanning {
                            VStack(spacing: 12) {
                                ProgressView()
                                Text(library.progressText ?? "Analyse de tes dossiers…").font(.subheadline).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        } else {
                            WelcomeCard()
                        }
                        Spacer()
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 16) {
                                carousel(height: landscape ? max(220, geo.size.height * 0.58) : geo.size.height * 0.44)
                                pageDots
                                if let text = library.progressText {
                                    Text(text).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                                        .lineLimit(1).padding(.horizontal, 20)
                                }
                                if !recentGames.isEmpty {
                                    Text("Reprendre").font(.title3.weight(.bold)).padding(.horizontal, 20)
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(alignment: .top, spacing: 12) {
                                            ForEach(recentGames) { game in
                                                Button { router.launch(game, library: library) } label: {
                                                    GameCard(game: game, stat: stats.stat(game), showConsole: true)
                                                        .frame(width: 116)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                        .padding(.horizontal, 20)
                                    }
                                }
                            }
                            .padding(.bottom, 24)
                        }
                    }
                }
                .padding(.top, 8)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onReceive(gamepads.commands) { command in
            guard router.path.isEmpty, !router.modalOpen, library.lastImportMessage == nil else { return }
            let list = consoles
            guard list.contains(current) else {
                if command == .confirm, list.isEmpty { router.showLinker = true }
                return
            }
            switch command {
            case .left, .previousTab: step(-1)
            case .right, .nextTab: step(1)
            case .confirm, .down: router.path = [current]
            case .options: router.showSettings = true
            default: break
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Text("Rétrova")
                .font(.system(size: 30, weight: .heavy, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [Theme.accent, .pink], startPoint: .leading, endPoint: .trailing))
            if let pad = gamepads.connectedName {
                Label(pad, systemImage: "gamecontroller.fill")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .lineLimit(1)
            }
            Spacer()
            AddMenu(console: current)
            CircleButton(icon: "gearshape.fill") { router.showSettings = true }
        }
        .padding(.horizontal, 20)
    }

    /// Carrousel maison (le TabView « page » de SwiftUI se dessine de travers en tournant l'écran) :
    /// une seule carte à l'écran, glissée au doigt, aux flèches ou à la manette
    private func carousel(height: CGFloat) -> some View {
        ZStack {
            SystemCard(console: current, count: library.games(for: current).count)
                .id(current)
                .transition(.asymmetric(
                    insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                .offset(x: drag)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(height: height)
        .contentShape(Rectangle())
        .onTapGesture { router.path = [current] }
        .simultaneousGesture(
            DragGesture(minimumDistance: 15)
                .onChanged { value in
                    // Glissement horizontal seulement : le défilement vertical reste à la page
                    if abs(value.translation.width) > abs(value.translation.height) { drag = value.translation.width * 0.6 }
                }
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else {
                        withAnimation { drag = 0 }
                        return
                    }
                    let moved = value.translation.width + value.predictedEndTranslation.width * 0.3
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { drag = 0 }
                    if moved < -60 { step(1) } else if moved > 60 { step(-1) }
                }
        )
    }

    private func step(_ delta: Int) {
        let list = consoles
        guard let index = list.firstIndex(of: current), list.count > 1 else { return }
        forward = delta > 0
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
            currentRaw = list[(index + delta + list.count) % list.count].rawValue
        }
    }

    private var pageDots: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(consoles) { console in
                        Button {
                            let list = consoles
                            forward = (list.firstIndex(of: console) ?? 0) >= (list.firstIndex(of: current) ?? 0)
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { currentRaw = console.rawValue }
                        } label: {
                            Text(console.shortName)
                                .font(.caption.weight(console == current ? .bold : .medium))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(console == current ? Color.white.opacity(0.22) : Color.white.opacity(0.06), in: Capsule())
                                .foregroundStyle(console == current ? .white : .secondary)
                        }
                        .id(console.rawValue)
                    }
                }
                .padding(.horizontal, 20)
            }
            .onChange(of: currentRaw) { raw in withAnimation { proxy.scrollTo(raw, anchor: .center) } }
        }
    }
}

/// Grande carte d'une console dans le carrousel
struct SystemCard: View {
    let console: Console
    let count: Int

    var body: some View {
        RoundedRectangle(cornerRadius: 30)
            .fill(LinearGradient(colors: console.colors + [Color.black.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(alignment: .topTrailing) {
                Image(systemName: console.symbol)
                    .font(.system(size: 200, weight: .bold))
                    .foregroundStyle(.white.opacity(0.07))
                    .rotationEffect(.degrees(-14))
                    .offset(x: 40, y: -10)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 10) {
                    ConsoleEmblem(console: console, height: 52)
                    Text("\(console.maker) · \(console.year)")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.8))
                    HStack(spacing: 12) {
                        Label("\(count) jeu\(count > 1 ? "x" : "")", systemImage: "square.stack.fill")
                        if let core = console.core { Label(core.displayName, systemImage: "cpu") }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                }
                .padding(26)
            }
            .clipShape(RoundedRectangle(cornerRadius: 30))
            .overlay(RoundedRectangle(cornerRadius: 30).stroke(.white.opacity(0.12), lineWidth: 1))
            .shadow(color: console.colors[0].opacity(0.35), radius: 20, y: 8)
    }
}

/// Fond d'écran aux couleurs de la console
struct ConsoleBackdrop: View {
    let console: Console?

    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.03, blue: 0.06)
            if let console {
                RadialGradient(colors: [console.colors[0].opacity(0.45), .clear], center: .topLeading, startRadius: 10, endRadius: 600)
                RadialGradient(colors: [console.colors[1].opacity(0.35), .clear], center: .bottomTrailing, startRadius: 10, endRadius: 700)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.4), value: console)
    }
}

struct WelcomeCard: View {
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "sparkles.tv").font(.system(size: 54)).foregroundStyle(Theme.accent)
            Text("Bienvenue dans Rétrova").font(.title2.weight(.bold))
            Text("Indique où sont tes jeux (iCloud Drive, Sur mon iPhone, clé USB…). Rétrova reconnaît chaque console et lit les jeux là où ils sont, sans rien copier.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button { router.showLinker = true } label: {
                Label("Choisir mon dossier de jeux", systemImage: "folder.badge.plus")
                    .font(.headline)
                    .padding(.horizontal, 22).padding(.vertical, 12)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
            Button { router.showBIOSPicker = true } label: {
                Label("Ajouter mon dossier BIOS", systemImage: "cpu").font(.subheadline.weight(.semibold))
            }
        }
        .padding(28)
        .frame(maxWidth: 520)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28))
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }
}

struct CircleButton: View {
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.headline)
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
    }
}

/// Menu « + » : ajouter des jeux (sans copie), une collection, des BIOS, gérer les sources
struct AddMenu: View {
    let console: Console
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        Menu {
            Section("Sans copie : les jeux restent où ils sont") {
                Button { router.showLinker = true } label: {
                    Label("Ma collection (toutes consoles)", systemImage: "link.badge.plus")
                }
                Menu {
                    ForEach(Console.allCases.filter { $0.available }) { console in
                        Button(console.name) { router.importRequest = .init(console: console, folder: true) }
                    }
                } label: {
                    Label("Un dossier pour une console…", systemImage: "folder.badge.plus")
                }
            }
            Button { router.showBIOSPicker = true } label: {
                Label("Mon dossier BIOS (tri automatique)", systemImage: "cpu")
            }
            Button { router.showSources = true } label: {
                Label("Mes sources de jeux", systemImage: "externaldrive.connected.to.line.below")
            }
        } label: {
            Image(systemName: "plus")
                .font(.headline.weight(.bold))
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
        }
    }
}

// MARK: - Page d'une console (liste de jeux façon ES-DE)

struct ConsoleView: View {
    let console: Console
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var gamepads: GamepadManager
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var stats = GameStatsStore.shared
    @AppStorage("retrova.layout2") private var layoutRaw = LibraryLayout.list.rawValue
    @AppStorage("retrova.scope") private var scopeRaw = LibraryScope.folders.rawValue
    @State private var folder: String?
    @State private var focus = 0
    @State private var search = ""
    @State private var searching = false
    @State private var gridColumns = 3

    private var layout: LibraryLayout { LibraryLayout(rawValue: layoutRaw) ?? .list }
    private var scope: LibraryScope { LibraryScope(rawValue: scopeRaw) ?? .folders }

    /// Une entrée de la liste : un dossier ou un jeu
    enum Entry: Identifiable {
        case folder(FolderNode), game(Game)
        var id: String {
            switch self {
            case .folder(let node): return "d:" + node.path
            case .game(let game): return "g:" + game.id
            }
        }
    }

    private var allGames: [Game] { library.games(for: console) }
    private var uniqueGames: [Game] { library.uniqueGames(for: console) }

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    private var entries: [Entry] {
        if !query.isEmpty {
            return uniqueGames.filter { $0.title.localizedCaseInsensitiveContains(query) }.map(Entry.game)
        }
        if scope == .all { return uniqueGames.map(Entry.game) }
        let listing = library.listing(for: console, folder: folder)
        return listing.folders.map(Entry.folder) + listing.games.map(Entry.game)
    }

    private func focusedGame(in list: [Entry]) -> Game? {
        guard !list.isEmpty else { return nil }
        if case .game(let game) = list[min(focus, list.count - 1)] { return game }
        return nil
    }

    var body: some View {
        let list = entries
        return GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                ConsoleBackdrop(console: console)
                VStack(spacing: 0) {
                    header
                    if allGames.isEmpty {
                        Spacer()
                        EmptyConsoleCard(console: console)
                        Spacer()
                    } else if list.isEmpty {
                        Spacer()
                        Text("Aucun jeu ne correspond").foregroundStyle(.secondary).frame(maxWidth: .infinity)
                        Spacer()
                    } else if layout == .list {
                        if landscape {
                            HStack(spacing: 0) {
                                gameList(list).frame(width: geo.size.width * 0.5)
                                DetailPanel(game: focusedGame(in: list), console: console, landscape: true) { router.launch($0, library: library) }
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        } else {
                            DetailPanel(game: focusedGame(in: list), console: console, landscape: false) { router.launch($0, library: library) }
                                .frame(height: min(230, geo.size.height * 0.3))
                                .clipped()
                            Divider().overlay(Color.white.opacity(0.08))
                            gameList(list)
                        }
                    } else {
                        gameGrid(list, width: geo.size.width)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: folder) { _ in focus = 0 }
        .onChange(of: scopeRaw) { _ in focus = 0 }
        .onChange(of: search) { _ in focus = 0 }
        .onReceive(gamepads.commands) { handle($0) }
    }

    // MARK: En-tête

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                CircleButton(icon: "chevron.left") { goBack() }
                ConsoleEmblem(console: console, height: 28)
                Spacer()
                CircleButton(icon: "magnifyingglass") { withAnimation { searching.toggle(); if !searching { search = "" } } }
                CircleButton(icon: layout == .list ? "square.grid.2x2.fill" : "list.bullet") { toggleLayout() }
                Menu {
                    Picker("Affichage", selection: $scopeRaw) {
                        Label("Par dossiers", systemImage: "folder").tag(LibraryScope.folders.rawValue)
                        Label("Tous les jeux (A→Z)", systemImage: "textformat").tag(LibraryScope.all.rawValue)
                    }
                    Divider()
                    Button { router.importRequest = .init(console: console, folder: true) } label: {
                        Label("Ajouter un dossier de jeux", systemImage: "folder.badge.plus")
                    }
                    Button { library.refresh() } label: {
                        Label("Relire mes dossiers", systemImage: "arrow.clockwise")
                    }
                    Button { router.showSettings = true } label: { Label("Réglages", systemImage: "gearshape") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.headline)
                        .frame(width: 42, height: 42)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
            HStack(spacing: 8) {
                StatusChips(console: console)
                Spacer()
                if library.isScanning || library.isImporting { ProgressView().scaleEffect(0.8) }
                Text("\(uniqueGames.count) jeux").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            if searching {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Rechercher un jeu \(console.name)", text: $search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    }
                }
                .padding(10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            if scope == .folders && query.isEmpty, let folder {
                breadcrumb(folder)
            }
            if let text = library.progressText {
                Text(text).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private func breadcrumb(_ path: String) -> some View {
        let trail = FolderNode.trail(to: path, games: allGames, internalName: "Dans Rétrova")
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button { folder = nil } label: { Image(systemName: "house.fill") }
                ForEach(trail, id: \.path) { node in
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                    Button { folder = node.path } label: {
                        Text(node.displayName).fontWeight(node.path == path ? .bold : .regular)
                    }
                    .foregroundStyle(node.path == path ? .white : Theme.accent)
                }
            }
            .font(.subheadline)
        }
    }

    // MARK: Liste et grille

    private func gameList(_ list: [Entry]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                        row(entry, focused: index == focus)
                            .id(entry.id)
                            .onTapGesture { tap(index: index, entry: entry) }
                            .contextMenu { menu(entry) }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 30)
            }
            .onChange(of: focus) { value in
                guard value < list.count else { return }
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(list[value].id, anchor: .center) }
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: Entry, focused: Bool) -> some View {
        switch entry {
        case .folder(let node):
            HStack(spacing: 12) {
                Image(systemName: "folder.fill")
                    .font(.title3)
                    .foregroundStyle(LinearGradient(colors: console.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 42, height: 42)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.displayName).font(.subheadline.weight(focused ? .bold : .semibold)).foregroundStyle(.white).lineLimit(1)
                    Text("\(node.gameCount) jeu\(node.gameCount > 1 ? "x" : "")").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(focused ? Theme.accent.opacity(0.22) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(focused ? Theme.accent.opacity(0.8) : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        case .game(let game):
            GameRow(game: game, stat: stats.stat(game), selected: focused)
        }
    }

    private func gameGrid(_ list: [Entry], width: CGFloat) -> some View {
        let columns = max(2, Int((width - 24) / 150))
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columns), alignment: .leading, spacing: 18) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                        Group {
                            switch entry {
                            case .folder(let node):
                                FolderTile(node: node, console: console)
                            case .game(let game):
                                GameCard(game: game, stat: stats.stat(game))
                            }
                        }
                        .padding(4)
                        .background(index == focus ? Theme.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(index == focus ? Theme.accent : .clear, lineWidth: 2))
                        .id(entry.id)
                        .onTapGesture { focus = index; activate(entry) }
                        .contextMenu { menu(entry) }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 30)
            }
            .onAppear { gridColumns = columns }
            .onChange(of: columns) { gridColumns = $0 }
            .onChange(of: focus) { value in
                guard value < list.count else { return }
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(list[value].id, anchor: .center) }
            }
        }
    }

    @ViewBuilder
    private func menu(_ entry: Entry) -> some View {
        switch entry {
        case .folder(let node):
            Button { library.setHidden(true, folder: URL(fileURLWithPath: node.path)) } label: {
                Label("Masquer ce dossier", systemImage: "eye.slash")
            }
        case .game(let game):
            Button { router.launch(game, library: library) } label: { Label("Jouer", systemImage: "play.fill") }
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
    }

    // MARK: Actions

    private func tap(index: Int, entry: Entry) {
        // Liste : un toucher choisit, un second lance (comme sur une console) ; un dossier s'ouvre tout de suite
        if case .folder = entry { activate(entry); return }
        if focus == index { activate(entry) } else { withAnimation(.easeOut(duration: 0.12)) { focus = index } }
    }

    private func activate(_ entry: Entry) {
        switch entry {
        case .folder(let node): withAnimation(.easeOut(duration: 0.18)) { folder = node.path }
        case .game(let game): router.launch(game, library: library)
        }
    }

    private func toggleLayout() {
        withAnimation { layoutRaw = layout == .list ? LibraryLayout.grid.rawValue : LibraryLayout.list.rawValue }
    }

    private func goBack() {
        if searching {
            searching = false
            search = ""
        } else if scope == .folders, let current = folder {
            let parent = library.parentFolder(of: current, console: console)
            withAnimation(.easeOut(duration: 0.18)) { folder = parent }
        } else {
            router.path.removeAll()
        }
    }

    private func handle(_ command: NavCommand) {
        guard router.path.last == console, !router.modalOpen, library.lastImportMessage == nil else { return }
        let list = entries
        let last = max(list.count - 1, 0)
        let step = layout == .grid ? gridColumns : 1
        switch command {
        case .up: focus = max(0, focus - step)
        case .down: focus = min(last, focus + step)
        case .left: focus = layout == .grid ? max(0, focus - 1) : max(0, focus - 10)
        case .right: focus = layout == .grid ? min(last, focus + 1) : min(last, focus + 10)
        case .confirm: if focus < list.count { activate(list[focus]) }
        case .back: goBack()
        case .previousTab, .nextTab: switchConsole(forward: command == .nextTab)
        case .alternate: toggleLayout()
        case .options: router.showSettings = true
        }
    }

    private func switchConsole(forward: Bool) {
        let list = consolesWithGames(library)
        guard let index = list.firstIndex(of: console), list.count > 1 else { return }
        let next = list[(index + (forward ? 1 : -1) + list.count) % list.count]
        UserDefaults.standard.set(next.rawValue, forKey: "retrova.homeConsole")
        router.path = [next]
    }
}

/// BIOS / JIT de la console, en petites pastilles
struct StatusChips: View {
    let console: Console
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var router: AppRouter
    /// Vérifié une fois (accès disque), pas à chaque rafraîchissement de l'écran
    @State private var biosOK: Bool?

    var body: some View {
        chips
            .task(id: library.ps1BIOS.joined() + "\(library.hasBIOS)") {
                biosOK = !Storage.biosFiles(for: console).isEmpty
            }
    }

    private var chips: some View {
        HStack(spacing: 6) {
            if console.needsJIT {
                chip(router.jitEnabled ? "JIT actif" : "Activer le JIT",
                     icon: router.jitEnabled ? "bolt.fill" : "bolt.slash.fill",
                     color: router.jitEnabled ? .green : .orange) {
                    if router.jitEnabled { router.showJITHelp = true } else { router.enableJIT() }
                }
            }
            if !Storage.needsNoBIOS(console), let biosOK {
                chip(biosOK ? "BIOS OK" : "BIOS manquant",
                     icon: biosOK ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                     color: biosOK ? .green : .orange) { router.showBIOSPicker = true }
            }
            if let core = console.core {
                Text(core.displayName)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.white.opacity(0.08), in: Capsule())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func chip(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(color.opacity(0.18), in: Capsule())
                .foregroundStyle(color)
        }
        .buttonStyle(.plain)
    }
}

struct EmptyConsoleCard: View {
    let console: Console
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        VStack(spacing: 14) {
            ConsoleEmblem(console: console, height: 40)
            Text("Aucun jeu \(console.name) pour l'instant").font(.headline)
            Text("Choisis le dossier où sont tes jeux : Rétrova les lit là où ils sont, sans copie.")
                .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button { router.importRequest = .init(console: console, folder: true) } label: {
                Label("Choisir mon dossier \(console.name)", systemImage: "folder.badge.plus")
                    .font(.headline)
                    .padding(.horizontal, 22).padding(.vertical, 11)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
        }
        .padding(26)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
        .padding(20)
    }
}

// MARK: - Jaquettes

/// Jaquette entière (jamais rognée ni débordante), posée sur un fond flou de la même image.
/// Le fond flou est en overlay d'un Color.clear : il ne peut pas agrandir la mise en page.
struct Artwork: View {
    let game: Game
    var cornerRadius: CGFloat = 14
    var size: CoverLoader.Size = .large
    @State private var cover: UIImage?

    var body: some View {
        LinearGradient(colors: game.console.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                if let cover {
                    Color.clear
                        .overlay { Image(uiImage: cover).resizable().scaledToFill().blur(radius: 18).opacity(0.5) }
                        .clipped()
                    Image(uiImage: cover).resizable().scaledToFit()
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: game.console.symbol).font(.system(size: 30)).foregroundStyle(.white.opacity(0.35))
                        Text(game.title).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                            .foregroundStyle(.white.opacity(0.75)).padding(.horizontal, 8).lineLimit(3)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .task(id: game.key) { cover = await CoverLoader.shared.cover(for: game, size: size) }
    }
}

struct GameCard: View {
    let game: Game
    var stat = GameStat()
    var showConsole = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(0.78, contentMode: .fit)
                .overlay { Artwork(game: game, size: .medium) }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 4) {
                        if showConsole {
                            Text(game.console.shortName).font(.caption2.weight(.bold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.black.opacity(0.6), in: Capsule())
                        }
                        if !game.missingTracks.isEmpty {
                            Text("PISTES").font(.caption2.weight(.bold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.orange, in: Capsule())
                        }
                        if game.inCloud {
                            Image(systemName: "icloud").font(.caption2.weight(.bold))
                                .padding(4).background(Color.black.opacity(0.6), in: Circle())
                        }
                        if stat.favorite {
                            Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                                .padding(4).background(Color.black.opacity(0.6), in: Circle())
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(6)
                }
            Text(game.title)
                .font(.caption.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

struct FolderTile: View {
    let node: FolderNode
    let console: Console

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(0.78, contentMode: .fit)
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(LinearGradient(colors: console.colors.map { $0.opacity(0.55) }, startPoint: .topLeading, endPoint: .bottomTrailing))
                    VStack(spacing: 6) {
                        Image(systemName: "folder.fill").font(.system(size: 38)).foregroundStyle(.white.opacity(0.9))
                        Text("\(node.gameCount) jeu\(node.gameCount > 1 ? "x" : "")").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                    }
                }
            Text(node.displayName).font(.caption.weight(.semibold)).lineLimit(2, reservesSpace: true).foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

/// Jeu choisi : grande jaquette, informations, bouton Jouer
struct DetailPanel: View {
    let game: Game?
    let console: Console
    let landscape: Bool
    let onPlay: (Game) -> Void
    @ObservedObject private var stats = GameStatsStore.shared

    var body: some View {
        if let game {
            let stat = stats.stat(game)
            Group {
                if landscape {
                    VStack(spacing: 14) {
                        Color.clear
                            .aspectRatio(0.8, contentMode: .fit)
                            .overlay { Artwork(game: game, cornerRadius: 20) }
                            .shadow(color: game.console.colors[0].opacity(0.5), radius: 24, y: 10)
                            .frame(maxHeight: .infinity)
                        VStack(spacing: 6) { info(game, stat: stat) }.multilineTextAlignment(.center)
                        playButton(game)
                    }
                    .padding(20)
                } else {
                    HStack(alignment: .center, spacing: 16) {
                        Color.clear
                            .aspectRatio(0.8, contentMode: .fit)
                            .overlay { Artwork(game: game, cornerRadius: 14) }
                            .shadow(color: game.console.colors[0].opacity(0.5), radius: 16, y: 6)
                        VStack(alignment: .leading, spacing: 8) {
                            info(game, stat: stat)
                            playButton(game)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .id(game.id)
            .transition(.opacity)
        } else {
            VStack(spacing: 10) {
                ConsoleEmblem(console: console, height: 34)
                Text("Choisis un dossier ou un jeu").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func info(_ game: Game, stat: GameStat) -> some View {
        Text(game.title)
            .font(landscape ? .title2.weight(.bold) : .headline)
            .foregroundStyle(.white)
            .lineLimit(3)
        VStack(alignment: landscape ? .center : .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(game.format).font(.caption.weight(.bold))
                if game.size > 0 { Text(ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file)).font(.caption) }
                if game.inCloud { Label("iCloud", systemImage: "icloud").font(.caption) }
                if stat.favorite { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption) }
            }
            if stat.lastPlayed != nil {
                Text("Joué \(GameStatsStore.format(stat.playSeconds))").font(.caption)
            }
        }
        .foregroundStyle(.secondary)
    }

    private func playButton(_ game: Game) -> some View {
        Button { onPlay(game) } label: {
            Label(game.inCloud ? "Télécharger et jouer" : "Jouer", systemImage: "play.fill")
                .font(.subheadline.weight(.bold))
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Theme.accent, in: Capsule())
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Divers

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
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
        }
    }
}
