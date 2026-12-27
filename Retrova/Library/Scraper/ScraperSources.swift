import Foundation
import CryptoKit

/// Réglages du scraper, calqués sur ceux d'ES-DE (Réglages › Scraper) ; mots de passe et clés dans le trousseau
enum ScraperSettings {
    // Sources
    static let screenScraperEnabled = "retrova.scraper.ss.enabled"
    static let screenScraperUser = "retrova.scraper.ss.user"
    static let screenScraperDevID = "retrova.scraper.ss.devid"
    static let gamesDBEnabled = "retrova.scraper.tgdb.enabled"
    static let igdbEnabled = "retrova.scraper.igdb.enabled"
    static let igdbClientID = "retrova.scraper.igdb.clientid"
    // Quels jeux, comment
    static let filter = "retrova.scraper.filter"
    static let overwrite = "retrova.scraper.overwrite"
    static let region = "retrova.scraper.region"
    static let regionFallback = "retrova.scraper.regionFallback"
    static let language = "retrova.scraper.language"
    static let hashSearch = "retrova.scraper.hashSearch"
    static let hashMaxSize = "retrova.scraper.hashMaxSize"
    static let convertUnderscores = "retrova.scraper.convertUnderscores"
    static let retries = "retrova.scraper.retries"
    /// Source principale (« ScreenScraper », « TheGamesDB », « IGDB », « libretro ») et complément par les autres
    static let primarySource = "retrova.scraper.primary"
    static let completeWithOthers = "retrova.scraper.completeWithOthers"

    // Comptes du trousseau
    static let screenScraperPasswordAccount = "screenscraper.password"
    static let screenScraperDevPasswordAccount = "screenscraper.devpassword"
    static let gamesDBKeyAccount = "thegamesdb.apikey"
    static let igdbSecretAccount = "igdb.secret"

    static func bool(_ key: String, _ fallback: Bool) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? fallback }
    static func string(_ key: String) -> String { UserDefaults.standard.string(forKey: key) ?? "" }
    static func double(_ key: String, _ fallback: Double) -> Double { UserDefaults.standard.object(forKey: key) as? Double ?? fallback }

    /// Contenu à récupérer (comme « CONTENT SETTINGS » d'ES-DE)
    enum Content: String, CaseIterable {
        case names, ratings, descriptions, releaseDates, developers, publishers, genres, players
        case videos, screenshots, titleScreens, covers, backCovers, marquees, box3D, mixImages, physicalMedia, fanArt, manuals

        var key: String { "retrova.scraper.content." + rawValue }
        var title: String {
            switch self {
            case .names: return "Noms des jeux"
            case .ratings: return "Notes"
            case .descriptions: return "Descriptions"
            case .releaseDates: return "Dates de sortie"
            case .developers: return "Développeurs"
            case .publishers: return "Éditeurs"
            case .genres: return "Genres"
            case .players: return "Joueurs"
            case .videos: return "Vidéos"
            case .screenshots: return "Captures d'écran"
            case .titleScreens: return "Écrans-titres"
            case .covers: return "Jaquettes"
            case .backCovers: return "Dos des boîtes"
            case .marquees: return "Logos (marquees)"
            case .box3D: return "Boîtes en 3D"
            case .mixImages: return "Images « mix » (jaquette + capture + support)"
            case .physicalMedia: return "Supports (disque, cartouche)"
            case .fanArt: return "Fan art"
            case .manuals: return "Manuels"
            }
        }
        /// Valeurs par défaut d'ES-DE : tout sauf les manuels ; vidéos désactivées ici (place sur l'iPhone)
        var defaultOn: Bool { self != .manuals && self != .videos && self != .fanArt }
        var isOn: Bool { ScraperSettings.bool(key, defaultOn) }

        var media: ScrapedMedia.Kind? {
            switch self {
            case .videos: return .video
            case .screenshots: return .screenshot
            case .titleScreens: return .titleScreen
            case .covers: return .cover
            case .backCovers: return .backCover
            case .marquees: return .logo
            case .box3D: return .box3D
            case .mixImages: return .mixImage
            case .physicalMedia: return .physicalMedia
            case .fanArt: return .fanArt
            case .manuals: return .manual
            default: return nil
            }
        }
    }

    static func wants(_ kind: ScrapedMedia.Kind) -> Bool {
        Content.allCases.first { $0.media == kind }?.isOn ?? false
    }

    /// Identifiants développeur de Rétrova chez ScreenScraper : ceux de la version (Info.plist) ou ceux saisis
    static var devID: String {
        let typed = string(screenScraperDevID)
        return typed.isEmpty ? (Bundle.main.object(forInfoDictionaryKey: "ScreenScraperDevID") as? String ?? "") : typed
    }
    static var devPassword: String {
        let typed = Keychain.get(screenScraperDevPasswordAccount)
        return typed.isEmpty ? (Bundle.main.object(forInfoDictionaryKey: "ScreenScraperDevPassword") as? String ?? "") : typed
    }
    static var gamesDBKey: String {
        let typed = Keychain.get(gamesDBKeyAccount)
        return typed.isEmpty ? (Bundle.main.object(forInfoDictionaryKey: "TheGamesDBApiKey") as? String ?? "") : typed
    }

    /// Régions dans l'ordre (ES-DE : la région choisie, puis monde, USA, ScreenScraper, Europe, Japon)
    static var regions: [String] {
        let chosen = string(region).isEmpty ? "eu" : string(region)
        guard bool(regionFallback, true) else { return [chosen] }
        var list = [chosen]
        for fallback in ["wor", "us", "ss", "eu", "jp", "cus"] where !list.contains(fallback) { list.append(fallback) }
        return list
    }

    /// Langues des textes (ES-DE : la langue choisie, puis l'anglais, puis monde)
    static var languages: [String] {
        let chosen = string(language).isEmpty ? "fr" : string(language)
        var list = [chosen]
        for fallback in ["en", "wor"] where !list.contains(fallback) { list.append(fallback) }
        return list
    }

    /// Nom recherché, comme ES-DE : titre nettoyé (sans parenthèses), nom court de la ROM pour l'arcade
    static func searchName(_ game: Game) -> String {
        var name = game.arcadeName ?? game.title
        if bool(convertUnderscores, true) { name = name.replacingOccurrences(of: "_", with: " ") }
        return name.trimmingCharacters(in: .whitespaces)
    }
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

