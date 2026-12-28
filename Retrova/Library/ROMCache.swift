import Foundation
import CryptoKit

/// Jeux zippés d'un dossier lié : le jeu est extrait dans le cache de l'app au lancement,
/// le zip d'origine reste intact. On garde les derniers (15 jeux, 4 Go au plus).
enum ROMCache {
    static let limit = 15

    static var directory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ROMs extraites", isDirectory: true)
    }

    enum ExtractError: LocalizedError {
        case failed(String), noROM(String)
        var errorDescription: String? {
            switch self {
            case .failed(let detail): return "Extraction impossible : \(detail)"
            case .noROM(let name): return "\(name) ne contient pas de ROM reconnue."
            }
        }
    }

    static func extract(_ game: Game) throws -> URL {
        let fm = FileManager.default
        let folder = folder(for: game.key)
        if let rom = firstROM(in: folder, console: game.console) {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.path)
            return rom
        }
        try decompress(game.url, into: folder)
        guard let rom = firstROM(in: folder, console: game.console) else {
            try? fm.removeItem(at: folder)
            throw ExtractError.noROM(game.fileName)
        }
        trim()
        return rom
    }

    /// Dossier du cache réservé à un jeu
    static func folder(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined().prefix(20)
        return directory.appendingPathComponent(String(digest), isDirectory: true)
    }

    /// Archive entière, extraite une seule fois ; refaite si l'original a changé
    static func unpack(_ archive: URL, key: String) throws -> URL {
        let fm = FileManager.default
        let folder = folder(for: key + "|contenu")
        let mark = folder.appendingPathComponent(".complet")
        let stamp = "\(archive.lastPathComponent)|\(CloudFile.size(archive))"
        if (try? String(contentsOf: mark, encoding: .utf8)) == stamp {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.path)
            return folder
        }
        do { try decompress(archive, into: folder) } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
        try? stamp.write(to: mark, atomically: true, encoding: .utf8)
        trim()
        return folder
    }

    static func files(in folder: URL) -> [URL] {
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        return (walker?.allObjects as? [URL]) ?? []
    }

    private static func decompress(_ archive: URL, into folder: URL) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if archive.pathExtension.lowercased() == "7z" {
            var buffer = [CChar](repeating: 0, count: 512)
            if Retrova7zExtract(archive.path, folder.path, &buffer, buffer.count) < 0 {
                throw ExtractError.failed(String(cString: buffer))
            }
        } else {
            var message: NSString?
            if RetrovaUnzip(archive.path, folder.path, &message) < 0 {
                throw ExtractError.failed(message.map { String($0) } ?? archive.lastPathComponent)
            }
        }
    }

    private static func firstROM(in folder: URL, console: Console) -> URL? {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in e where console.extensions.contains(url.pathExtension.lowercased()) { return url }
        return nil
    }

    /// Ne garde que les dernières ROM extraites
    private static func trim() {
        let fm = FileManager.default
        let folders = ((try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }
        // Au plus 15 jeux et 4 Go (un jeu sur CD extrait d'un zip pèse vite 700 Mo)
        var total: Int64 = 0
        for (index, folder) in folders.enumerated() {
            total += CHDConverter.folderSize(folder)
            if index >= limit || (index > 0 && total > 4_000_000_000) { try? fm.removeItem(at: folder) }
        }
    }
}

/// Titres complets des jeux d'arcade FBNeo (« mslug » → « Metal Slug - Super Vehicle-001 »),
/// tirés du fichier DAT officiel de FBNeo (Resources/fbneo_titles.tsv : nom, titre, jeu parent, carte).
final class ArcadeTitles {
    static let shared = ArcadeTitles()
    private var titles: [String: String] = [:]
    private var parents: [String: String] = [:]
    private var systems: [String: Console] = [:]

    private init() {
        // FBNeo (Neo Geo, CPS, arcade) puis Naomi / Naomi 2 / Atomiswave (noms MAME, lus par Flycast)
        for resource in ["fbneo_titles", "naomi_titles"] { load(resource) }
    }

    private func load(_ resource: String) {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 2 else { continue }
            let name = String(parts[0])
            titles[name] = String(parts[1])
            if parts.count >= 3, !parts[2].isEmpty { parents[name] = String(parts[2]) }
            if parts.count >= 4, let console = Console(rawValue: String(parts[3])) { systems[name] = console }
        }
    }

    func title(for name: String) -> String? { titles[name] }
    /// Jeux d'une machine : nom de borne et titre
    func all(of hardware: Console) -> [(name: String, title: String)] {
        var list: [(name: String, title: String)] = []
        for (name, console) in systems where console.hardware == hardware {
            if let title = titles[name] { list.append((name: name, title: title)) }
        }
        return list.sorted { $0.name < $1.name }
    }
    func parent(of name: String) -> String? { parents[name] }
    /// Carte d'arcade du jeu : Neo Geo, CPS-1, CPS-2, CPS-3 ou autre arcade
    func system(for name: String) -> Console? { systems[name] }
}
