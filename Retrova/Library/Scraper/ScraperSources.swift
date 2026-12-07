import Foundation

/// Réglages du scraper (Réglages › Scraper) ; les mots de passe et clés sont dans le trousseau
enum ScraperSettings {
    static let screenScraperEnabled = "retrova.scraper.ss.enabled"
    static let screenScraperUser = "retrova.scraper.ss.user"
    static let screenScraperDevID = "retrova.scraper.ss.devid"
    static let igdbEnabled = "retrova.scraper.igdb.enabled"
    static let igdbClientID = "retrova.scraper.igdb.clientid"
    static let images = "retrova.scraper.images"
    static let screenshots = "retrova.scraper.screenshots"
    static let videos = "retrova.scraper.videos"
    static let language = "retrova.scraper.language"
    static let onlyMissing = "retrova.scraper.onlyMissing"

    // Comptes du trousseau
    static let screenScraperPasswordAccount = "screenscraper.password"
    static let screenScraperDevPasswordAccount = "screenscraper.devpassword"
    static let igdbSecretAccount = "igdb.secret"

    static func bool(_ key: String, _ fallback: Bool) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? fallback }
    static func string(_ key: String) -> String { UserDefaults.standard.string(forKey: key) ?? "" }

    /// Identifiants développeur de Rétrova chez ScreenScraper : ceux de la version (Info.plist, s'ils y sont) ou ceux
    /// saisis dans les réglages avancés
    static var devID: String {
        let typed = string(screenScraperDevID)
        return typed.isEmpty ? (Bundle.main.object(forInfoDictionaryKey: "ScreenScraperDevID") as? String ?? "") : typed
    }
    static var devPassword: String {
        let typed = Keychain.get(screenScraperDevPasswordAccount)
        return typed.isEmpty ? (Bundle.main.object(forInfoDictionaryKey: "ScreenScraperDevPassword") as? String ?? "") : typed
    }

    /// Langues des textes, dans l'ordre de préférence
    static var languages: [String] { string(language) == "en" ? ["en", "fr"] : ["fr", "en"] }
}

/// Erreurs remontées à l'écran du scraper, en clair
enum ScraperError: Error, Equatable {
    case notFound
    case missingDeveloperKeys
    case badLogin
    case quotaReached
    case busy
    case closed
    case network(String)

    var message: String {
        switch self {
        case .notFound: return "Jeu introuvable"
        case .missingDeveloperKeys: return "Identifiants développeur ScreenScraper absents (Réglages › Scraper › Avancé)"
        case .badLogin: return "Pseudo ou mot de passe ScreenScraper refusé"
        case .quotaReached: return "Quota du jour atteint chez ScreenScraper : avec ton compte, il est plus large"
        case .busy: return "ScreenScraper est saturé, nouvel essai dans un moment"
        case .closed: return "ScreenScraper est fermé pour le moment"
        case .network(let text): return text
        }
    }
}

/// Fichier à télécharger pour une fiche (jaquette, capture, logo, vidéo)
struct ScrapedMedia {
    enum Kind: String { case cover, screenshot, logo, video }
    let kind: Kind
    let url: URL
    let fileExtension: String
}

struct ScrapeResult {
    var metadata: GameMetadata
    var media: [ScrapedMedia]
}

// MARK: - Empreinte CRC32 (reconnaissance d'un jeu par son contenu)

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    /// Empreinte d'un fichier de taille raisonnable (les images disque de plusieurs centaines de Mo sont
    /// reconnues par leur nom et leur taille, plus vite)
    static func file(_ url: URL, maxSize: Int64 = 64 * 1024 * 1024) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        guard size > 0, size <= maxSize else { return nil }
        var crc: UInt32 = 0xFFFFFFFF
        while true {
            guard let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
            chunk.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                for byte in buffer { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
            }
        }
        return String(format: "%08X", crc ^ 0xFFFFFFFF)
    }
}

// MARK: - ScreenScraper

