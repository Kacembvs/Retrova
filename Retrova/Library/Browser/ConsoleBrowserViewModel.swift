import SwiftUI

/// Affichage des jeux : liste de titres avec la jaquette à côté (façon ES-DE), ou grille de jaquettes
enum LibraryLayout: String { case list, grid }
/// Parcours : par dossiers (ton rangement) ou tous les jeux d'un coup
enum LibraryScope: String { case folders, all }

/// Page d'une console : ce qui est listé, l'élément ciblé et les actions.
/// La vue ne fait qu'afficher ; toute la logique (dossiers, recherche, focus, manette) est ici.
@MainActor
final class ConsoleBrowserViewModel: ObservableObject {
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

    let console: Console
    let library: GameLibrary
    weak var router: AppRouter?
    private let stats = GameStatsStore.shared

    @Published private(set) var folder: String?
    @Published private(set) var focus = 0
    @Published var search = "" { didSet { if search != oldValue { focus = 0 } } }
    @Published var searching = false
    /// Visionneuse des médias du jeu (bouton Y avec le thème Linear, ou appui long sur l'image)
    @Published var mediaViewer: Game?
    @Published var mediaViewerIndex = 0
    /// Clavier à l'écran ouvert (recherche à la manette)
    @Published private(set) var keyboardOpen = false
    @Published private(set) var keyboard = ControllerKeyboard()
    /// Colonnes de la grille, données par la vue selon la largeur de l'écran
    var gridColumns = 3

    @Published var layout: LibraryLayout {
        didSet { UserDefaults.standard.set(layout.rawValue, forKey: InterfacePreference.layout) }
    }
    @Published var scope: LibraryScope {
        didSet {
            UserDefaults.standard.set(scope.rawValue, forKey: InterfacePreference.scope)
            focus = 0
        }
    }

    /// Focus mémorisé par dossier : en revenant d'un dossier, on retrouve l'élément d'où l'on vient
    private var focusByFolder: [String: Int] = [:]

    // MARK: Sélection multiple (compression CHD / RVZ de plusieurs jeux)

    @Published private(set) var selecting = false
    @Published private(set) var selection: Set<String> = []
    /// Jeux en attente de confirmation avant conversion (remplacement des originaux)
    @Published var pendingConversion: [Game]?
    /// Jeu à supprimer, en attente de confirmation
    @Published var pendingDeletion: Game?

    func confirmDeletion() {
        guard let game = pendingDeletion else { return }
        pendingDeletion = nil
        library.delete(game)
    }

    init(console: Console, library: GameLibrary) {
        self.console = console
        self.library = library
        layout = LibraryLayout(rawValue: UserDefaults.standard.string(forKey: InterfacePreference.layout) ?? "") ?? .list
        scope = LibraryScope(rawValue: UserDefaults.standard.string(forKey: InterfacePreference.scope) ?? "") ?? .folders
    }

    // MARK: Données

    var allGames: [Game] { library.games(for: console) }
    var uniqueGames: [Game] { library.uniqueGames(for: console) }
    var query: String { search.trimmingCharacters(in: .whitespaces) }
    var showsBreadcrumb: Bool { scope == .folders && query.isEmpty && folder != nil }

    var entries: [Entry] {
        if !query.isEmpty {
            return uniqueGames.filter { $0.title.localizedCaseInsensitiveContains(query) }.map(Entry.game)
        }
        if scope == .all { return uniqueGames.map(Entry.game) }
        let listing = library.listing(for: console, folder: folder)
        return listing.folders.map(Entry.folder) + listing.games.map(Entry.game)
    }

    func focusedGame(in list: [Entry]) -> Game? {
        guard !list.isEmpty, case .game(let game) = list[min(focus, list.count - 1)] else { return nil }
        return game
    }

    var trail: [FolderNode] {
        guard let folder else { return [] }
        return FolderNode.trail(to: folder, games: allGames, internalName: "Dans Rétrova")
    }

    func isFavorite(_ game: Game) -> Bool { stats.stat(game).favorite }

