import Foundation

/// Dossiers de Rétrova, visibles dans l'app Fichiers (Sur mon iPhone › Rétrova).
enum Storage {
    static let fm = FileManager.default

    static var documents: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Jeux Dreamcast : .chd, .cdi, .gdi (+ pistes), .cue, .m3u
    static var dreamcastGames: URL { documents.appendingPathComponent("Dreamcast", isDirectory: true) }
    /// BIOS Dreamcast : dc_boot.bin et dc_flash.bin (facultatifs)
    static var bios: URL { documents.appendingPathComponent("BIOS", isDirectory: true) }
    static var saves: URL { documents.appendingPathComponent("Sauvegardes", isDirectory: true) }
    static var states: URL { documents.appendingPathComponent("Etats", isDirectory: true) }
    static var logs: URL { documents.appendingPathComponent("Journaux", isDirectory: true) }

    /// Dossier « système » donné au cœur. Flycast y cherche « dc/dc_boot.bin » :
    /// « dc » est un lien vers Documents/BIOS.
    static var system: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("System", isDirectory: true)
    }

    static func prepare() {
        for dir in [dreamcastGames, bios, saves, states, logs, system] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let link = system.appendingPathComponent("dc")
        if (try? fm.destinationOfSymbolicLink(atPath: link.path)) == nil {
            try? fm.removeItem(at: link)
            try? fm.createSymbolicLink(at: link, withDestinationURL: bios)
        }
        let readme = bios.appendingPathComponent("A LIRE.txt")
        if !fm.fileExists(atPath: readme.path) {
            let text = """
            Place ici le BIOS de TA Dreamcast (facultatif, mais recommandé) :
              - dc_boot.bin
              - dc_flash.bin
            Sans BIOS, Rétrova utilise le BIOS de remplacement intégré à Flycast.
            """
            try? text.write(to: readme, atomically: true, encoding: .utf8)
        }
    }

    static var hasBIOS: Bool {
        fm.fileExists(atPath: bios.appendingPathComponent("dc_boot.bin").path)
    }

    static func stateURL(for game: Game, slot: Int) -> URL {
        states.appendingPathComponent("\(game.fileName).slot\(slot).state")
    }
}
