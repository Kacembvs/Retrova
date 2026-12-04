import Foundation

/// Statistiques par jeu : dernière partie, temps de jeu, favori. Clé = chemin relatif du jeu
/// (le chemin absolu du conteneur change à chaque mise à jour de l'app).
struct GameStat: Codable {
    var lastPlayed: Date?
    var playSeconds: Double = 0
    var favorite = false
}

@MainActor
final class GameStatsStore: ObservableObject {
    static let shared = GameStatsStore()
    private let key = "retrova.gameStats"
    @Published private(set) var stats: [String: GameStat] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: GameStat].self, from: data) {
            stats = decoded
        }
    }

    func stat(_ game: Game) -> GameStat { stats[game.key] ?? GameStat() }

    func toggleFavorite(_ game: Game) {
        var s = stat(game)
        s.favorite.toggle()
        stats[game.key] = s
        save()
    }

    func recordSession(_ game: Game, seconds: Double) {
        var s = stat(game)
        s.lastPlayed = Date()
        s.playSeconds += max(0, seconds)
        stats[game.key] = s
        save()
    }

    /// Le jeu a changé de fichier (conversion en .chd) : il garde son temps de jeu et son favori
    func rename(from oldKey: String, to newKey: String) {
        guard let s = stats[oldKey], stats[newKey] == nil else { return }
        stats[newKey] = s
        stats[oldKey] = nil
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(stats) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func format(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "moins d'1 min" }
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(String(format: "%02d", minutes % 60))"
    }
}