    /// Jeu compressible sur place (lu dans un dossier lié, image de disque convertible en CHD ou RVZ)
    static func isConvertible(_ game: Game) -> Bool { GameLibrary.isCompressible(game) }

    /// Coche affichée sur un jeu : nil hors du mode sélection
    func checkState(_ game: Game) -> Bool? { selecting ? selection.contains(game.id) : nil }

    var selectedGames: [Game] { uniqueGames.filter { selection.contains($0.id) } }

    /// Jeux convertibles du dossier ouvert (sous-dossiers compris), ou de toute la console à la racine
    var convertibleInScope: [Game] {
        let prefix = folder.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        return allGames.filter { game in
            Self.isConvertible(game) && (prefix.map { game.url.standardizedFileURL.path.hasPrefix($0) } ?? true)
        }
    }

    // MARK: Actions

    func setFocus(_ index: Int) {
        guard index != focus else { return }
        focus = index
        FocusFeedback.shared.moved()
    }

    /// Toucher : un premier toucher choisit, un second lance (comme sur une console) ; un dossier s'ouvre tout de suite
    func tap(_ index: Int, in list: [Entry]) {
        guard index < list.count else { return }
        if selecting, case .game(let game) = list[index] { focus = index; toggleSelected(game); return }
        if case .folder = list[index] { focus = index; activate(list[index]); return }
        if focus == index { activate(list[index]) } else { setFocus(index) }
    }

    func activate(_ entry: Entry) {
        switch entry {
        case .folder(let node): enter(node.path)
        case .game(let game): router?.launch(game)
        }
    }

    func enter(_ path: String?) {
        focusByFolder[folder ?? ""] = focus
        folder = path
        focus = focusByFolder[path ?? ""] ?? 0
        FocusFeedback.shared.confirmed()
    }

    func toggleLayout() { layout = layout == .list ? .grid : .list }

    func toggleSearch() {
        searching.toggle()
        if !searching { search = ""; keyboardOpen = false }
    }

    // MARK: Recherche au clavier manette

    /// Ouvre la recherche avec le clavier à l'écran (Select à la manette)
    func openKeyboard() {
        searching = true
        keyboardOpen = true
        FocusFeedback.shared.confirmed()
    }

    /// Valide la saisie : le clavier se range, la liste filtrée reste et se parcourt à la manette
    func closeKeyboard() {
        keyboardOpen = false
        if query.isEmpty { toggleSearch() }
        FocusFeedback.shared.confirmed()
    }

    /// Touche choisie au doigt sur le clavier à l'écran
    func tapKey(row: Int, column: Int) {
        keyboard.focus(row, column)
        press(keyboard.key)
    }

    private func press(_ key: ControllerKeyboard.Key) {
        switch key {
        case .char(let c): search += c
        case .space: if !search.isEmpty, !search.hasSuffix(" ") { search += " " }
        case .delete: if !search.isEmpty { search.removeLast() }
        case .done: closeKeyboard(); return
        }
        FocusFeedback.shared.moved()
    }

    private func handleKeyboard(_ command: NavCommand) {
        if keyboard.move(command) { FocusFeedback.shared.moved(); return }
        switch command {
        case .confirm: press(keyboard.key)
        case .back:
            // B efface la dernière lettre ; sur une recherche vide, il ferme la recherche
            if search.isEmpty { keyboardOpen = false; toggleSearch() } else { press(.delete) }
        case .secondary: press(.space)
        case .alternate: search = ""; FocusFeedback.shared.moved()
        case .options, .search: closeKeyboard()
        default: break
        }
    }

    // MARK: Actions de sélection

    func startSelecting() {
        selecting = true
        selection = []
        FocusFeedback.shared.confirmed()
    }

    func stopSelecting() {
        selecting = false
        selection = []
    }

    func toggleSelected(_ game: Game) {
        guard Self.isConvertible(game) else { return }
        if selection.contains(game.id) { selection.remove(game.id) } else { selection.insert(game.id) }
        FocusFeedback.shared.moved()
    }

