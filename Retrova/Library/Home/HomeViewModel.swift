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

    func handle(_ command: NavCommand) {
        switch command {
        case .left, .previousTab: step(-1)
        case .right, .nextTab: step(1)
        case .confirm, .down: openCurrent()
        case .options: router?.showSettings = true
        case .up, .back, .alternate, .secondary: break
        }
    }
}
