import UIKit

/// Émulateurs indépendants auxquels Rétrova confie un jeu, comme ES-DE avec un émulateur « standalone ».
/// ARMSX2 (PCSX2 pour iPhone) se pilote par ses liens officiels :
/// - `armsx2://launch?game=<nom du fichier>` lance un jeu ;
/// - `armsx2://library?callback=retrova://armsx2-library` renvoie la liste des jeux qu'ARMSX2 voit.
enum ExternalEmulators {
    static let armsx2Scheme = "armsx2"
    /// Lien de retour d'ARMSX2 vers Rétrova (liste de ses jeux)
    static let libraryCallback = "retrova://armsx2-library"
    static let armsx2Website = URL(string: "https://armsx2.net/")!

    private static let knownGamesKey = "retrova.armsx2.games"
    private static let syncDateKey = "retrova.armsx2.syncDate"

    /// Mis à jour sur le fil principal (UIKit) à chaque retour dans Rétrova ; lu partout sans risque
    nonisolated(unsafe) private(set) static var armsx2Installed = false

    @MainActor
    static func refreshAvailability() {
        armsx2Installed = UIApplication.shared.canOpenURL(URL(string: "\(armsx2Scheme)://")!)
    }

    // MARK: Lancement

    static func launchURL(for game: Game) -> URL? {
        var components = URLComponents()
        components.scheme = armsx2Scheme
        components.host = "launch"
        components.queryItems = [URLQueryItem(name: "game", value: game.fileName)]
        return components.url
    }

    // MARK: Jeux visibles dans ARMSX2

    /// Noms de fichiers listés par ARMSX2 lors de la dernière vérification (nil = jamais vérifié)
    static var knownGames: Set<String>? {
        guard let list = UserDefaults.standard.stringArray(forKey: knownGamesKey) else { return nil }
        return Set(list)
    }

    static var lastSync: Date? { UserDefaults.standard.object(forKey: syncDateKey) as? Date }

    static var libraryRequestURL: URL? {
        var components = URLComponents()
        components.scheme = armsx2Scheme
        components.host = "library"
        components.queryItems = [URLQueryItem(name: "callback", value: libraryCallback)]
        return components.url
    }

    /// Réponse d'ARMSX2 : `payload` = JSON en base64url (sans remplissage) avec `games[].fileName`.
    /// Renvoie le nombre de jeux reçus, nil si l'adresse n'est pas une réponse d'ARMSX2.
    @discardableResult
    static func handleCallback(_ url: URL) -> Int? {
        guard url.scheme == "retrova", url.host == "armsx2-library",
              let payload = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "payload" })?.value else { return nil }
        var base64 = payload.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        struct Library: Decodable {
            struct Entry: Decodable { let fileName: String }
            let games: [Entry]
        }
        guard let data = Data(base64Encoded: base64),
              let library = try? JSONDecoder().decode(Library.self, from: data) else { return nil }
        let names = library.games.map(\.fileName)
        UserDefaults.standard.set(names, forKey: knownGamesKey)
        UserDefaults.standard.set(Date(), forKey: syncDateKey)
        return names.count
    }
}
