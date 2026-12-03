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
    var id: String { url.path }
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
    static let importExtensions: Set<String> = dreamcastExtensions.union(["bin", "raw", "img", "zip"])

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
            found.append(Game(url: url, console: console))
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
        let importExtensions = Self.importExtensions
        Task.detached(priority: .userInitiated) {
            var copied = 0, bios = 0, unzipped = 0
            var failure: String?
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let name = url.lastPathComponent
                let lower = name.lowercased()
                let isBIOS = lower == "dc_boot.bin" || lower == "dc_flash.bin"
                guard isBIOS || importExtensions.contains(url.pathExtension.lowercased()) else { continue }
                if url.pathExtension.lowercased() == "zip" {
                    // Chaque zip est extrait dans son propre dossier (ex. « Jeu.cue » + pistes « .bin »)
                    let folder = Storage.dreamcastGames.appendingPathComponent(url.deletingPathExtension().lastPathComponent, isDirectory: true)
                    try? FileManager.default.removeItem(at: folder)
                    var message: NSString?
                    let count = RetrovaUnzip(url.path, folder.path, &message)
                    let found = GameLibrary.containsGame(folder)
                    if count < 0 || !found {
                        try? FileManager.default.removeItem(at: folder)
                        failure = count < 0
                            ? "\(name) : \(message.map { String($0) } ?? "extraction impossible")"
                            : "\(name) ne contient pas de jeu Dreamcast reconnu (CHD, CDI, GDI, CUE…)."
                    } else {
                        unzipped += 1
                    }
                    continue
                }
                let dest = (isBIOS ? Storage.bios : Storage.dreamcastGames)
                    .appendingPathComponent(isBIOS ? lower : name)
                try? FileManager.default.removeItem(at: dest)
                do {
                    try FileManager.default.copyItem(at: url, to: dest)
                    if isBIOS { bios += 1 } else { copied += 1 }
                } catch {
                    failure = "Impossible de copier \(name) : \(error.localizedDescription)"
                }
            }
            var parts: [String] = []
            if unzipped > 0 { parts.append("\(unzipped) zip\(unzipped > 1 ? "s" : "") extrait\(unzipped > 1 ? "s" : "")") }
            if copied > 0 { parts.append("\(copied) fichier\(copied > 1 ? "s" : "") de jeu") }
            if bios > 0 { parts.append("\(bios) fichier\(bios > 1 ? "s" : "") BIOS") }
            let message = failure ?? (parts.isEmpty ? "Aucun fichier compatible." : "Importé : " + parts.joined(separator: " et "))
            await MainActor.run {
                self.isImporting = false
                self.lastImportMessage = message
                self.refresh()
            }
        }
    }

    func delete(_ game: Game) {
        let folder = game.url.deletingLastPathComponent().standardizedFileURL
        if folder != Storage.dreamcastGames.standardizedFileURL,
           folder.path.hasPrefix(Storage.dreamcastGames.standardizedFileURL.path) {
            // Jeu dans son propre dossier (zip extrait, .cue + .bin) : on supprime tout le dossier
            try? FileManager.default.removeItem(at: folder)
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
