import Foundation
import SwiftUI

enum Console: String, CaseIterable, Identifiable {
    // Ordre d'affichage dans le sélecteur
    case dreamcast, ps1, snes, megadrive, gba, neogeo, ps2, n64

    var id: String { rawValue }

    var name: String {
        switch self {
        case .dreamcast: return "Dreamcast"
        case .ps1: return "PlayStation"
        case .ps2: return "PlayStation 2"
        case .snes: return "Super Nintendo"
        case .megadrive: return "Mega Drive"
        case .gba: return "Game Boy Advance"
        case .neogeo: return "Neo Geo"
        case .n64: return "Nintendo 64"
        }
    }

    /// Console jouable : son moteur est intégré à cette version de l'app
    var available: Bool {
        guard !coreName.isEmpty else { return false }
        guard let dir = Bundle.main.privateFrameworksPath else { return true }
        return FileManager.default.fileExists(atPath: "\(dir)/\(coreName).framework/\(coreName)")
    }

    /// Consoles qui ont besoin du JIT (StikDebug) sur iOS
    var needsJIT: Bool { self == .dreamcast || self == .ps2 }

    /// Framework du moteur d'émulation (chargé à la demande)
    var coreName: String {
        switch self {
        case .dreamcast: return "Flycast"
        case .ps1: return "PCSXReARMed"
        case .snes: return "Snes9x"
        case .megadrive: return "GenesisPlusGX"
        case .gba: return "mGBA"
        case .neogeo: return "FBNeoNeoGeo"
        case .ps2: return "Play"
        default: return ""
        }
    }

    /// Dossier des jeux dans Fichiers › Rétrova
    var folderName: String {
        switch self {
        case .dreamcast: return "Dreamcast"
        case .ps1: return "PlayStation"
        case .ps2: return "PlayStation 2"
        case .snes: return "Super Nintendo"
        case .megadrive: return "Mega Drive"
        case .gba: return "Game Boy Advance"
        case .neogeo: return "Neo Geo"
        case .n64: return "Nintendo 64"
        }
    }

    var gamesDir: URL { Storage.documents.appendingPathComponent(folderName, isDirectory: true) }

    /// Fichiers reconnus comme jeux
    var extensions: Set<String> {
        switch self {
        case .dreamcast: return ["chd", "cdi", "gdi", "cue", "m3u", "iso"]
        case .ps1: return ["chd", "cue", "pbp", "m3u", "iso", "img", "ccd", "mds"]
        case .ps2: return ["chd", "iso", "cso", "isz", "cue", "elf"]
        case .snes: return ["sfc", "smc", "fig", "swc", "bs"]
        case .megadrive: return ["md", "gen", "smd", "bin", "sms", "gg", "sg", "68k"]
        case .gba: return ["gba", "gb", "gbc", "sgb"]
        case .neogeo: return ["zip", "7z"]
        case .n64: return ["n64", "z64", "v64"]
        }
    }

    /// Jeux sur cartouche : un fichier ROM, pas de .cue/.bin ni de conversion CHD
    var isCartridge: Bool { [.snes, .megadrive, .gba, .n64].contains(self) }

    /// L'archive EST le jeu (jeux d'arcade FBNeo) : on la garde telle quelle, sans l'extraire
    var keepsArchives: Bool { self == .neogeo }

    /// Images de disque convertibles en .chd par le moteur de MAME
    var chdConvertible: Set<String> {
        switch self {
        case .dreamcast: return ["cue", "gdi", "iso"]
        case .ps1: return ["cue", "iso"]
        default: return []
        }
    }

    /// Dossier « système » passé au cœur (BIOS)
    var systemDir: URL { self == .dreamcast ? Storage.system : Storage.bios }

    /// Dossier de la base libretro-thumbnails
    var thumbnailSystem: String {
        switch self {
        case .dreamcast: return "Sega_-_Dreamcast"
        case .ps1: return "Sony_-_PlayStation"
        case .ps2: return "Sony_-_PlayStation_2"
        case .snes: return "Nintendo_-_Super_Nintendo_Entertainment_System"
        case .megadrive: return "Sega_-_Mega_Drive_-_Genesis"
        case .gba: return "Nintendo_-_Game_Boy_Advance"
        case .neogeo: return "SNK_-_Neo_Geo"
        case .n64: return "Nintendo_-_Nintendo_64"
        }
    }

    /// BIOS attendus par la console (texte du panneau BIOS)
    var biosHint: String {
        switch self {
        case .dreamcast: return "dc_boot.bin (facultatif)"
        case .ps1: return "scph5501.bin… (facultatif)"
        case .gba: return "gba_bios.bin (facultatif)"
        case .neogeo: return "neogeo.zip (obligatoire)"
        case .ps2: return "aucun (BIOS intégré de Play!)"
        case .megadrive: return "aucun"
        case .snes: return "aucun"
        default: return "à venir"
        }
    }

