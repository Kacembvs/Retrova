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
        let list = consoles
        guard let index = list.firstIndex(of: current), list.count > 1 else { return }
        movingForward = delta > 0
        currentRaw = list[(index + delta + list.count) % list.count].rawValue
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
        router?.open(current)
    }

    /// Select : ouvre la console affichée directement sur la recherche au clavier manette
    func openSearch() {
        guard !consoles.isEmpty else { return }
        router?.browser(for: current).openKeyboard()
        router?.open(current)
    }

    func handle(_ command: NavCommand) {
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
        case .options: router?.openSettings()
        case .alternate, .secondary: break
        }
    }
}