/// ScreenScraper (screenscraper.fr), source principale comme dans ES-DE : sans compte (limité) ou avec le compte
/// personnel du joueur (plus de jeux par jour). Les identifiants développeur sont ceux de Rétrova.
struct ScreenScraperSource {
    let user: String
    let password: String
    let devID: String
    let devPassword: String
    let languages: [String]
    let wantScreenshot: Bool
    let wantVideo: Bool

    /// Régions préférées pour les noms, dates et images
    private static let regions = ["fr", "eu", "wor", "us", "ss", "jp"]

    func scrape(_ game: Game) async throws -> ScrapeResult {
        guard !devID.isEmpty, !devPassword.isEmpty else { throw ScraperError.missingDeveloperKeys }
        guard let system = game.console.screenScraperID else { throw ScraperError.notFound }
        var items = [
            URLQueryItem(name: "devid", value: devID),
            URLQueryItem(name: "devpassword", value: devPassword),
            URLQueryItem(name: "softname", value: "Retrova"),
            URLQueryItem(name: "output", value: "json"),
            URLQueryItem(name: "systemeid", value: String(system)),
            URLQueryItem(name: "romtype", value: "rom"),
            URLQueryItem(name: "romnom", value: game.url.lastPathComponent),
            URLQueryItem(name: "romtaille", value: String(game.size))
        ]
        if !user.isEmpty {
            items.append(URLQueryItem(name: "ssid", value: user))
            items.append(URLQueryItem(name: "sspassword", value: password))
        }
        if !game.inCloud, let crc = CRC32.file(game.url) { items.append(URLQueryItem(name: "crc", value: crc)) }
        var components = URLComponents(string: "https://api.screenscraper.fr/api2/jeuInfos.php")!
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 30

        let (data, response): (Data, URLResponse)
        do { (data, response) = try await URLSession.shared.data(for: request) } catch {
            throw ScraperError.network("Pas de connexion à ScreenScraper")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200: break
        case 404: throw ScraperError.notFound
        case 401, 403: throw dataText(data).localizedCaseInsensitiveContains("dév") || dataText(data).localizedCaseInsensitiveContains("dev")
                ? ScraperError.missingDeveloperKeys : ScraperError.badLogin
        case 423: throw ScraperError.closed
        case 429: throw ScraperError.busy
        case 430, 431: throw ScraperError.quotaReached
        default: throw ScraperError.network("ScreenScraper a répondu \(status)")
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let responseBody = root["response"] as? [String: Any],
              let jeu = responseBody["jeu"] as? [String: Any] else { throw ScraperError.notFound }
        return parse(jeu)
    }

    private func dataText(_ data: Data) -> String { String(data: data, encoding: .utf8) ?? "" }

    private func parse(_ jeu: [String: Any]) -> ScrapeResult {
        var meta = GameMetadata(sources: ["ScreenScraper"])
        meta.title = Self.pickRegion(jeu["noms"])
        meta.summary = pickLanguage(jeu["synopsis"])
        meta.releaseDate = Self.pickRegion(jeu["dates"])
        meta.developer = (jeu["developpeur"] as? [String: Any])?["text"] as? String
        meta.publisher = (jeu["editeur"] as? [String: Any])?["text"] as? String
        meta.players = (jeu["joueurs"] as? [String: Any])?["text"] as? String
        if let note = (jeu["note"] as? [String: Any])?["text"] as? String, let value = Double(note) {
            meta.rating = Int((value / 20 * 100).rounded())
        }
        if let genres = jeu["genres"] as? [[String: Any]] {
            let names = genres.prefix(2).compactMap { pickLanguage($0["noms"]) }
            if !names.isEmpty { meta.genre = names.joined(separator: ", ") }
        }

        var media: [ScrapedMedia] = []
        let list = (jeu["medias"] as? [[String: Any]]) ?? []
        func best(_ types: [String]) -> [String: Any]? {
            for type in types {
                let matching = list.filter { ($0["type"] as? String) == type }
                for region in Self.regions + [""] {
                    if let item = matching.first(where: { region.isEmpty || ($0["region"] as? String) == region }) { return item }
                }
            }
            return nil
        }
        func add(_ kind: ScrapedMedia.Kind, _ types: [String]) {
            guard let item = best(types), let text = item["url"] as? String, let url = URL(string: text) else { return }
            media.append(ScrapedMedia(kind: kind, url: url, fileExtension: (item["format"] as? String) ?? "png"))
        }
        add(.cover, ["box-2D", "box-3D"])
        if wantScreenshot { add(.screenshot, ["ss", "sstitle"]) }
        add(.logo, ["wheel-hd", "wheel"])
        if wantVideo { add(.video, ["video-normalized", "video"]) }
        return ScrapeResult(metadata: meta, media: media)
    }

    private static func pickRegion(_ value: Any?) -> String? {
        guard let list = value as? [[String: Any]] else { return nil }
        for region in regions {
            if let text = list.first(where: { ($0["region"] as? String) == region })?["text"] as? String { return text }
        }
        return list.first?["text"] as? String
    }

    private func pickLanguage(_ value: Any?) -> String? {
        guard let list = value as? [[String: Any]] else { return nil }
        for language in languages {
            if let text = list.first(where: { ($0["langue"] as? String) == language })?["text"] as? String {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return (list.first?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - IGDB

/// IGDB (Twitch), deuxième source : recherche par titre et console. Il faut un identifiant d'application Twitch
/// (Client ID et secret), gratuit pour un usage personnel.
actor IGDBSource {
    static let shared = IGDBSource()
    private var token: (value: String, expires: Date)?

    func scrape(_ game: Game, clientID: String, secret: String, wantScreenshot: Bool) async throws -> ScrapeResult {
        guard !clientID.isEmpty, !secret.isEmpty else { throw ScraperError.notFound }
        guard let platform = game.console.igdbPlatformID else { throw ScraperError.notFound }
        let bearer = try await accessToken(clientID: clientID, secret: secret)
        let title = game.title.replacingOccurrences(of: "\"", with: "")
        let body = """
        search "\(title)"; fields name,summary,first_release_date,total_rating,genres.name,game_modes.name,\
        involved_companies.company.name,involved_companies.developer,involved_companies.publisher,\
        cover.image_id,screenshots.image_id; where platforms = (\(platform)); limit 5;
        """
        var request = URLRequest(url: URL(string: "https://api.igdb.com/v4/games")!)
        request.httpMethod = "POST"
        request.setValue(clientID, forHTTPHeaderField: "Client-ID")
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.httpBody = Data(body.utf8)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { token = nil; throw ScraperError.network("IGDB refuse les identifiants Twitch") }
        if status == 429 { throw ScraperError.busy }
        guard status == 200, let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = Self.closest(list, to: game.title) else { throw ScraperError.notFound }

        var meta = GameMetadata(sources: ["IGDB"])
        meta.title = first["name"] as? String
        meta.summary = (first["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let seconds = first["first_release_date"] as? Double {
            let date = Date(timeIntervalSince1970: seconds)
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            meta.releaseDate = f.string(from: date)
        }
        if let rating = first["total_rating"] as? Double { meta.rating = Int(rating.rounded()) }
        if let genres = first["genres"] as? [[String: Any]] {
            let names = genres.prefix(2).compactMap { $0["name"] as? String }
            if !names.isEmpty { meta.genre = names.joined(separator: ", ") }
        }
        if let modes = first["game_modes"] as? [[String: Any]] {
            let names = modes.compactMap { $0["name"] as? String }
            meta.players = names.contains { $0.localizedCaseInsensitiveContains("multi") || $0.localizedCaseInsensitiveContains("co-op") }
                ? "1+" : (names.isEmpty ? nil : "1")
        }
        if let companies = first["involved_companies"] as? [[String: Any]] {
            meta.developer = companies.first { ($0["developer"] as? Bool) == true }
                .flatMap { ($0["company"] as? [String: Any])?["name"] as? String }
            meta.publisher = companies.first { ($0["publisher"] as? Bool) == true }
                .flatMap { ($0["company"] as? [String: Any])?["name"] as? String }
        }
        var media: [ScrapedMedia] = []
        if let id = (first["cover"] as? [String: Any])?["image_id"] as? String,
           let url = URL(string: "https://images.igdb.com/igdb/image/upload/t_cover_big_2x/\(id).jpg") {
            media.append(ScrapedMedia(kind: .cover, url: url, fileExtension: "jpg"))
        }
        if wantScreenshot, let id = (first["screenshots"] as? [[String: Any]])?.first?["image_id"] as? String,
           let url = URL(string: "https://images.igdb.com/igdb/image/upload/t_screenshot_big/\(id).jpg") {
            media.append(ScrapedMedia(kind: .screenshot, url: url, fileExtension: "jpg"))
        }
        return ScrapeResult(metadata: meta, media: media)
    }

    private func accessToken(clientID: String, secret: String) async throws -> String {
        if let token, token.expires > Date() { return token.value }
        var components = URLComponents(string: "https://id.twitch.tv/oauth2/token")!
        components.queryItems = [URLQueryItem(name: "client_id", value: clientID),
                                 URLQueryItem(name: "client_secret", value: secret),
                                 URLQueryItem(name: "grant_type", value: "client_credentials")]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = json["access_token"] as? String else {
            throw ScraperError.network("IGDB refuse les identifiants Twitch")
        }
        let lifetime = json["expires_in"] as? Double ?? 3600
        token = (value, Date().addingTimeInterval(lifetime - 120))
        return value
    }

    /// Résultat dont le nom ressemble le plus au titre du jeu
    private static func closest(_ list: [[String: Any]], to title: String) -> [String: Any]? {
        let target = normalize(title)
        return list.first { normalize($0["name"] as? String ?? "") == target }
            ?? list.first { normalize($0["name"] as? String ?? "").hasPrefix(target) || target.hasPrefix(normalize($0["name"] as? String ?? "")) }
            ?? list.first
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }
}

// MARK: - Identifiants des consoles chez les sources

extension Console {
    /// Identifiant du système chez ScreenScraper
    var screenScraperID: Int? {
        switch self {
        case .dreamcast: return 23
        case .ps1: return 57
        case .ps2: return 58
        case .psp: return 61
        case .gamecube: return 13
        case .wii: return 16
        case .n64: return 14
        case .nds: return 15
        case .snes, .sfc: return 4
        case .nes, .famicom: return 3
        case .fds: return 106
        case .megadrive, .genesis: return 1
        case .segacd, .megacd: return 20
        case .sega32x: return 19
        case .mastersystem: return 2
        case .gamegear: return 21
        case .pcengine, .tg16: return 31
        case .supergrafx: return 105
        case .pcenginecd, .tgcd: return 114
        case .gba: return 12
        case .gbc: return 10
        case .gb: return 9
        case .neogeo: return 142
        case .cps1: return 6
        case .cps2: return 7
        case .cps3: return 8
        case .naomi: return 56
        case .atomiswave: return 53
        case .arcade: return 75
        }
    }

    /// Identifiant de la plateforme chez IGDB
    var igdbPlatformID: Int? {
        switch self {
        case .dreamcast: return 23
        case .ps1: return 7
        case .ps2: return 8
        case .psp: return 38
        case .gamecube: return 21
        case .wii: return 5
        case .n64: return 4
        case .nds: return 20
        case .snes, .sfc: return 19
        case .nes, .famicom: return 18
        case .fds: return 51
        case .megadrive, .genesis: return 29
        case .segacd, .megacd: return 78
        case .sega32x: return 30
        case .mastersystem: return 64
        case .gamegear: return 35
        case .pcengine, .tg16: return 86
        case .supergrafx: return 128
        case .pcenginecd, .tgcd: return 150
        case .gba: return 24
        case .gbc: return 22
        case .gb: return 33
        case .neogeo: return 80
        case .cps1, .cps2, .cps3, .naomi, .atomiswave, .arcade: return 52
        }
    }
}
