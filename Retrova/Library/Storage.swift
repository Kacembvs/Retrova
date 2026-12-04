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
        for dir in Console.allCases.filter(\.available).map(\.gamesDir) + [dreamcastGames, bios, saves, states, logs, system] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        // Lien RELATIF : le chemin absolu du conteneur change à chaque mise à jour de l'app,
        // un lien absolu se retrouve cassé (impossible d'écrire dc_nvmem.bin).
        let link = system.appendingPathComponent("dc")
        let relativeTarget = "../../../Documents/BIOS"
        if (try? fm.destinationOfSymbolicLink(atPath: link.path)) != relativeTarget {
            try? fm.removeItem(at: link)
            try? fm.createSymbolicLink(atPath: link.path, withDestinationPath: relativeTarget)
        }
        let readme = bios.appendingPathComponent("A LIRE.txt")
        if !fm.fileExists(atPath: readme.path) {
            let text = """
            Place ici les BIOS de TES consoles (facultatifs, mais recommandés) :
              Dreamcast : dc_boot.bin, dc_flash.bin
              PlayStation : scph5501.bin (USA), scph5502.bin (Europe), scph5500.bin (Japon)…
              Game Boy Advance : gba_bios.bin
              Neo Geo : neogeo.zip (obligatoire pour les jeux Neo Geo)
            Sans BIOS, Rétrova utilise un BIOS de remplacement intégré (pas d'animation de démarrage).
            """
            try? text.write(to: readme, atomically: true, encoding: .utf8)
        }
    }

    /// BIOS PS1 connus (noms habituels)
    static let ps1BIOSNames: Set<String> = ["scph5500.bin", "scph5501.bin", "scph5502.bin", "scph1001.bin",
                                            "scph7001.bin", "scph7502.bin", "scph101.bin", "psxonpsp660.bin", "scph1000.bin", "scph7003.bin"]

    static func fileSize(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            ?? ((try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)
    }

    /// BIOS reconnus : Dreamcast (dc_boot/dc_flash) ; PlayStation = tout fichier de 512 Ko
    /// (scph5501.bin, SCPH-5502.BIN, psxonpsp660.bin…), quel que soit son nom.
    static func isBIOSFile(_ url: URL, console: Console? = nil) -> Bool {
        let lower = url.lastPathComponent.lowercased()
        if lower == "dc_boot.bin" || lower == "dc_flash.bin" { return true }
        // Game Boy (Advance) pour mGBA, Neo Geo pour FBNeo
        if ["gba_bios.bin", "gb_bios.bin", "gbc_bios.bin", "sgb_bios.bin", "neogeo.zip"].contains(lower) { return true }
        if ps1BIOSNames.contains(lower) { return true }
        let ext = url.pathExtension.lowercased()
        let looksLikePS1BIOS = lower.contains("scph") || lower.contains("bios") || lower.contains("psx") || console == .ps1
        if looksLikePS1BIOS && (ext == "bin" || ext == "rom" || ext == "bios") {
            return fileSize(url) == 524_288
        }
        return false
    }

    static var ps1BIOSFiles: [String] {
        ((try? fm.contentsOfDirectory(atPath: bios.path)) ?? [])
            .filter { name in
                let lower = name.lowercased()
                return !lower.hasPrefix("dc_") && fileSize(bios.appendingPathComponent(name)) == 524_288
            }
            .sorted()
    }

    /// BIOS présents pour une console (noms de fichiers)
    static func biosFiles(for console: Console) -> [String] {
        func has(_ name: String) -> Bool { fm.fileExists(atPath: bios.appendingPathComponent(name).path) }
        switch console {
        case .dreamcast: return has("dc_boot.bin") ? ["dc_boot.bin"] : []
        case .ps1: return ps1BIOSFiles
        case .gba: return ["gba_bios.bin", "gb_bios.bin", "gbc_bios.bin"].filter(has)
        case .neogeo: return has("neogeo.zip") ? ["neogeo.zip"] : []
        default: return []
        }
    }

    /// Consoles qui n'ont besoin d'aucun BIOS
    static func needsNoBIOS(_ console: Console) -> Bool { console == .snes || console == .megadrive || console == .ps2 }

    static var hasBIOS: Bool {
        fm.fileExists(atPath: bios.appendingPathComponent("dc_boot.bin").path)
    }

    static func stateURL(for game: Game, slot: Int) -> URL {
        states.appendingPathComponent("\(game.fileName).slot\(slot).state")
    }

    static func stateThumbnailURL(for game: Game, slot: Int) -> URL {
        states.appendingPathComponent("\(game.fileName).slot\(slot).png")
    }
}
