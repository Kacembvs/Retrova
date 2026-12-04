import Foundation
import CryptoKit

/// Cartouches zippées d'un dossier lié : la ROM est extraite dans le cache de l'app au lancement
/// (quelques Mo), le zip d'origine reste intact. On garde les 15 dernières.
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
        let digest = SHA256.hash(data: Data(game.key.utf8)).map { String(format: "%02x", $0) }.joined().prefix(20)
        let folder = directory.appendingPathComponent(String(digest), isDirectory: true)
        if let rom = firstROM(in: folder, console: game.console) {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.path)
            return rom
        }
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var message: NSString?
        if game.url.pathExtension.lowercased() == "zip" {
            if RetrovaUnzip(game.url.path, folder.path, &message) < 0 {
                throw ExtractError.failed(message.map { String($0) } ?? game.fileName)
            }
        } else {
            var buffer = [CChar](repeating: 0, count: 512)
            if Retrova7zExtract(game.url.path, folder.path, &buffer, buffer.count) < 0 {
                throw ExtractError.failed(String(cString: buffer))
            }
        }
        guard let rom = firstROM(in: folder, console: game.console) else {
            try? fm.removeItem(at: folder)
            throw ExtractError.noROM(game.fileName)
        }
        trim()
        return rom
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
        for old in folders.dropFirst(limit) { try? fm.removeItem(at: old) }
    }
}

/// Titres complets des jeux d'arcade FBNeo (« mslug » → « Metal Slug - Super Vehicle-001 »),
/// tirés du fichier DAT officiel de FBNeo (Resources/fbneo_titles.tsv : nom, titre, jeu parent).
final class ArcadeTitles {
    static let shared = ArcadeTitles()
    private var titles: [String: String] = [:]
    private var parents: [String: String] = [:]

    private init() {
        guard let url = Bundle.main.url(forResource: "fbneo_titles", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 2 else { continue }
            let name = String(parts[0])
            titles[name] = String(parts[1])
            if parts.count >= 3, !parts[2].isEmpty { parents[name] = String(parts[2]) }
        }
    }

    func title(for name: String) -> String? { titles[name] }
    func parent(of name: String) -> String? { parents[name] }
}
