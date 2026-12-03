import Foundation
import SwiftUI

enum Console: String, CaseIterable, Identifiable {
    case dreamcast, ps1, ps2, n64, gba

    var id: String { rawValue }

    var name: String {
        switch self {
        case .dreamcast: return "Dreamcast"
        case .ps1: return "PlayStation"
        case .ps2: return "PlayStation 2"
        case .n64: return "Nintendo 64"
        case .gba: return "Game Boy Advance"
        }
    }

    var available: Bool { self == .dreamcast }

    /// Dossier de la base libretro-thumbnails
    var thumbnailSystem: String {
        switch self {
        case .dreamcast: return "Sega_-_Dreamcast"
        case .ps1: return "Sony_-_PlayStation"
        case .ps2: return "Sony_-_PlayStation_2"
        case .n64: return "Nintendo_-_Nintendo_64"
        case .gba: return "Nintendo_-_Game_Boy_Advance"
        }
    }

    var colors: [Color] {
        switch self {
        case .dreamcast: return [Color(red: 0.95, green: 0.45, blue: 0.10), Color(red: 0.80, green: 0.15, blue: 0.20)]
        case .ps1: return [Color(white: 0.55), Color(white: 0.30)]
        case .ps2: return [Color(red: 0.10, green: 0.20, blue: 0.60), Color(red: 0.05, green: 0.08, blue: 0.30)]
        case .n64: return [Color(red: 0.15, green: 0.55, blue: 0.25), Color(red: 0.70, green: 0.15, blue: 0.15)]
        case .gba: return [Color(red: 0.40, green: 0.25, blue: 0.75), Color(red: 0.20, green: 0.10, blue: 0.45)]
        }
    }

    var symbol: String {
        switch self {
        case .dreamcast: return "circle.hexagongrid.fill"
        case .ps1, .ps2: return "opticaldisc.fill"
        case .n64: return "gamecontroller.fill"
        case .gba: return "rectangle.portrait.fill"
        }
    }
}

struct Game: Identifiable, Hashable {
    let url: URL
    let console: Console
    /// Pistes (.bin…) citées par le .cue/.gdi mais absentes du dossier
    var missingTracks: [String] = []
    var id: String { url.path }
    /// Identifiant stable (chemin relatif au dossier de la console), insensible aux mises à jour de l'app
    var key: String {
        let root = Storage.dreamcastGames.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : url.lastPathComponent
    }
    var fileName: String { url.lastPathComponent }
    var format: String { url.pathExtension.uppercased() }

    /// « Sonic Adventure (Europe) (En,Fr) [!].chd » → « Sonic Adventure »
    var title: String {
        var name = url.deletingPathExtension().lastPathComponent
        for pattern in ["\\s*\\([^)]*\\)", "\\s*\\[[^\\]]*\\]"] {
            name = name.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        name = name.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? url.deletingPathExtension().lastPathComponent : name
    }
}

@MainActor
final class GameLibrary: ObservableObject {
    static let dreamcastExtensions: Set<String> = ["chd", "cdi", "gdi", "cue", "m3u", "iso"]
    /// Fichiers acceptés à l'import (pistes .bin/.raw des .gdi/.cue comprises)
    static let importExtensions: Set<String> = dreamcastExtensions.union(["bin", "raw", "img", "zip", "7z"])

    @Published private(set) var games: [Game] = []
    @Published private(set) var hasBIOS = false
    @Published var lastImportMessage: String?

    init() {
        Storage.prepare()
        refresh()
    }

    func refresh() {
        hasBIOS = Storage.hasBIOS
        games = scan(Storage.dreamcastGames, console: .dreamcast)
    }

