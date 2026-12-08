import SwiftUI

/// Collections automatiques façon ES-DE (thème Linear) : favoris, derniers jeux lancés, tous les jeux.
/// Elles prennent place sur l'accueil Linear avant les consoles.
enum GameCollection: String, CaseIterable, Hashable, Identifiable {
    case favorites, lastplayed, all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .favorites: return "Favoris"
        case .lastplayed: return "Derniers joués"
        case .all: return "Tous les jeux"
        }
    }

    /// Descriptions reprises des fiches du thème Linear (traduction française d'ES-DE)
    var summary: String {
        switch self {
        case .favorites: return "Affichez et jouez à vos jeux préférés dans l'ensemble de la bibliothèque."
        case .lastplayed: return "Affichez vos jeux récents dans l'ensemble de la bibliothèque."
        case .all: return "Visualisez et jouez à tous les jeux de votre bibliothèque."
        }
    }

    var symbol: String {
        switch self {
        case .favorites: return "star"
        case .lastplayed: return "clock.arrow.circlepath"
        case .all: return "square.grid.2x2"
        }
    }

    /// Nombre de jeux de « Derniers joués »
    static let lastPlayedLimit = 50

    @MainActor
    func games(library: GameLibrary, stats: GameStatsStore = .shared) -> [Game] {
        switch self {
        case .favorites:
            return stats.stats.filter { $0.value.favorite }.keys
                .compactMap { library.game(forKey: $0) }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .lastplayed:
            return stats.stats
                .compactMap { key, stat in stat.lastPlayed.map { (key, $0) } }
                .sorted { $0.1 > $1.1 }
                .prefix(Self.lastPlayedLimit)
                .compactMap { library.game(forKey: $0.0) }
        case .all:
            return library.games.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    /// Dossier du thème Linear (licence MIT), sans son texte anglais : le nom est écrit dessous en français
    var image: UIImage? { Self.images[self] ?? nil }

    private static let images: [GameCollection: UIImage?] = {
        var result: [GameCollection: UIImage?] = [:]
        for kind in GameCollection.allCases {
            let url = Bundle.main.resourceURL?.appendingPathComponent("assets/systemart-esde/collection-\(kind.rawValue).png")
            result[kind] = url.flatMap { UIImage(contentsOfFile: $0.path) }
        }
        return result
    }()
}

/// Case du carrousel de l'accueil Linear : une collection ou une console
enum HomeSlot: Hashable, Identifiable {
    case collection(GameCollection)
    case console(Console)

    var id: String {
        switch self {
        case .collection(let kind): return "collection." + kind.rawValue
        case .console(let console): return console.rawValue
        }
    }

    var console: Console? { if case .console(let console) = self { return console } else { return nil } }
    var collection: GameCollection? { if case .collection(let kind) = self { return kind } else { return nil } }
}

/// Liste des jeux d'une collection : focus, manette, favoris
@MainActor
final class CollectionListModel: ObservableObject {
    let kind: GameCollection
    @Published private(set) var games: [Game] = []
    @Published private(set) var focus = 0
    private let library: GameLibrary
    weak var router: AppRouter?

    init(kind: GameCollection, library: GameLibrary, router: AppRouter) {
        self.kind = kind
        self.library = library
        self.router = router
        reload()
    }

    func reload() {
        games = kind.games(library: library)
        focus = min(focus, max(0, games.count - 1))
    }

    var focusedGame: Game? { focus < games.count ? games[focus] : nil }

    func setFocus(_ index: Int) {
        guard index != focus, index >= 0, index < games.count else { return }
        focus = index
        FocusFeedback.shared.moved()
    }

    func tap(_ index: Int) {
        if index == focus { activate() } else { setFocus(index) }
    }

    func activate() {
        guard let game = focusedGame else { return }
        FocusFeedback.shared.confirmed()
        router?.launch(game)
    }

    func toggleFavorite(_ game: Game) {
        GameStatsStore.shared.toggleFavorite(game)
        FocusFeedback.shared.moved()
        // Dans « Favoris », le jeu retiré quitte la liste
        if kind == .favorites { reload() } else { objectWillChange.send() }
    }

    func handle(_ command: NavCommand) {
        switch command {
        case .up: setFocus(focus - 1)
        case .down: setFocus(focus + 1)
        case .left: setFocus(max(0, focus - 10))
        case .right: setFocus(min(games.count - 1, focus + 10))
        case .confirm: activate()
        case .back: router?.closeCollection()
        case .secondary: if let game = focusedGame { toggleFavorite(game) }
        case .options: router?.openMenu()
        case .firstItem: if !games.isEmpty { setFocus(0) }
        case .lastItem: if !games.isEmpty { setFocus(games.count - 1) }
        case .previousTab, .nextTab, .alternate, .search: break
        }
    }
}
