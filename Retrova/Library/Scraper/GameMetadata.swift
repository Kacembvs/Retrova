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

/// Fiche d'un jeu récupérée par le scraper (ScreenScraper, IGDB…). Les textes vont dans
/// gamelists/<système>/gamelist.xml et les médias dans downloaded_media/<système>/<type>/, comme ES-DE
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
    /// Fichiers des images et de la vidéo, relatifs à downloaded_media/<système> (« covers/Ape Escape.png ») ;
    /// retrouvés d'après le nom du jeu, comme ES-DE, et non écrits dans gamelist.xml
    var cover: String?
    var screenshot: String?
    var logo: String?
    var video: String?
    var titleScreen: String?
    var backCover: String?
    var box3D: String?
    var mixImage: String?
    var physicalMedia: String?
    var fanArt: String?
    var manual: String?
    var updated = Date()
    /// Modifiée à la main : un nouveau scraping ne l'écrase jamais
    var userEdited = false

    var mediaFiles: [String] {
        [cover, screenshot, logo, video, titleScreen, backCover, box3D, mixImage, physicalMedia, fanArt, manual].compactMap { $0 }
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
        case .mixImage: return mixImage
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
        case .mixImage: mixImage = name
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
