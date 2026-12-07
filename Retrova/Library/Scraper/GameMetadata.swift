import SwiftUI
import Security
import CryptoKit

/// Mots de passe et clés des sources de scraping. Rangés dans un fichier privé de l'appli (Application Support,
/// chiffré par iOS tant que l'iPhone est verrouillé, invisible dans Fichiers) et gardés en mémoire : le trousseau
/// d'iOS répondait en plusieurs secondes sur une appli re-signée (AltStore), et chaque lecture figeait l'écran.
/// Les anciennes valeurs du trousseau sont reprises une fois, hors du fil principal.
enum Keychain {
    private static let lock = NSLock()
    private static var values: [String: String]?

    private static var file: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return folder.appendingPathComponent("scraper-secrets.plist")
    }

    private static func load() -> [String: String] {
        if let values { return values }
        let loaded = (try? Data(contentsOf: file)).flatMap { try? PropertyListDecoder().decode([String: String].self, from: $0) }
        values = loaded ?? [:]
        if loaded == nil { migrateFromKeychain() }
        return values ?? [:]
    }

    static func get(_ account: String) -> String {
        lock.lock(); defer { lock.unlock() }
        return load()[account] ?? ""
    }

    static func set(_ value: String, for account: String) {
        lock.lock()
        var current = load()
        if value.isEmpty { current[account] = nil } else { current[account] = value }
        values = current
        lock.unlock()
        save(current)
    }

    private static func save(_ snapshot: [String: String]) {
        DispatchQueue.global(qos: .utility).async {
            let url = file
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let data = try? PropertyListEncoder().encode(snapshot) else { return }
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// Reprise des valeurs saisies avec les builds 159 à 163 (trousseau), en arrière-plan
    private static func migrateFromKeychain() {
        let accounts = [ScraperSettings.screenScraperPasswordAccount, ScraperSettings.screenScraperDevPasswordAccount,
                        ScraperSettings.gamesDBKeyAccount, ScraperSettings.igdbSecretAccount]
        DispatchQueue.global(qos: .utility).async {
            var found: [String: String] = [:]
            for account in accounts {
                let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.retrova.scraper",
                                              kSecAttrAccount: account, kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
                var result: CFTypeRef?
                if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
                   let text = String(data: data, encoding: .utf8), !text.isEmpty {
                    found[account] = text
                }
            }
            lock.lock()
            var merged = values ?? [:]
            for (key, value) in found where merged[key] == nil { merged[key] = value }
            values = merged
            lock.unlock()
            save(merged)
            if !found.isEmpty { Task { @MainActor in ScraperSecrets.shared.reload() } }
        }
    }
}

/// Fiche d'un jeu récupérée par le scraper (ScreenScraper, IGDB…), rangée dans Fichiers › Rétrova › Fiches
struct GameMetadata: Codable, Equatable {
    var title: String?
    var summary: String?
    /// Source du résumé quand elle demande d'être citée (« Wikipédia »)
    var summarySource: String?
    /// Note sur 100
    var rating: Int?
    var releaseDate: String?
    var players: String?
    var genre: String?
    var developer: String?
    var publisher: String?
    /// Sources qui ont fourni la fiche (« ScreenScraper », « IGDB »)
    var sources: [String] = []
    /// Fichiers des images et de la vidéo, relatifs au dossier de la console dans Fiches
    var cover: String?
    var screenshot: String?
    var logo: String?
    var video: String?
    var titleScreen: String?
    var backCover: String?
    var box3D: String?
    var physicalMedia: String?
    var fanArt: String?
    var manual: String?
    var updated = Date()
    /// Modifiée à la main : un nouveau scraping ne l'écrase jamais
    var userEdited = false

    var mediaFiles: [String] {
        [cover, screenshot, logo, video, titleScreen, backCover, box3D, physicalMedia, fanArt, manual].compactMap { $0 }
    }

    /// Fichier d'un type de média
    func file(_ kind: ScrapedMedia.Kind) -> String? {
        switch kind {
        case .cover: return cover
        case .screenshot: return screenshot
        case .logo: return logo
        case .video: return video
        case .titleScreen: return titleScreen
        case .backCover: return backCover
        case .box3D: return box3D
        case .physicalMedia: return physicalMedia
        case .fanArt: return fanArt
        case .manual: return manual
        }
    }

    mutating func setFile(_ kind: ScrapedMedia.Kind, _ name: String?) {
        switch kind {
        case .cover: cover = name
        case .screenshot: screenshot = name
        case .logo: logo = name
        case .video: video = name
        case .titleScreen: titleScreen = name
        case .backCover: backCover = name
        case .box3D: box3D = name
        case .physicalMedia: physicalMedia = name
        case .fanArt: fanArt = name
        case .manual: manual = name
        }
    }

    var isEmpty: Bool { summary == nil && genre == nil && cover == nil && developer == nil && releaseDate == nil }

    /// Source de chaque information (« genre » → « TheGamesDB », « cover » → « IGDB »…), montrée pendant le
    /// scraping et gardée dans la fiche
    var origins: [String: String]?

    func origin(_ field: String) -> String? { origins?[field] }

    /// Marque toutes les informations présentes comme venant de cette source
    mutating func stamp(_ source: String) {
        var map = origins ?? [:]
        let present: [(String, Bool)] = [
            ("title", title != nil), ("summary", summary != nil), ("rating", rating != nil),
            ("releaseDate", releaseDate != nil), ("players", players != nil), ("genre", genre != nil),
            ("developer", developer != nil), ("publisher", publisher != nil)
        ]
        for (field, has) in present where has && map[field] == nil { map[field] = source }
        origins = map
    }

    /// Complète les champs vides avec ceux d'une autre source (et retient d'où vient chaque ajout)
    mutating func fill(from other: GameMetadata) {
        var map = origins ?? [:]
        func take<T>(_ mine: inout T?, _ theirs: T?, _ field: String) {
            guard mine == nil, let theirs else { return }
            mine = theirs
            if let source = other.origins?[field] ?? other.sources.first { map[field] = source }
        }
        take(&title, other.title, "title")
        if summary == nil, other.summary != nil { summarySource = other.summarySource }
        take(&summary, other.summary, "summary")
        take(&rating, other.rating, "rating")
        take(&releaseDate, other.releaseDate, "releaseDate")
        take(&players, other.players, "players")
        take(&genre, other.genre, "genre")
        take(&developer, other.developer, "developer")
        take(&publisher, other.publisher, "publisher")
        for kind in ScrapedMedia.Kind.allCases where file(kind) == nil {
            if let theirs = other.file(kind) {
                setFile(kind, theirs)
                if let source = other.origins?[kind.rawValue] { map[kind.rawValue] = source }
            }
        }
        for source in other.sources where !sources.contains(source) { sources.append(source) }
        origins = map
    }

    /// « 2001-05-11 » → « 11/05/2001 » ; « 2001 » reste « 2001 »
    var releaseDisplay: String? {
        guard let raw = releaseDate else { return nil }
        let parts = raw.prefix(10).split(separator: "-")
        if parts.count == 3 { return "\(parts[2])/\(parts[1])/\(parts[0])" }
        return String(raw.prefix(4))
    }

    var ratingDisplay: String? { rating.map { String(format: "%.1f / 5", Double($0) / 20) } }
}

/// Fiches des jeux : lues à la demande et gardées en mémoire ; un jeu scrapé redessine les écrans qui l'affichent
@MainActor
final class GameMetadataStore: ObservableObject {
    static let shared = GameMetadataStore()

    @Published private(set) var revision = 0
    private var cache: [String: GameMetadata?] = [:]
    /// Noms des fiches présentes, lus une fois dans les dossiers : savoir si un jeu a une fiche ne lit plus
    /// aucun fichier (avant, chaque jeu de la bibliothèque était lu sur le disque à l'ouverture des réglages)
    private var index: Set<String>?

    private func existing() -> Set<String> {
        if let index { return index }
        HangDetector.mark("Index des fiches")
        var names = Set<String>()
        let fm = FileManager.default
        for folder in (try? fm.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? [] {
            for file in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where file.hasSuffix(".json") {
                names.insert(folder.lastPathComponent + "/" + file)
            }
        }
        index = names
        return names
    }

    /// Nom de la fiche de chaque jeu, calculé une seule fois par jeu
    private var indexKeys: [String: String] = [:]

    private func indexKey(_ game: Game) -> String {
        if let known = indexKeys[game.key] { return known }
        let value = game.console.folderName + "/" + Self.baseName(for: game) + ".json"
        indexKeys[game.key] = value
        return value
    }

    nonisolated static var root: URL { Storage.documents.appendingPathComponent("Fiches", isDirectory: true) }

    nonisolated static func folder(for console: Console) -> URL {
        Storage.documents.appendingPathComponent("Fiches", isDirectory: true)
            .appendingPathComponent(console.folderName, isDirectory: true)
    }

    /// Nom de fichier lisible et unique : « Crazy Taxi 2 (Europe)-3fa2c1 »
    nonisolated static func baseName(for game: Game) -> String {
        let stem = game.url.deletingPathExtension().lastPathComponent
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "_")
        // 3 premiers octets de l'empreinte, en hexadécimal (même résultat qu'avant, sans 32 conversions de texte)
        let digits = Array("0123456789abcdef")
        var digest = ""
        for byte in SHA256.hash(data: Data(game.key.utf8)).prefix(3) {
            digest.append(digits[Int(byte >> 4)])
            digest.append(digits[Int(byte & 0x0F)])
        }
        return "\(stem.prefix(80))-\(digest)"
    }

    nonisolated static func jsonURL(for game: Game) -> URL {
        folder(for: game.console).appendingPathComponent(baseName(for: game) + ".json")
    }

    func metadata(for game: Game) -> GameMetadata? {
        if let cached = cache[game.key] { return cached }
        guard existing().contains(indexKey(game)) else { return nil }
        let value = (try? Data(contentsOf: Self.jsonURL(for: game))).flatMap { try? Self.decoder.decode(GameMetadata.self, from: $0) }
        cache[game.key] = value
        return value
    }

    func hasMetadata(_ game: Game) -> Bool {
        if let cached = cache[game.key] { return cached != nil }
        return existing().contains(indexKey(game))
    }

    func save(_ metadata: GameMetadata, for game: Game) {
        let url = Self.jsonURL(for: game)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? Self.encoder.encode(metadata) { try? data.write(to: url, options: .atomic) }
        cache[game.key] = metadata
        index?.insert(indexKey(game))
        revision += 1
    }

    func remove(_ game: Game) {
        guard let meta = metadata(for: game) else { return }
        let folder = Self.folder(for: game.console)
        for file in meta.mediaFiles {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
        try? FileManager.default.removeItem(at: Self.jsonURL(for: game))
        cache[game.key] = .some(nil)
        index?.remove(indexKey(game))
        revision += 1
    }

    /// Efface toutes les fiches et leurs images (Réglages › Scraper › Avancé)
    func removeAll() {
        try? FileManager.default.removeItem(at: Self.root)
        cache.removeAll()
        index = []
        revision += 1
    }

    func mediaURL(_ file: String?, console: Console) -> URL? {
        guard let file else { return nil }
        let url = Self.folder(for: console).appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Jaquette scrapée, lue par CoverLoader avant toute autre (hors acteur principal : lecture directe du JSON)
    nonisolated static func coverFile(for game: Game) -> URL? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: jsonURL(for: game)),
              let meta = try? decoder.decode(GameMetadata.self, from: data), let cover = meta.cover else { return nil }
        let url = folder(for: game.console).appendingPathComponent(cover)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
