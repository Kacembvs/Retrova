import UIKit
import CryptoKit
import ImageIO

/// Jaquettes, de la plus proche à la plus lointaine :
/// 1. tes propres images, rangées à côté des jeux (downloaded_images, media, images, boxart…) ;
/// 2. la base libre « libretro-thumbnails », avec une recherche approchante du titre
///    (« 0001 Sonic kid 3 » → « Sonic Kid 3 », « Final Fantasy 5 » → « Final Fantasy V (Japan) ») ;
/// 3. les noms tels quels, en dernier recours.
/// Tout est mis en cache (Library/Caches/Jaquettes) ; les échecs sont mémorisés quelques jours.
actor CoverLoader {
    static let shared = CoverLoader()
    /// Images décodées en mémoire, limitées à ~160 Mo (iOS vide ce cache tout seul si besoin)
    private let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 160 * 1024 * 1024
        return cache
    }()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    /// Images locales par dossier de médias : nom normalisé → fichier
    private var localIndex: [String: [String: URL]] = [:]
    /// Noms des jaquettes libretro par système : nom normalisé → noms exacts
    private var remoteIndex: [String: [String: [String]]] = [:]
    private var remoteIndexFailed: Set<String> = []

    private nonisolated let cacheDir: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Jaquettes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Taille d'affichage : petite vignette (listes) ou grande jaquette (fiche, grille)
    enum Size: Int { case small = 160, row = 240, medium = 420, large = 720 }

    /// Jaquette prête à afficher : fichier lu, réduit et DÉCODÉ hors du fil principal
    /// (un PNG décodé au moment du défilement, c'est ce qui fait saccader une liste).
    func cover(for game: Game, size: Size = .large) async -> UIImage? {
        let key = game.key
        let memoryKey = "\(size.rawValue)|" + key
        if let image = memory.object(forKey: memoryKey as NSString) { return image }
        if let task = inFlight[memoryKey] { return await task.value }
        let task = Task<UIImage?, Never> {
            guard let file = await self.file(for: game) else { return nil }
            return await Self.offActor { Self.decode(file, maxPixel: CGFloat(size.rawValue)) }
        }
        inFlight[memoryKey] = task
        let image = await task.value
        inFlight[memoryKey] = nil
        if let image, let cg = image.cgImage {
            memory.setObject(image, forKey: memoryKey as NSString, cost: cg.bytesPerRow * cg.height)
        }
        return image
    }

    /// Travail bloquant (disque, iCloud, décodage) exécuté hors de l'acteur et du fil principal
    private struct Box<T>: @unchecked Sendable { let value: T }
    private static func offActor<T>(_ work: @escaping () -> T) async -> T {
        let box = Box(value: work)
        return await Task.detached(priority: .utility) { Box(value: box.value()) }.value.value
    }

    /// Lecture et décodage immédiat d'une image, réduite à maxPixel de côté
    nonisolated static func decode(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    private var fileInFlight: [String: Task<URL?, Never>] = [:]

    /// Fichier de la jaquette dans le cache (téléchargée ou copiée une seule fois)
    private func file(for game: Game) async -> URL? {
        let key = game.key
        if let task = fileInFlight[key] { return await task.value }
        let task = Task<URL?, Never> { await self.load(game) }
        fileInFlight[key] = task
        let url = await task.value
        fileInFlight[key] = nil
        return url
    }

    /// Une fiche vient d'arriver : l'ancienne jaquette (ou l'échec mémorisé) est oubliée pour relire la nouvelle
    func forget(_ game: Game) {
        for size in [Size.small, .medium, .large] { memory.removeObject(forKey: "\(size.rawValue)|\(game.key)" as NSString) }
        try? FileManager.default.removeItem(at: cacheFile("v3:" + game.key, miss: false))
        try? FileManager.default.removeItem(at: cacheFile("v3:" + game.key, miss: true))
    }

    private nonisolated func cacheFile(_ key: String, miss: Bool) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined().prefix(24)
        return cacheDir.appendingPathComponent(String(digest) + (miss ? ".miss" : ".png"))
    }

    private func load(_ game: Game) async -> URL? {
        let cacheKey = "v3:" + game.key
        let hit = cacheFile(cacheKey, miss: false)
        if FileManager.default.fileExists(atPath: hit.path) { return hit }

        // 0. Jaquette récupérée par le scraper (Fichiers › Rétrova › downloaded_media › <console> › covers)
        // 1. Images rangées à côté des jeux (réduites une fois, hors de l'acteur)
        if let local = GameMetadataStore.coverFile(for: game) ?? localImage(for: game) {
            let saved = await Self.offActor { () -> Bool in
                guard let image = Self.thumbnail(local), let png = image.pngData() else { return false }
                return (try? png.write(to: hit)) != nil
            }
            if saved { return hit }
        }

        let miss = cacheFile(cacheKey, miss: true)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: miss.path),
           let date = attrs[.modificationDate] as? Date, Date().timeIntervalSince(date) < 3 * 24 * 3600 {
            return nil // échec récent : on réessaiera dans quelques jours
        }

        // 2. Base libretro : nom retrouvé dans l'index (recherche approchante), puis noms tels quels
        let systems: [String]
        switch game.console {
        case .neogeo: systems = ["FBNeo_-_Arcade_Games", "SNK_-_Neo_Geo"]
        case .naomi: systems = ["Sega_-_Naomi", "Sega_-_Naomi_2"]
        case .atomiswave: systems = ["Sammy_-_Atomiswave", "Sega_-_Naomi"]
        default: systems = [game.console.thumbnailSystem]
        }
        for system in systems {
            var names: [String] = []
            if let matched = await bestRemoteName(for: game, system: system) { names.append(matched) }
            names += candidates(for: game)
            var tried = Set<String>()
            for name in names where tried.insert(name).inserted {
                guard let encoded = Self.thumbnailName(name).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "?#"))),
                      let url = URL(string: "https://raw.githubusercontent.com/libretro-thumbnails/\(system)/master/Named_Boxarts/\(encoded).png") else { continue }
                var request = URLRequest(url: url)
                request.timeoutInterval = 12
                if let (data, response) = try? await URLSession.shared.data(for: request),
                   (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty,
                   (try? data.write(to: hit)) != nil {
                    return hit
                }
            }
        }
        try? Data().write(to: miss)
        return nil
    }

    // MARK: Images locales

    private static let mediaFolders: Set<String> = ["downloadedimages", "media", "images", "boxart", "boxarts", "covers",
                                                    "box2dfront", "boxfront", "thumbnails", "namedboxarts", "mixart"]

    private func localImage(for game: Game) -> URL? {
        let root = game.consoleRoot.standardizedFileURL.path
        var dir = game.url.deletingLastPathComponent().standardizedFileURL
        let keys = [Self.normalizeLocal(game.url.deletingPathExtension().lastPathComponent), Self.normalize(game.title)]
        // Du dossier du jeu jusqu'à la racine de la console
        for _ in 0..<6 {
            for media in mediaDirs(in: dir) {
                let index = localIndex(for: media)
                for key in keys { if let url = index[key] { return url } }
            }
            if dir.path == root || dir.path.count <= root.count { break }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }

    private var mediaDirCache: [String: [URL]] = [:]
    private func mediaDirs(in dir: URL) -> [URL] {
        if let cached = mediaDirCache[dir.path] { return cached }
        let found = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
            .filter { Self.mediaFolders.contains($0.lastPathComponent.lowercased().filter { $0.isLetter || $0.isNumber }) }
        mediaDirCache[dir.path] = found
        return found
    }

    private func localIndex(for media: URL) -> [String: URL] {
        if let cached = localIndex[media.path] { return cached }
        var index: [String: URL] = [:]
        if let e = FileManager.default.enumerator(at: media, includingPropertiesForKeys: nil, options: []) {
            for case let raw as URL in e {
                if e.level > 3 { e.skipDescendants(); continue }
                let url = CloudFile.realURL(raw)
                guard ["png", "jpg", "jpeg", "webp"].contains(url.pathExtension.lowercased()) else { continue }
                let key = Self.normalizeLocal(url.deletingPathExtension().lastPathComponent)
                if index[key] == nil { index[key] = url }
            }
        }
        localIndex[media.path] = index
        return index
    }

    /// Réduit l'image (une jaquette n'a pas besoin de 2000 pixels) ; télécharge depuis iCloud si besoin
    nonisolated private static func thumbnail(_ url: URL) -> UIImage? {
        if CloudFile.isInCloud(url) { try? CloudFile.download(url, cancellation: CloudFile.Cancellation()) }
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 600
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        guard scale < 1 else { return image }
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    // MARK: Index des jaquettes libretro (recherche approchante)

    private var indexDir: URL { cacheDir.appendingPathComponent("Index", isDirectory: true) }

    private func loadRemoteIndex(_ system: String) async -> [String: [String]]? {
        if let index = remoteIndex[system] { return index }
        if remoteIndexFailed.contains(system) { return nil }
        try? FileManager.default.createDirectory(at: indexDir, withIntermediateDirectories: true)
        let file = indexDir.appendingPathComponent(system + ".txt")
        var names: [String] = []
        if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
           let date = attrs[.modificationDate] as? Date, Date().timeIntervalSince(date) < 14 * 24 * 3600,
           let text = try? String(contentsOf: file, encoding: .utf8) {
            names = text.split(separator: "\n").map(String.init)
        } else if let fetched = await fetchRemoteNames(system) {
            names = fetched
            try? names.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        } else {
            remoteIndexFailed.insert(system)
            return nil
        }
        var index: [String: [String]] = [:]
        var byFirst: [String: [String: [String]]] = [:]
        for name in names {
            let key = Self.normalize(name)
            index[key, default: []].append(name)
            if let first = key.split(separator: " ").first { byFirst[String(first), default: [:]][key, default: []].append(name) }
        }
        remoteIndex[system] = index
        firstWordIndex[system] = byFirst
        return index
    }
    private var firstWordIndex: [String: [String: [String: [String]]]] = [:]

    /// Liste des jaquettes du dépôt (2 requêtes à l'API GitHub, puis cache de 14 jours)
    private func fetchRemoteNames(_ system: String) async -> [String]? {
        struct Tree: Decodable { struct Entry: Decodable { let path: String; let type: String; let sha: String }; let tree: [Entry] }
        func get(_ url: String) async -> Tree? {
            guard let url = URL(string: url) else { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try? JSONDecoder().decode(Tree.self, from: data)
        }
        guard let top = await get("https://api.github.com/repos/libretro-thumbnails/\(system)/git/trees/master"),
              let boxarts = top.tree.first(where: { $0.path == "Named_Boxarts" }),
              let list = await get("https://api.github.com/repos/libretro-thumbnails/\(system)/git/trees/\(boxarts.sha)") else { return nil }
        return list.tree.filter { $0.type == "blob" && $0.path.hasSuffix(".png") }.map { String($0.path.dropLast(4)) }
    }

    /// Dépôts libretro d'un jeu (l'arcade cherche dans plusieurs)
    nonisolated static func libretroSystems(for console: Console) -> [String] {
        switch console {
        case .neogeo: return ["FBNeo_-_Arcade_Games", "SNK_-_Neo_Geo"]
        case .naomi: return ["Sega_-_Naomi", "Sega_-_Naomi_2"]
        case .atomiswave: return ["Sammy_-_Atomiswave", "Sega_-_Naomi"]
        default: return [console.thumbnailSystem]
        }
    }

    /// Nom exact du jeu dans la base libretro (même nom pour les jaquettes, captures, écrans-titres et la base
    /// d'informations libretro-database) : pour le scraper sans clé
    func libretroMatch(for game: Game) async -> (system: String, name: String)? {
        for system in Self.libretroSystems(for: game.console) {
            if let name = await bestRemoteName(for: game, system: system) { return (system, name) }
        }
        return nil
    }

    private func bestRemoteName(for game: Game, system: String) async -> String? {
        guard let index = await loadRemoteIndex(system) else { return nil }
        var queries = [Self.normalize(game.title)]
        if let arcade = game.arcadeName, let full = ArcadeTitles.shared.title(for: arcade) { queries.insert(Self.normalize(full), at: 0) }
        for query in queries where !query.isEmpty {
            if let names = index[query] { return Self.preferred(names) }
        }
        // Approchant : mêmes mots (ordre libre), mêmes numéros
        guard let query = queries.last, let first = query.split(separator: " ").first,
              let candidates = firstWordIndex[system]?[String(first)] else { return nil }
        let words = Set(query.split(separator: " ").map(String.init))
        let digits = words.filter { $0.allSatisfy(\.isNumber) }
        var best: (score: Double, names: [String])?
        for (key, names) in candidates {
            let other = Set(key.split(separator: " ").map(String.init))
            guard other.filter({ $0.allSatisfy(\.isNumber) }) == digits else { continue }
            let score = Double(words.intersection(other).count) / Double(words.union(other).count)
            if score > (best?.score ?? 0) { best = (score, names) }
        }
        if let best, best.score >= 0.6 { return Self.preferred(best.names) }
        return nil
    }

    /// Parmi les variantes d'un jeu, on préfère l'Europe / la France, puis les USA, puis le Japon
    private static func preferred(_ names: [String]) -> String? {
        for region in ["(France)", "(Europe)", "(USA, Europe)", "(USA)", "(World)", "(Japan)"] {
            if let name = names.first(where: { $0.contains(region) }) { return name }
        }
        return names.min { $0.count < $1.count }
    }

    // MARK: Noms

    /// Titre comparable : minuscules, sans régions ni parenthèses, chiffres romains → arabes, « The » ignoré
    static func normalize(_ raw: String) -> String {
        var name = raw.lowercased()
        name = name.replacingOccurrences(of: "\\([^)]*\\)|\\[[^\\]]*\\]", with: " ", options: .regularExpression)
        name = name.replacingOccurrences(of: "&", with: " and ")
        name = name.replacingOccurrences(of: ", the", with: " ")
        name = name.map { $0.isLetter || $0.isNumber ? $0 : " " }.reduce(into: "") { $0.append($1) }
        let roman = ["ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6", "vii": "7", "viii": "8", "ix": "9", "x": "10"]
        let words = name.split(separator: " ").map { roman[String($0)] ?? String($0) }.filter { $0 != "the" }
        return words.joined(separator: " ")
    }

    /// Nom d'une image locale : sans les suffixes des lanceurs (« -image », « -thumb »…)
    static func normalizeLocal(_ raw: String) -> String {
        var name = raw
        for suffix in ["-image", "-thumb", "-boxart", "-box", "-cover", "-marquee", "-screenshot", "-snap", "-mix", "-fanart"] {
            if name.lowercased().hasSuffix(suffix) { name = String(name.dropLast(suffix.count)) }
        }
        return normalize(Game.stripNumbering(name))
    }

    /// Noms à essayer en dernier recours : nom du fichier tel quel, puis le titre avec les régions courantes
    private func candidates(for game: Game) -> [String] {
        if let arcade = game.arcadeName {
            var names: [String] = []
            if let full = ArcadeTitles.shared.title(for: arcade) { names.append(full) }
            if let parent = ArcadeTitles.shared.parent(of: arcade), let full = ArcadeTitles.shared.title(for: parent) { names.append(full) }
            return names
        }
        var names = [game.url.deletingPathExtension().lastPathComponent]
        for region in ["USA", "Europe", "Japan"] { names.append("\(game.title) (\(region))") }
        names.append(game.title)
        return names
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
