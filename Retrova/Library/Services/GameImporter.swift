import Foundation

// MARK: - Import

enum GameImporter {
    /// Copie / extrait les fichiers choisis et renvoie le message à afficher.
    static func run(_ selection: [URL], console: Console, progress: @escaping (String) -> Void = { _ in }) -> String {
        let root = console.gamesDir
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fm = FileManager.default
        var accessed: [URL] = []
        for url in selection where url.startAccessingSecurityScopedResource() { accessed.append(url) }
        defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }

        // Un dossier choisi donne accès à tout son contenu : on le parcourt (sous-dossiers compris).
        // C'est la seule façon de récupérer les .bin d'un .cue : iOS n'autorise que les fichiers choisis.
        var urls: [URL] = []
        for url in selection {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
               let e = fm.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for case let file as URL in e {
                    var sub: ObjCBool = false
                    if fm.fileExists(atPath: file.path, isDirectory: &sub), !sub.boolValue { urls.append(file) }
                }
            } else {
                urls.append(url)
            }
        }

        var games = 0, bios = 0, zips = 0
        var problems: [String] = []
        var createdFolders: [URL] = []   // dossiers de jeux créés pendant cet import (candidats à la conversion CHD)
        var tracks: [URL] = []   // pistes choisies (.bin…), pas encore rangées
        var sheets: [URL] = []

        for url in urls {
            let name = url.lastPathComponent
            let lower = name.lowercased()
            let ext = url.pathExtension.lowercased()
            if Storage.isBIOSFile(url, console: console) {
                if copy(url, to: Storage.bios.appendingPathComponent(lower)) { bios += 1 }
            } else if console.keepsArchives && console.extensions.contains(ext) {
                // Arcade : le .zip est le jeu lui-même (nom de « romset » : mslug.zip, kof98.zip…)
                if copy(url, to: root.appendingPathComponent(name)) { games += 1 }
            } else if console.isCartridge && console.extensions.contains(ext) {
                if copy(url, to: root.appendingPathComponent(name)) { games += 1 }
            } else if console.isCartridge && (ext == "zip" || ext == "7z") {
                // Cartouche compressée : on extrait la ROM à la racine du dossier de la console
                let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                defer { try? fm.removeItem(at: temp) }
                var message: NSString?
                let count: Int
                if ext == "zip" {
                    count = RetrovaUnzip(url.path, temp.path, &message)
                } else {
                    var buffer = [CChar](repeating: 0, count: 512)
                    count = Int(Retrova7zExtract(url.path, temp.path, &buffer, buffer.count))
                    if count < 0 { message = String(cString: buffer) as NSString }
                }
                var found = 0
                if count >= 0, let e = fm.enumerator(at: temp, includingPropertiesForKeys: nil) {
                    for case let rom as URL in e where console.extensions.contains(rom.pathExtension.lowercased()) {
                        try? fm.removeItem(at: root.appendingPathComponent(rom.lastPathComponent))
                        if (try? fm.moveItem(at: rom, to: root.appendingPathComponent(rom.lastPathComponent))) != nil { found += 1 }
                    }
                }
                if found == 0 {
                    problems.append(count < 0 ? "\(name) : \(message.map { String($0) } ?? "extraction impossible")"
                                              : "\(name) ne contient pas de jeu \(console.name) reconnu.")
                } else {
                    zips += 1
                    games += found
                }
            } else if ext == "zip" || ext == "7z" {
                let folder = root.appendingPathComponent(url.deletingPathExtension().lastPathComponent, isDirectory: true)
                try? fm.removeItem(at: folder)
                var message: NSString?
                let count: Int
                if ext == "zip" {
                    count = RetrovaUnzip(url.path, folder.path, &message)
                } else {
                    var buffer = [CChar](repeating: 0, count: 512)
                    count = Int(Retrova7zExtract(url.path, folder.path, &buffer, buffer.count))
                    if count < 0 { message = String(cString: buffer) as NSString }
                }
                if count < 0 || !GameLibrary.containsGame(folder, console: console) {
                    try? fm.removeItem(at: folder)
                    problems.append(count < 0 ? "\(name) : \(message.map { String($0) } ?? "extraction impossible")"
                                              : "\(name) ne contient pas de jeu \(console.name) reconnu.")
                } else {
                    zips += 1
                    createdFolders.append(folder)
                }
            } else if DiscSheet.sheetExtensions.contains(ext) && (ext != "gdi" || console == .dreamcast) {
                sheets.append(url)
            } else if DiscSheet.trackExtensions.contains(ext) && ext != "iso" {
                tracks.append(url)
            } else if console.extensions.contains(ext) {
                if copy(url, to: root.appendingPathComponent(name)) { games += 1 }
            }
        }

        // Chaque .cue/.gdi va dans son propre dossier, avec les pistes qu'il cite
        for sheet in sheets {
            let folder = root.appendingPathComponent(sheet.deletingPathExtension().lastPathComponent, isDirectory: true)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            guard copy(sheet, to: folder.appendingPathComponent(sheet.lastPathComponent)) else { continue }
            createdFolders.append(folder)
            var missing: [String] = []
            for ref in DiscSheet.referencedFiles(in: sheet) {
                if let track = takeTrack(named: ref, near: sheet, from: &tracks) {
                    _ = copy(track, to: folder.appendingPathComponent(ref))
                } else if !fm.fileExists(atPath: folder.appendingPathComponent(ref).path) {
                    missing.append(ref)
                }
            }
            games += 1
            if !missing.isEmpty {
                problems.append("\(sheet.lastPathComponent) : il manque \(missing.joined(separator: ", ")). Utilise + › « Importer un dossier » sur le dossier du jeu, ou importe le .zip / .7z complet.")
            }
        }

        // Pistes importées seules : on les range à côté du .cue/.gdi déjà présent qui les attend
        if !tracks.isEmpty, let e = fm.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let sheet as URL in e where DiscSheet.sheetExtensions.contains(sheet.pathExtension.lowercased()) {
                for ref in DiscSheet.missingFiles(for: sheet) {
                    if let track = takeTrack(named: ref, near: sheet, from: &tracks) {
                        _ = copy(track, to: sheet.deletingLastPathComponent().appendingPathComponent(ref))
                    }
                }
            }
        }
        if !tracks.isEmpty {
            problems.append("Pistes sans .cue/.gdi correspondant, ignorées : \(tracks.map(\.lastPathComponent).sorted().joined(separator: ", ")).")
        }

        // Conversion automatique en .chd (un seul fichier, bien plus léger)
        var converted = 0
        var saved: Int64 = 0
        // PS3 : à la demande seulement (plusieurs Go, longue conversion)
        if CHDConverter.autoConvert && console != .ps3 {
            for folder in createdFolders {
                let result = CHDConverter.convertFolder(folder, console: console, progress: progress)
                converted += result.converted
                saved += result.savedBytes
                problems.append(contentsOf: result.errors)
            }
        }

        var parts: [String] = []
        if converted > 0 {
            parts.append("\(converted) converti\(converted > 1 ? "s" : "") en CHD (\(ByteCountFormatter.string(fromByteCount: max(0, saved), countStyle: .file)) gagnés)")
        }
        if zips > 0 { parts.append("\(zips) zip\(zips > 1 ? "s" : "") extrait\(zips > 1 ? "s" : "")") }
        if games > 0 { parts.append("\(games) jeu\(games > 1 ? "x" : "")") }
        if bios > 0 { parts.append("\(bios) fichier\(bios > 1 ? "s" : "") BIOS") }
        var message = parts.isEmpty ? "" : "Importé : " + parts.joined(separator: ", ") + "."
        if !problems.isEmpty { message += (message.isEmpty ? "" : "\n\n") + problems.joined(separator: "\n") }
        return message.isEmpty ? "Aucun fichier compatible." : message
    }

    /// Piste du même nom, de préférence dans le même dossier que le .cue/.gdi
    /// (plusieurs jeux ont souvent des « Track 01.bin » homonymes).
    private static func takeTrack(named name: String, near sheet: URL, from tracks: inout [URL]) -> URL? {
        let lower = name.lowercased()
        let dir = sheet.deletingLastPathComponent().standardizedFileURL.path
        let index = tracks.firstIndex { $0.lastPathComponent.lowercased() == lower && $0.deletingLastPathComponent().standardizedFileURL.path == dir }
            ?? tracks.firstIndex { $0.lastPathComponent.lowercased() == lower }
        guard let index else { return nil }
        return tracks.remove(at: index)
    }

    @discardableResult
    private static func copy(_ src: URL, to dest: URL) -> Bool {
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.copyItem(at: src, to: dest)
            return true
        } catch {
            return false
        }
    }
}
