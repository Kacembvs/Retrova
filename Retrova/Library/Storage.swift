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
        for dir in [dreamcastGames, Console.ps1.gamesDir, bios, saves, states, logs, system] {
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