    /// Coche tous les jeux convertibles affichés (ou les décoche s'ils le sont déjà tous)
    func toggleAllVisible() {
        let visible = entries.compactMap { entry -> String? in
            if case .game(let game) = entry, Self.isConvertible(game) { return game.id }
            return nil
        }
        if Set(visible).isSubset(of: selection) { selection.subtract(visible) } else { selection.formUnion(visible) }
    }

    /// Demande la confirmation avant de convertir (les originaux seront remplacés)
    func requestConversion(_ games: [Game]) {
        guard !games.isEmpty else {
            library.lastImportMessage = "Aucun jeu à convertir ici (formats convertis : .cdi, .gdi, .cue, .iso, dans tes dossiers liés)."
            return
        }
        pendingConversion = games
    }

    func confirmConversion() {
        guard let games = pendingConversion else { return }
        pendingConversion = nil
        stopSelecting()
        library.compressLinked(games)
    }

    /// Retour : ferme la sélection ou la recherche, remonte d'un dossier, ou revient à l'accueil
    func goBack() {
        if selecting {
            stopSelecting()
        } else if searching {
            toggleSearch()
        } else if scope == .folders, let current = folder {
            // On revient sur le dossier d'où l'on sort
            let parent = library.parentFolder(of: current, console: console)
            focusByFolder[current] = focus
            folder = parent
            let list = entries
            focus = list.firstIndex { if case .folder(let node) = $0 { return node.path == current } else { return false } }
                ?? focusByFolder[parent ?? ""] ?? 0
        } else {
            router?.goHome()
        }
    }

    /// Ouvre la visionneuse sur le jeu choisi, s'il a au moins un média
    func openMediaViewer() {
        guard let game = focusedGame(in: entries), !GameMediaSettings.viewerItems(for: game).isEmpty else { return }
        mediaViewerIndex = 0
        mediaViewer = game
    }

    func toggleFavorite(_ game: Game) {
        stats.toggleFavorite(game)
        FocusFeedback.shared.confirmed()
        objectWillChange.send()
    }

    /// L1 / R1 : console précédente ou suivante, sans repasser par l'accueil
    func switchConsole(forward: Bool) {
        let list = library.consolesWithGames
        guard let index = list.firstIndex(of: console), list.count > 1 else { return }
        let next = list[(index + (forward ? 1 : -1) + list.count) % list.count]
        router?.home.remember(next)
        router?.open(next)
    }

    func handle(_ command: NavCommand) {
        if keyboardOpen { handleKeyboard(command); return }
        if let game = mediaViewer {
            let count = GameMediaSettings.viewerItems(for: game).count
            switch command {
            case .left, .up, .previousTab: if mediaViewerIndex > 0 { mediaViewerIndex -= 1 }
            case .right, .down, .nextTab: if mediaViewerIndex < count - 1 { mediaViewerIndex += 1 }
            case .back, .alternate, .confirm, .options: mediaViewer = nil
            default: break
            }
            return
        }
        let list = entries
        let grid = FocusGrid(count: list.count, columns: layout == .grid ? gridColumns : 1)
        if let target = grid.move(from: focus, command) {
            setFocus(target)
            return
        }
        switch command {
        case .confirm:
            guard focus < list.count else { return }
            if selecting, case .game(let game) = list[focus] { toggleSelected(game) } else { activate(list[focus]) }
        case .back: goBack()
        case .previousTab, .nextTab: switchConsole(forward: command == .nextTab)
        case .alternate: if DS.Theme.isLinear { openMediaViewer() } else { toggleLayout() }
        case .secondary: if let game = focusedGame(in: list) { toggleFavorite(game) }
        case .options: router?.openMenu()
        case .search: openKeyboard()
        case .firstItem: if !list.isEmpty { setFocus(0) }
        case .lastItem: if !list.isEmpty { setFocus(list.count - 1) }
        case .up, .down, .left, .right: break
        }
    }
}
