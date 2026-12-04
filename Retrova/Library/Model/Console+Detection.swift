import Foundation

extension Console {
    /// Console d'un fichier de jeu ouvert depuis l'app Fichiers :
    /// 1. un dossier parent au nom d'une console (psx, dc, snes…) ;
    /// 2. un romset d'arcade connu (Neo Geo, CPS, Naomi…) ;
    /// 3. une extension qui n'appartient qu'à une seule console.
    /// nil = impossible de trancher (.chd, .iso, .cue…) : on demande au joueur.
    static func detect(for url: URL) -> Console? {
        var dir = url.deletingLastPathComponent()
        for _ in 0..<6 {
            if let console = forFolder(named: dir.lastPathComponent), console.available { return console }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }
        let ext = url.pathExtension.lowercased()
        if ["zip", "7z"].contains(ext),
           let system = ArcadeTitles.shared.system(for: url.deletingPathExtension().lastPathComponent.lowercased()),
           system.available {
            return system
        }
        let candidates = candidates(for: url)
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// Consoles disponibles capables d'ouvrir ce type de fichier (choix proposé au joueur)
    static func candidates(for url: URL) -> [Console] {
        let ext = url.pathExtension.lowercased()
        return allCases.filter { $0.available && $0.extensions.contains(ext) }
    }
}