    var colors: [Color] {
        switch self {
        case .dreamcast: return [Color(red: 0.95, green: 0.45, blue: 0.10), Color(red: 0.80, green: 0.15, blue: 0.20)]
        case .ps1: return [Color(white: 0.55), Color(white: 0.30)]
        case .ps2: return [Color(red: 0.10, green: 0.20, blue: 0.60), Color(red: 0.05, green: 0.08, blue: 0.30)]
        case .snes: return [Color(red: 0.55, green: 0.50, blue: 0.80), Color(red: 0.30, green: 0.25, blue: 0.55)]
        case .megadrive: return [Color(red: 0.15, green: 0.15, blue: 0.18), Color(red: 0.75, green: 0.10, blue: 0.12)]
        case .gba: return [Color(red: 0.40, green: 0.25, blue: 0.75), Color(red: 0.20, green: 0.10, blue: 0.45)]
        case .neogeo: return [Color(red: 0.85, green: 0.70, blue: 0.20), Color(red: 0.15, green: 0.12, blue: 0.10)]
        case .n64: return [Color(red: 0.15, green: 0.55, blue: 0.25), Color(red: 0.70, green: 0.15, blue: 0.15)]
        }
    }

    var symbol: String {
        switch self {
        case .dreamcast: return "circle.hexagongrid.fill"
        case .ps1, .ps2: return "opticaldisc.fill"
        case .snes, .megadrive, .n64: return "gamecontroller.fill"
        case .gba: return "rectangle.portrait.fill"
        case .neogeo: return "arcade.stick"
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
        let root = console.gamesDir.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        let relative = path.hasPrefix(root) ? String(path.dropFirst(root.count)) : url.lastPathComponent
        return console == .dreamcast ? relative : "\(console.rawValue):\(relative)"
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

    @Published private(set) var games: [Game] = []
    @Published private(set) var hasBIOS = false
    @Published private(set) var ps1BIOS: [String] = []
    @Published var lastImportMessage: String?

    init() {
        Storage.prepare()
        refresh()
    }

    func refresh() {
        hasBIOS = Storage.hasBIOS
        ps1BIOS = Storage.ps1BIOSFiles
        games = Console.allCases.filter(\.available).flatMap { scan($0.gamesDir, console: $0) }
    }

    private func scan(_ dir: URL, console: Console) -> [Game] {
        guard let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil,
                                                              options: [.skipsHiddenFiles]) else { return [] }
        var found: [Game] = []
        var referenced = Set<String>() // fichiers déjà listés dans un .m3u
        for case let url as URL in enumerator where console.extensions.contains(url.pathExtension.lowercased()) {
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
    @Published private(set) var progressText: String?

    /// Convertit en .chd les jeux déjà présents (.cue/.gdi/.iso rangés dans leur dossier).
    func convertExistingToCHD() {
        isImporting = true
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var result = CHDConverter.Result()
            let report: (String) -> Void = { text in Task { @MainActor in self.progressText = text.isEmpty ? nil : text } }
            for console in Console.allCases where console.available {
            let root = console.gamesDir
            let folders = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            for folder in folders {
                let r = CHDConverter.convertFolder(folder, console: console, progress: report)
                result.converted += r.converted
                result.savedBytes += r.savedBytes
                result.errors += r.errors
            }
            // .cue/.gdi/.iso posés directement à la racine
            let loose = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
                .filter { console.chdConvertible.contains($0.pathExtension.lowercased()) && DiscSheet.missingFiles(for: $0).isEmpty }
            for sheet in loose {
                let name = sheet.deletingPathExtension().lastPathComponent
                let output = root.appendingPathComponent(name + ".chd")
                let refs = DiscSheet.referencedFiles(in: sheet).map { sheet.deletingLastPathComponent().appendingPathComponent($0) }
                let before = ([sheet] + refs).reduce(Int64(0)) { $0 + ((try? fm.attributesOfItem(atPath: $1.path)[.size] as? Int64) ?? 0) }
                if let error = CHDConverter.convert(sheet, to: output, onProgress: { c, _ in report("Conversion CHD — \(name) : \(Int(c * 100)) %") }) {
                    result.errors.append("\(sheet.lastPathComponent) : \(error)")
                } else {
                    result.converted += 1
                    let after = (try? fm.attributesOfItem(atPath: output.path)[.size] as? Int64) ?? 0
                    result.savedBytes += before - after
                    ([sheet] + refs).forEach { try? fm.removeItem(at: $0) }
                }
            }
            }
            report("")
            let saved = ByteCountFormatter.string(fromByteCount: max(0, result.savedBytes), countStyle: .file)
            var message = result.converted == 0 ? "Aucun jeu à convertir (les .cdi ne sont pas convertibles)." : "\(result.converted) jeu\(result.converted > 1 ? "x" : "") converti\(result.converted > 1 ? "s" : "") en CHD, \(saved) gagnés."
            if !result.errors.isEmpty { message += "\n\n" + result.errors.joined(separator: "\n") }
            await MainActor.run {
                self.isImporting = false
                self.lastImportMessage = message
                self.refresh()
            }
        }
    }

    func importFiles(_ urls: [URL], console: Console = .dreamcast) {
        isImporting = true
        Task.detached(priority: .userInitiated) {
            let message = GameImporter.run(urls, console: console) { text in
                Task { @MainActor in self.progressText = text.isEmpty ? nil : text }
            }
            await MainActor.run {
                self.isImporting = false
                self.lastImportMessage = message
                self.refresh()
            }
        }
    }

    func delete(_ game: Game) {
        let root = game.console.gamesDir.standardizedFileURL.pathComponents
        let parts = game.url.standardizedFileURL.pathComponents
        if parts.count > root.count + 1, Array(parts.prefix(root.count)) == root {
            // Jeu dans son propre dossier (zip/7z extrait, .cue + .bin) : on supprime tout le dossier de premier niveau
            let top = game.console.gamesDir.appendingPathComponent(parts[root.count], isDirectory: true)
            try? FileManager.default.removeItem(at: top)
        } else {
            try? FileManager.default.removeItem(at: game.url)
        }
        refresh()
    }

    nonisolated static func containsGame(_ folder: URL, console: Console) -> Bool {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return false }
        for case let url as URL in e where console.extensions.contains(url.pathExtension.lowercased()) { return true }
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
        if CHDConverter.autoConvert {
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

// MARK: - Conversion CHD

enum CHDConverter {
    static let autoConvertKey = "retrova.autoCHD"
    static var autoConvert: Bool { UserDefaults.standard.object(forKey: autoConvertKey) as? Bool ?? true }

    private final class ProgressBox {
        let handler: (Double, Double) -> Void
        init(_ handler: @escaping (Double, Double) -> Void) { self.handler = handler }
    }

    /// Convertit une image de disque en .chd. Renvoie nil si tout va bien, sinon le message d'erreur.
    static func convert(_ sheet: URL, to output: URL, onProgress: @escaping (Double, Double) -> Void) -> String? {
        let box = ProgressBox(onProgress)
        let context = Unmanaged.passRetained(box).toOpaque()
        defer { Unmanaged<ProgressBox>.fromOpaque(context).release() }
        var err = [CChar](repeating: 0, count: 512)
        try? FileManager.default.removeItem(at: output)
        let rc = retrova_chd_create_cd(sheet.path, output.path, { ctx, complete, ratio in
            guard let ctx else { return 1 }
            Unmanaged<ProgressBox>.fromOpaque(ctx).takeUnretainedValue().handler(complete, ratio)
            return 1
        }, context, &err, err.count)
        return rc == 0 ? nil : String(cString: err)
    }

    struct Result { var converted = 0; var savedBytes: Int64 = 0; var errors: [String] = [] }

    /// Convertit chaque .cue/.gdi/.iso complet du dossier en « Dreamcast/<nom>.chd ».
    /// Si tout le dossier a été converti, il est supprimé (pistes .bin comprises).
    static func convertFolder(_ folder: URL, console: Console, progress: @escaping (String) -> Void) -> Result {
        let fm = FileManager.default
        var result = Result()
        guard let e = fm.enumerator(at: folder, includingPropertiesForKeys: nil) else { return result }
        var sheets: [URL] = []
        var otherGames = false
        for case let url as URL in e {
            let ext = url.pathExtension.lowercased()
            if console.chdConvertible.contains(ext) { sheets.append(url) }
            else if console.extensions.contains(ext) && ext != "m3u" { otherGames = true }
        }
        // Un .iso cité par un .cue est une piste, pas un jeu à part
        let referenced = Set(sheets.flatMap { DiscSheet.referencedFiles(in: $0).map { $0.lowercased() } })
        sheets = sheets.filter { !($0.pathExtension.lowercased() == "iso" && referenced.contains($0.lastPathComponent.lowercased())) }

        var allOK = !sheets.isEmpty
        let before = folderSize(folder)
        for sheet in sheets {
            if !DiscSheet.missingFiles(for: sheet).isEmpty { allOK = false; continue }
            let name = sheet.deletingPathExtension().lastPathComponent
            let output = console.gamesDir.appendingPathComponent(name + ".chd")
            if let error = convert(sheet, to: output, onProgress: { complete, _ in
                progress("Conversion CHD — \(name) : \(Int(complete * 100)) %")
            }) {
                allOK = false
                result.errors.append("\(sheet.lastPathComponent) : conversion CHD impossible (\(error)). Le jeu reste dans son format d'origine.")
            } else {
                result.converted += 1
            }
        }
        if allOK && !otherGames {
            let after = sheets.reduce(Int64(0)) { sum, sheet in
                let chd = console.gamesDir.appendingPathComponent(sheet.deletingPathExtension().lastPathComponent + ".chd")
                return sum + ((try? fm.attributesOfItem(atPath: chd.path)[.size] as? Int64) ?? 0)
            }
            result.savedBytes = before - after
            try? fm.removeItem(at: folder)
        }
        progress("")
        return result
    }

    static func folderSize(_ folder: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