/// Fichier à télécharger pour une fiche
struct ScrapedMedia {
    enum Kind: String, CaseIterable {
        case cover, screenshot, logo, video, titleScreen, backCover, box3D, mixImage, physicalMedia, fanArt, manual
    }
    let kind: Kind
    let url: URL
    let fileExtension: String
    /// Source qui l'a fourni (rempli par le service)
    var source = ""
}

struct ScrapeResult {
    var metadata: GameMetadata
    var media: [ScrapedMedia]
    /// Demandes restantes aujourd'hui chez ScreenScraper (si la réponse le dit)
    var remainingToday: Int?
}

// MARK: - Empreinte MD5 (comme ES-DE)

enum FileHash {
    /// MD5 d'un fichier jusqu'à la taille maximale réglée (au-delà, recherche par nom et taille)
    static func md5(_ url: URL, maxSize: Int64) -> String? {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        guard size > 0, size <= maxSize, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = Insecure.MD5()
        while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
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

    /// Types de médias ScreenScraper, par ordre de préférence
    private static let mediaTypes: [ScrapedMedia.Kind: [String]] = [
        .cover: ["box-2D"], .backCover: ["box-2D-back"], .box3D: ["box-3D"], .mixImage: ["mixrbv2", "mixrbv1"], .physicalMedia: ["support-2D"],
        .screenshot: ["ss"], .titleScreen: ["sstitle"], .logo: ["wheel-hd", "wheel"], .fanArt: ["fanart"],
        .video: ["video-normalized", "video"], .manual: ["manuel"]
    ]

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
            URLQueryItem(name: "romnom", value: ScraperSettings.searchName(game))
        ]
        if ScraperSettings.bool(ScraperSettings.hashSearch, true), !game.inCloud {
            let maxSize = Int64(ScraperSettings.double(ScraperSettings.hashMaxSize, 160)) * 1024 * 1024
            if let md5 = FileHash.md5(game.url, maxSize: maxSize) {
                items.append(URLQueryItem(name: "md5", value: md5))
                items.append(URLQueryItem(name: "romtaille", value: String(game.size)))
            }
        }
        if !user.isEmpty, !password.isEmpty {
            items.append(URLQueryItem(name: "ssid", value: user))
            items.append(URLQueryItem(name: "sspassword", value: password))
        }
        var components = URLComponents(string: "https://api.screenscraper.fr/api2/jeuInfos.php")!
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 30

