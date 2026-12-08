import SwiftUI

/// Accueil : carrousel des consoles et rangée « Reprendre »
@MainActor
final class HomeViewModel: ObservableObject {
    /// Console au centre du carrousel (mémorisée d'une session à l'autre)
    @Published private(set) var currentRaw: String {
        didSet { UserDefaults.standard.set(currentRaw, forKey: InterfacePreference.homeConsole) }
    }
    /// Sens du dernier déplacement (pour l'animation d'entrée de la carte)
    @Published private(set) var movingForward = true

    /// Zone ciblée à la manette : le carrousel des consoles, ou la rangée « Reprendre ».
    /// Les directions ne font que déplacer la sélection ; seul A ouvre ou lance.
    enum Zone: Equatable { case carousel, recent }
    @Published private(set) var zone: Zone = .carousel
    @Published private(set) var recentFocus = 0
    /// Rangée « Reprendre » proposée à la manette (accueil classique) ; le thème Linear n'en a pas
    var recentEnabled = true
    /// Collections (Favoris, Derniers joués, Tous les jeux) sur le carrousel : thème Linear
    @Published var collectionsEnabled = false
    /// Thème ES-DE : disposition de son élément principal (carrousel vertical ou liste : haut / bas ; grille :
    /// colonnes) pour que la manette se déplace comme à l'écran
    struct ThemeNavigation { var vertical: Bool; var columns: Int }
    var themeNavigation: ThemeNavigation?

    /// Nombre de jeux de la rangée « Reprendre »
    static let recentLimit = 12

    let library: GameLibrary
    private let stats = GameStatsStore.shared
    weak var router: AppRouter?

    init(library: GameLibrary) {
        self.library = library
        currentRaw = UserDefaults.standard.string(forKey: InterfacePreference.homeConsole) ?? Console.dreamcast.rawValue
    }

    var consoles: [Console] { library.consolesWithGames }

    var current: Console {
        let list = consoles
        return list.first { $0.rawValue == currentRaw } ?? list.first ?? .dreamcast
    }

    /// Collections affichées : seulement celles qui ont des jeux
    var collections: [GameCollection] {
        guard collectionsEnabled, !library.games.isEmpty else { return [] }
        return GameCollection.allCases.filter { kind in
            switch kind {
            case .all: return true
            case .favorites: return stats.stats.values.contains { $0.favorite }
            case .lastplayed: return stats.stats.values.contains { $0.lastPlayed != nil }
            }
        }
    }

    /// Cases du carrousel : collections d'abord (comme ES-DE), puis les consoles
    var slots: [HomeSlot] { collections.map(HomeSlot.collection) + consoles.map(HomeSlot.console) }

    var currentSlot: HomeSlot {
        let list = slots
        return list.first { $0.id == currentRaw } ?? .console(current)
    }

    /// Derniers jeux lancés : lus dans les statistiques (quelques dizaines), pas dans les milliers de jeux
    var recentGames: [Game] {
        stats.stats
            .compactMap { key, stat in stat.lastPlayed.map { (key, $0) } }
            .sorted { $0.1 > $1.1 }
            .lazy
            .compactMap { self.library.game(forKey: $0.0) }
            .prefix(Self.recentLimit)
            .map { $0 }
    }

    // MARK: Actions

    /// Console suivante (+1) ou précédente (-1), en boucle
    func step(_ delta: Int) {
        let list = slots
        guard let index = list.firstIndex(of: currentSlot), list.count > 1 else { return }
        movingForward = delta > 0
        currentRaw = list[(index + delta + list.count) % list.count].id
        FocusFeedback.shared.moved()
    }

    func select(_ slot: HomeSlot) {
        let list = slots
        movingForward = (list.firstIndex(of: slot) ?? 0) >= (list.firstIndex(of: currentSlot) ?? 0)
        currentRaw = slot.id
        FocusFeedback.shared.moved()
    }

    func select(_ console: Console) {
        let list = consoles
        movingForward = (list.firstIndex(of: console) ?? 0) >= (list.firstIndex(of: current) ?? 0)
        currentRaw = console.rawValue
        FocusFeedback.shared.moved()
    }

    /// Mémorise la console affichée (changement de console depuis sa page avec L1 / R1)
    func remember(_ console: Console) { currentRaw = console.rawValue }

    func openCurrent() {
        guard !consoles.isEmpty else { router?.showLinker = true; return }
        if case .collection(let kind) = currentSlot {
            router?.openCollection(kind)
        } else {
            router?.open(current)
        }
    }

    /// Select : ouvre la console affichée directement sur la recherche au clavier manette
    func openSearch() {
        guard !consoles.isEmpty else { return }
        router?.browser(for: current).openKeyboard()
        router?.open(current)
    }

    func handle(_ command: NavCommand) {
        if let nav = themeNavigation {
            switch command {
            case .up, .down:
                if nav.columns > 1 { step(command == .up ? -nav.columns : nav.columns); return }
                if nav.vertical { step(command == .up ? -1 : 1); return }
            case .left, .right:
                if nav.vertical && nav.columns <= 1 { return }
            default: break
            }
        }
        let recent = recentGames
        if zone == .recent, recent.isEmpty { zone = .carousel }
        switch command {
        case .previousTab: step(-1)
        case .nextTab: step(1)
        case .left, .right:
            let delta = command == .left ? -1 : 1
            if zone == .recent {
                let target = min(max(recentFocus + delta, 0), recent.count - 1)
                if target != recentFocus { recentFocus = target; FocusFeedback.shared.moved() }
            } else {
                step(delta)
            }
        case .down:
            guard recentEnabled, zone == .carousel, !recent.isEmpty else { return }
            zone = .recent
            recentFocus = min(recentFocus, recent.count - 1)
            FocusFeedback.shared.moved()
        case .up, .back:
            guard zone == .recent else { return }
            zone = .carousel
            FocusFeedback.shared.moved()
        case .confirm:
            if zone == .recent, recentFocus < recent.count {
                FocusFeedback.shared.confirmed()
                router?.launch(recent[recentFocus])
            } else {
                openCurrent()
            }
        case .search: openSearch()
        case .options: router?.openMenu()
        case .alternate, .secondary: break
        case .firstItem, .lastItem:
            let list = slots
            guard let target = command == .firstItem ? list.first : list.last, target != currentSlot else { return }
            select(target)
        }
    }
}
