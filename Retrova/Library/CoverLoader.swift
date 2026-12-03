import UIKit
import CryptoKit

/// Jaquettes automatiques depuis la base libre « libretro-thumbnails » (noms No-Intro / Redump).
/// Mise en cache dans Library/Caches/Jaquettes ; les échecs sont mémorisés pour ne pas réessayer sans cesse.
actor CoverLoader {
    static let shared = CoverLoader()
    private var memory: [String: UIImage] = [:]
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    private let cacheDir: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Jaquettes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    func cover(for game: Game) async -> UIImage? {
        let key = game.key
        if let image = memory[key] { return image }
        if let task = inFlight[key] { return await task.value }
        let task = Task<UIImage?, Never> { await self.load(game) }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image { memory[key] = image }
        return image
    }

    private func cacheFile(_ key: String, miss: Bool) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined().prefix(24)
        return cacheDir.appendingPathComponent(String(digest) + (miss ? ".miss" : ".png"))
    }

    private func load(_ game: Game) async -> UIImage? {
        let hit = cacheFile(game.key, miss: false)
        if let data = try? Data(contentsOf: hit), let image = UIImage(data: data) { return image }
        let miss = cacheFile(game.key, miss: true)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: miss.path),
           let date = attrs[.modificationDate] as? Date, Date().timeIntervalSince(date) < 3 * 24 * 3600 {
            return nil // échec récent : on réessaiera dans quelques jours
        }
        for name in candidates(for: game) {
            guard let url = URL(string: "https://raw.githubusercontent.com/libretro-thumbnails/\(game.console.thumbnailSystem)/master/Named_Boxarts/\(name).png") else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            if let (data, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200,
               let image = UIImage(data: data) {
                try? data.write(to: hit)
                return image
            }
        }
        try? Data().write(to: miss)
        return nil
    }

    /// Noms à essayer : nom du fichier tel quel, puis le titre avec les régions courantes.
    private func candidates(for game: Game) -> [String] {
        let fileBase = game.url.deletingPathExtension().lastPathComponent
        let folderBase = game.url.deletingLastPathComponent().lastPathComponent
        var names = [fileBase, folderBase]
        for region in ["USA", "Europe", "Japan", "France", "USA, Europe"] {
            names.append("\(game.title) (\(region))")
        }
        names.append(game.title)
        var seen = Set<String>()
        return names
            .map(Self.thumbnailName)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .compactMap { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "?#"))) }
    }

    /// libretro-thumbnails remplace ces caractères par « _ »
    static func thumbnailName(_ name: String) -> String {
        var out = name
        for ch in ["&", "*", "/", ":", "`", "<", ">", "?", "\\", "|", "\""] {
            out = out.replacingOccurrences(of: ch, with: "_")
        }
        return out.trimmingCharacters(in: .whitespaces)
    }
}
