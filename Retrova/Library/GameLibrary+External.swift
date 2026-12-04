import Foundation

/// Jeu ouvert depuis l'app Fichiers (icône Rétrova, « Ouvrir avec »)
extension GameLibrary {
    /// Retrouve le jeu dans la bibliothèque, ou l'ajoute sans copie (comme un jeu lié), puis le renvoie
    func openExternal(_ url: URL, console: Console, completion: @escaping (Game?) -> Void) {
        let path = url.standardizedFileURL.path
        if let known = games.first(where: { $0.url.standardizedFileURL.path == path }) {
            completion(known)
            return
        }
        link(url, console: console, quiet: true)
        refresh { [weak self] in
            completion(self?.games.first { $0.url.standardizedFileURL.path == path })
        }
    }
}