        let (data, response): (Data, URLResponse)
        do { (data, response) = try await URLSession.shared.data(for: request) } catch {
            throw ScraperError.network("Pas de connexion à ScreenScraper")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(data: data, encoding: .utf8) ?? ""
        ScraperLog.write("ScreenScraper « \(ScraperSettings.searchName(game)) » (\(game.console.name)) : code \(status)"
                         + (status == 200 ? "" : " — " + ScraperLog.snippet(data)))
        switch status {
        case 200: break
        case 404: throw ScraperError.notFound
        case 401, 403:
            throw text.localizedCaseInsensitiveContains("dev") ? ScraperError.missingDeveloperKeys : ScraperError.badLogin
        case 423: throw ScraperError.closed
        case 429: throw ScraperError.busy
        case 430, 431: throw ScraperError.quotaReached
        default: throw ScraperError.network("ScreenScraper a répondu \(status)")
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = root["response"] as? [String: Any],
              let jeu = body["jeu"] as? [String: Any] else { throw ScraperError.notFound }
        var result = parse(jeu)
        if let user = body["ssuser"] as? [String: Any],
           let today = Int("\(user["requeststoday"] ?? "")"), let maximum = Int("\(user["maxrequestsperday"] ?? "")"), maximum > 0 {
            result.remainingToday = max(0, maximum - today)
        }
        return result
    }

    private func parse(_ jeu: [String: Any]) -> ScrapeResult {
        let regions = ScraperSettings.regions
        let languages = ScraperSettings.languages
        var meta = GameMetadata(sources: ["ScreenScraper"])
        meta.title = Self.pick(jeu["noms"], key: "region", order: regions)
        meta.summary = Self.pick(jeu["synopsis"], key: "langue", order: languages)
        meta.releaseDate = Self.pick(jeu["dates"], key: "region", order: regions)
        meta.developer = Self.text(jeu["developpeur"])
        meta.publisher = Self.text(jeu["editeur"])
        meta.players = Self.text(jeu["joueurs"])
        if let note = Self.text(jeu["note"]), let value = Double(note) { meta.rating = Int((value / 20 * 100).rounded()) }
        if let genres = jeu["genres"] as? [[String: Any]] {
            let names = genres.prefix(2).compactMap { Self.pick($0["noms"], key: "langue", order: languages) }
            if !names.isEmpty { meta.genre = names.joined(separator: ", ") }
        }

        var media: [ScrapedMedia] = []
        let list = (jeu["medias"] as? [[String: Any]]) ?? []
        for kind in ScrapedMedia.Kind.allCases {
            guard let types = Self.mediaTypes[kind] else { continue }
            for type in types {
                let matching = list.filter { ($0["type"] as? String) == type }
                guard !matching.isEmpty else { continue }
                // Vidéos et fan art n'ont pas de région : la première ; sinon région préférée, puis la première venue
                let item = regions.lazy.compactMap { region in matching.first { ($0["region"] as? String) == region } }.first
                    ?? matching.first
                if let item, let text = item["url"] as? String, let url = URL(string: text) {
                    media.append(ScrapedMedia(kind: kind, url: url, fileExtension: (item["format"] as? String) ?? "png"))
                    break
                }
            }
        }
        return ScrapeResult(metadata: meta, media: media, remainingToday: nil)
    }

    private static func text(_ value: Any?) -> String? {
        guard let dict = value as? [String: Any], let text = dict["text"] as? String, !text.isEmpty else { return nil }
        return text
    }

    private static func pick(_ value: Any?, key: String, order: [String]) -> String? {
        guard let list = value as? [[String: Any]] else { return nil }
        for wanted in order {
            if let text = list.first(where: { ($0[key] as? String) == wanted })?["text"] as? String {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return (list.first?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - TheGamesDB

/// TheGamesDB (thegamesdb.net), deuxième source d'ES-DE : recherche par nom et console. Il faut une clé d'API
/// gratuite (forum de TheGamesDB) ; genres, développeurs et éditeurs sont des listes à part, gardées en cache.
actor TheGamesDBSource {
    static let shared = TheGamesDBSource()
    private var lookups: [String: [Int: String]] = [:]
    private let base = "https://api.thegamesdb.net/v1"

    func scrape(_ game: Game, apiKey: String) async throws -> ScrapeResult {
        guard !apiKey.isEmpty, let platform = game.console.gamesDBPlatformID else { throw ScraperError.notFound }
        var components = URLComponents(string: base + "/Games/ByGameName")!
        components.queryItems = [
            URLQueryItem(name: "apikey", value: apiKey),
            URLQueryItem(name: "name", value: ScraperSettings.searchName(game)),
            URLQueryItem(name: "fields", value: "players,publishers,genres,overview,rating,platform"),
            URLQueryItem(name: "filter[platform]", value: String(platform))
        ]
        let json = try await get(components.url!)
        guard let data = json["data"] as? [String: Any], let games = data["games"] as? [[String: Any]],
              let found = Self.closest(games, to: ScraperSettings.searchName(game)), let id = found["id"] as? Int else {
            throw ScraperError.notFound
        }
        var meta = GameMetadata(sources: ["TheGamesDB"])
        meta.title = found["game_title"] as? String
        meta.summary = (found["overview"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        meta.releaseDate = found["release_date"] as? String
        if let players = found["players"] as? Int { meta.players = players > 1 ? "1-\(players)" : "1" }
        meta.genre = try await names(found["genres"], list: "Genres", key: "genres", apiKey: apiKey)
        meta.developer = try await names(found["developers"], list: "Developers", key: "developers", apiKey: apiKey)
        meta.publisher = try await names(found["publishers"], list: "Publishers", key: "publishers", apiKey: apiKey)
        return ScrapeResult(metadata: meta, media: try await images(gameID: id, apiKey: apiKey), remainingToday: nil)
    }

    private func get(_ url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 { ScraperLog.write("TheGamesDB \(url.path) : code \(status) — " + ScraperLog.snippet(data)) }
        if status == 403 { throw ScraperError.network("TheGamesDB refuse la clé d'API") }
        guard status == 200, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ScraperError.network("TheGamesDB a répondu \(status)")
        }
        return json
    }

    /// Noms (genres, développeurs, éditeurs) à partir de leurs numéros
    private func names(_ value: Any?, list: String, key: String, apiKey: String) async throws -> String? {
        guard let ids = value as? [Int], !ids.isEmpty else { return nil }
        if lookups[key] == nil {
            var components = URLComponents(string: base + "/" + list)!
            components.queryItems = [URLQueryItem(name: "apikey", value: apiKey)]
            let json = try await get(components.url!)
            var map: [Int: String] = [:]
            if let entries = (json["data"] as? [String: Any])?[key] as? [String: Any] {
                for entry in entries.values {
                    if let item = entry as? [String: Any], let id = item["id"] as? Int, let name = item["name"] as? String { map[id] = name }
                }
            }
            lookups[key] = map
        }
        let found = ids.prefix(2).compactMap { lookups[key]?[$0] }
        return found.isEmpty ? nil : found.joined(separator: ", ")
    }

    private func images(gameID: Int, apiKey: String) async throws -> [ScrapedMedia] {
        var components = URLComponents(string: base + "/Games/Images")!
        components.queryItems = [URLQueryItem(name: "apikey", value: apiKey), URLQueryItem(name: "games_id", value: String(gameID))]
        let json = try await get(components.url!)
        guard let data = json["data"] as? [String: Any],
              let baseURL = (data["base_url"] as? [String: Any])?["large"] as? String,
              let all = data["images"] as? [String: Any], let list = all[String(gameID)] as? [[String: Any]] else { return [] }
        var media: [ScrapedMedia] = []
        func add(_ kind: ScrapedMedia.Kind, type: String, side: String? = nil) {
            guard !media.contains(where: { $0.kind == kind }),
                  let item = list.first(where: { ($0["type"] as? String) == type && (side == nil || ($0["side"] as? String) == side) }),
                  let file = item["filename"] as? String, let url = URL(string: baseURL + file) else { return }
            media.append(ScrapedMedia(kind: kind, url: url, fileExtension: url.pathExtension.isEmpty ? "jpg" : url.pathExtension))
        }
        add(.cover, type: "boxart", side: "front")
        add(.backCover, type: "boxart", side: "back")
        add(.fanArt, type: "fanart")
        add(.logo, type: "clearlogo")
        add(.screenshot, type: "screenshot")
        add(.titleScreen, type: "titlescreen")
        return media
    }

    private static func closest(_ list: [[String: Any]], to title: String) -> [String: Any]? {
        let target = normalize(title)
        return list.first { normalize($0["game_title"] as? String ?? "") == target }
            ?? list.first { normalize($0["game_title"] as? String ?? "").hasPrefix(target) }
            ?? list.first
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }
}

// MARK: - IGDB

/// IGDB (Twitch), source de secours : recherche par titre et console, avec une application Twitch gratuite
actor IGDBSource {
    static let shared = IGDBSource()
    private var token: (value: String, expires: Date)?

    func scrape(_ game: Game, clientID: String, secret: String) async throws -> ScrapeResult {
        guard !clientID.isEmpty, !secret.isEmpty, let platform = game.console.igdbPlatformID else { throw ScraperError.notFound }
        let bearer = try await accessToken(clientID: clientID, secret: secret)
        let title = ScraperSettings.searchName(game).replacingOccurrences(of: "\"", with: "")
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
        if status != 200 { ScraperLog.write("IGDB « \(title) » : code \(status) — " + ScraperLog.snippet(data)) }
        if status == 401 { token = nil; throw ScraperError.network("IGDB refuse les identifiants Twitch") }
        if status == 429 { throw ScraperError.busy }
        guard status == 200, let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let first = Self.closest(list, to: title) else { throw ScraperError.notFound }

        var meta = GameMetadata(sources: ["IGDB"])
        meta.title = first["name"] as? String
        meta.summary = (first["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let seconds = first["first_release_date"] as? Double {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            meta.releaseDate = f.string(from: Date(timeIntervalSince1970: seconds))
        }
        if let rating = first["total_rating"] as? Double { meta.rating = Int(rating.rounded()) }
        if let genres = first["genres"] as? [[String: Any]] {
            let names = genres.prefix(2).compactMap { $0["name"] as? String }
            if !names.isEmpty { meta.genre = names.joined(separator: ", ") }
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
        if let id = (first["screenshots"] as? [[String: Any]])?.first?["image_id"] as? String,
           let url = URL(string: "https://images.igdb.com/igdb/image/upload/t_screenshot_big/\(id).jpg") {
            media.append(ScrapedMedia(kind: .screenshot, url: url, fileExtension: "jpg"))
        }
        return ScrapeResult(metadata: meta, media: media, remainingToday: nil)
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

    private static func closest(_ list: [[String: Any]], to title: String) -> [String: Any]? {
        let target = normalize(title)
        return list.first { normalize($0["name"] as? String ?? "") == target }
            ?? list.first { normalize($0["name"] as? String ?? "").hasPrefix(target) }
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
        case .ps3: return 59
        case .psvita: return 62
        case .xbox: return 32
        case .xbox360: return 33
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
        case .ngp: return 25
        case .ngpc: return 82
        case .neogeo: return 142
        case .cps1: return 6
        case .cps2: return 7
        case .cps3: return 8
        case .naomi: return 56
        case .atomiswave: return 53
        case .arcade: return 75
        }
    }

    /// Plateforme chez TheGamesDB (table d'ES-DE)
    var gamesDBPlatformID: Int? {
        switch self {
        case .dreamcast: return 16
        case .ps1: return 10
        case .ps2: return 11
        case .ps3: return 12
        case .psvita: return 39
        case .xbox: return 14
        case .xbox360: return 15
        case .psp: return 13
        case .gamecube: return 2
        case .wii: return 9
        case .n64: return 3
        case .nds: return 8
        case .snes, .sfc: return 6
        case .nes, .famicom: return 7
        case .fds: return 4936
        case .megadrive: return 36
        case .genesis: return 18
        case .segacd, .megacd: return 21
        case .sega32x: return 33
        case .mastersystem: return 35
        case .gamegear: return 20
        case .pcengine, .tg16, .supergrafx: return 34
        case .pcenginecd, .tgcd: return 4955
        case .gba: return 5
        case .gbc: return 41
        case .gb: return 4
        case .ngp: return 4922
        case .ngpc: return 4923
        case .neogeo: return 24
        case .cps1, .cps2, .cps3, .naomi, .atomiswave, .arcade: return 23
        }
    }

    /// Plateforme chez IGDB
    var igdbPlatformID: Int? {
        switch self {
        case .dreamcast: return 23
        case .ps1: return 7
        case .ps2: return 8
        case .ps3: return 9
        case .psvita: return 46
        case .xbox: return 11
        case .xbox360: return 12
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
        case .ngp, .ngpc: return nil   // identifiant IGDB non vérifié : pas de recherche IGDB pour ces consoles
        case .neogeo: return 80
        case .cps1, .cps2, .cps3, .naomi, .atomiswave, .arcade: return 52
        }
    }
}