    private func scan(_ dir: URL, console: Console) -> [Game] {
        guard let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil,
                                                              options: [.skipsHiddenFiles]) else { return [] }
        var found: [Game] = []
        var referenced = Set<String>() // fichiers déjà listés dans un .m3u
        for case let url as URL in enumerator where Self.dreamcastExtensions.contains(url.pathExtension.lowercased()) {
            var game = Game(url: url, console: console)
            game.missingTracks = DiscSheet.missingFiles(for: url)
            found.append(game)
            if url.pathExtension.lowercased() == "m3u",
               let text = try? String(contentsOf: url, encoding: .utf8) {
                text.split(whereSeparator: \.isNewline).forEach {
                    referenced.insert(url.deletingLastPathComponent().appendingPathComponent(String($0)).standardizedFileURL.path)
                }
            }
        }
        return found
            .filter { !referenced.contains($0.url.standardizedFileURL.path) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    @Published private(set) var isImporting = false

    func importFiles(_ urls: [URL]) {
        isImporting = true
        Task.detached(priority: .userInitiated) {
            let message = GameImporter.run(urls)
            await MainActor.run {
                self.isImporting = false
                self.lastImportMessage = message
                self.refresh()
            }
        }
    }

    func delete(_ game: Game) {
        let root = Storage.dreamcastGames.standardizedFileURL.pathComponents
        let parts = game.url.standardizedFileURL.pathComponents
        if parts.count > root.count + 1, Array(parts.prefix(root.count)) == root {
            // Jeu dans son propre dossier (zip/7z extrait, .cue + .bin) : on supprime tout le dossier de premier niveau
            let top = Storage.dreamcastGames.appendingPathComponent(parts[root.count], isDirectory: true)
            try? FileManager.default.removeItem(at: top)
        } else {
            try? FileManager.default.removeItem(at: game.url)
        }
        refresh()
    }

    nonisolated static func containsGame(_ folder: URL) -> Bool {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return false }
        for case let url as URL in e where dreamcastExtensions.contains(url.pathExtension.lowercased()) { return true }
        return false
    }
}

// MARK: - Feuilles de disque (.cue / .gdi) et leurs pistes

enum DiscSheet {
    static let sheetExtensions: Set<String> = ["cue", "gdi"]
    static let trackExtensions: Set<String> = ["bin", "raw", "img", "iso", "wav"]

    /// Noms des fichiers de pistes cités par un .cue ou un .gdi
    static func referencedFiles(in sheet: URL) -> [String] {
        guard let data = try? Data(contentsOf: sheet),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return [] }
        var names: [String] = []
        let ext = sheet.pathExtension.lowercased()
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if ext == "cue" {
                guard line.uppercased().hasPrefix("FILE ") else { continue }
                let rest = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if rest.hasPrefix("\""), let close = rest.dropFirst().firstIndex(of: "\"") {
                    names.append(String(rest[rest.index(after: rest.startIndex)..<close]))
                } else if let first = rest.split(separator: " ").first {
                    names.append(String(first))
                }
            } else {
                // GDI : « n° lba type taille fichier offset », le nom peut être entre guillemets
                if let q1 = line.firstIndex(of: "\""), let q2 = line[line.index(after: q1)...].firstIndex(of: "\"") {
                    names.append(String(line[line.index(after: q1)..<q2]))
                } else {
                    let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                    if parts.count >= 6 { names.append(String(parts[4])) }
                }
            }
        }
        return names.map { ($0 as NSString).lastPathComponent }
    }

    static func missingFiles(for game: URL) -> [String] {
        guard sheetExtensions.contains(game.pathExtension.lowercased()) else { return [] }
        let dir = game.deletingLastPathComponent()
        let present = Set(((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).map { $0.lowercased() })
        return referencedFiles(in: game).filter { !present.contains($0.lowercased()) }
    }
}

// MARK: - Import

enum GameImporter {
    /// Copie / extrait les fichiers choisis et renvoie le message à afficher.
    static func run(_ selection: [URL]) -> String {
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
        var tracks: [URL] = []   // pistes choisies (.bin…), pas encore rangées
        var sheets: [URL] = []

        for url in urls {
            let name = url.lastPathComponent
            let lower = name.lowercased()
            let ext = url.pathExtension.lowercased()
            if lower == "dc_boot.bin" || lower == "dc_flash.bin" {
                if copy(url, to: Storage.bios.appendingPathComponent(lower)) { bios += 1 }
            } else if ext == "zip" || ext == "7z" {
                let folder = Storage.dreamcastGames.appendingPathComponent(url.deletingPathExtension().lastPathComponent, isDirectory: true)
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
                if count < 0 || !GameLibrary.containsGame(folder) {
                    try? fm.removeItem(at: folder)
                    problems.append(count < 0 ? "\(name) : \(message.map { String($0) } ?? "extraction impossible")"
                                              : "\(name) ne contient pas de jeu Dreamcast reconnu.")
                } else {
                    zips += 1
                }
            } else if DiscSheet.sheetExtensions.contains(ext) {
                sheets.append(url)
            } else if DiscSheet.trackExtensions.contains(ext) && ext != "iso" {
                tracks.append(url)
            } else if GameLibrary.dreamcastExtensions.contains(ext) {
                if copy(url, to: Storage.dreamcastGames.appendingPathComponent(name)) { games += 1 }
            }
        }

        // Chaque .cue/.gdi va dans son propre dossier, avec les pistes qu'il cite
        for sheet in sheets {
            let folder = Storage.dreamcastGames.appendingPathComponent(sheet.deletingPathExtension().lastPathComponent, isDirectory: true)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            guard copy(sheet, to: folder.appendingPathComponent(sheet.lastPathComponent)) else { continue }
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
        if !tracks.isEmpty, let e = fm.enumerator(at: Storage.dreamcastGames, includingPropertiesForKeys: nil) {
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

        var parts: [String] = []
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
