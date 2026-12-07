import Foundation

/// Sources du scraper qui marchent sans rien saisir :
/// - libretro : jaquette, capture et écran-titre (libretro-thumbnails) et informations (libretro-database :
///   développeur, éditeur, genre, année, joueurs ; licence CC BY-SA 4.0, source citée dans les réglages) ;
/// - Wikipédia : résumé du jeu, en français puis en anglais (textes CC BY-SA, source affichée sous le résumé).
enum KeylessSettings {
    static let libretroEnabled = "retrova.scraper.libretro.enabled"
    static let wikipediaEnabled = "retrova.scraper.wikipedia.enabled"
}

actor LibretroSource {
    static let shared = LibretroSource()

    /// Champs de libretro-database (dossier metadat) : dossier → clé dans le fichier
    private static let fields: [(folder: String, key: String)] = [
        ("developer", "developer"), ("publisher", "publisher"), ("genre", "genre"),
        ("releaseyear", "releaseyear"), ("maxusers", "users")
    ]
    /// Par système puis par champ : nom exact du jeu → valeur
    private var tables: [String: [String: [String: String]]] = [:]

    private static var cacheRoot: URL {
        (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("libretro-database", isDirectory: true)
    }

    func scrape(_ game: Game) async throws -> ScrapeResult {
        guard let match = await CoverLoader.shared.libretroMatch(for: game) else { throw ScraperError.notFound }
        var meta = GameMetadata(sources: ["libretro"])
        let system = match.system.replacingOccurrences(of: "_", with: " ")
        for field in Self.fields {
            let table = await self.table(system: system, field: field)
            guard let value = table[match.name] ?? table[Self.withoutTags(match.name)] else { continue }
            switch field.folder {
            case "developer": meta.developer = value
            case "publisher": meta.publisher = value
            case "genre": meta.genre = value
            case "releaseyear": meta.releaseDate = value
            case "maxusers": meta.players = (Int(value) ?? 1) > 1 ? "1-\(value)" : value
            default: break
            }
        }
        // Images : mêmes noms dans les trois dossiers de libretro-thumbnails
        let encoded = CoverLoader.thumbnailName(match.name)
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "?#"))) ?? ""
        let base = "https://raw.githubusercontent.com/libretro-thumbnails/\(match.system)/master/"
        var media: [ScrapedMedia] = []
        for (kind, folder) in [(ScrapedMedia.Kind.cover, "Named_Boxarts"), (.screenshot, "Named_Snaps"), (.titleScreen, "Named_Titles")] {
            if let url = URL(string: base + folder + "/" + encoded + ".png") {
                media.append(ScrapedMedia(kind: kind, url: url, fileExtension: "png"))
            }
        }
        return ScrapeResult(metadata: meta, media: media, remainingToday: nil)
    }

    /// Fichier .dat d'un champ pour un système, téléchargé une fois (gardé 30 jours dans le cache de l'appli)
    private func table(system: String, field: (folder: String, key: String)) async -> [String: String] {
        if let table = tables[system]?[field.folder] { return table }
        let folder = Self.cacheRoot.appendingPathComponent(field.folder, isDirectory: true)
        let file = folder.appendingPathComponent(system + ".dat")
        var text: String?
        if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
           let date = attrs[.modificationDate] as? Date, Date().timeIntervalSince(date) < 30 * 24 * 3600 {
            text = try? String(contentsOf: file, encoding: .utf8)
        }
        if text == nil,
           let encoded = system.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let url = URL(string: "https://raw.githubusercontent.com/libretro/libretro-database/master/metadat/\(field.folder)/\(encoded).dat") {
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            if let (data, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200 {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? data.write(to: file)
                text = String(data: data, encoding: .utf8)
            } else {
                // Champ absent pour ce système : on mémorise un fichier vide pour ne pas redemander
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? Data().write(to: file)
            }
        }
        let table = Self.parse(text ?? "", key: field.key)
        tables[system, default: [:]][field.folder] = table
        return table
    }

    /// Lit les blocs « game ( … ) » d'un fichier clrmamepro de libretro-database. Le nom du jeu vient du champ
    /// comment ou name s'il existe, sinon de la ligne rom (« … (Europe) (Track 1).bin » → « … (Europe) ») ;
    /// la valeur (développeur…) peut être avant ou après : le bloc est lu en entier
    private static func parse(_ text: String, key: String) -> [String: String] {
        var result: [String: String] = [:]
        var names: [String] = []
        var value: String?
        let prefix = key + " \""
        func commit() {
            if let value {
                for name in names {
                    if result[name] == nil { result[name] = value }
                    let short = withoutTags(name)
                    if result[short] == nil { result[short] = value }
                }
            }
            names = []
            value = nil
        }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("game (") { commit(); continue }
            if line == ")" { commit(); continue }
            if line.hasPrefix("comment \"") || line.hasPrefix("name \""), let name = quoted(line) { names.append(name); continue }
            if line.hasPrefix("rom ("), let range = line.range(of: "name \"") {
                let rest = line[range.upperBound...]
                if let end = rest.firstIndex(of: "\"") { names.append(romTitle(String(rest[..<end]))) }
                continue
            }
            if line.hasPrefix(prefix), let found = quoted(line) { value = found }
        }
        commit()
        return result
    }

    /// « Jeu (Europe) (En,Fr) (Track 1).bin » → « Jeu (Europe) (En,Fr) »
    private static func romTitle(_ file: String) -> String {
        var name = file
        if let dot = name.lastIndex(of: "."), name.distance(from: dot, to: name.endIndex) <= 5 { name = String(name[..<dot]) }
        for marker in [" (Track ", " (Disc "] {
            if let range = name.range(of: marker) { name = String(name[..<range.lowerBound]) }
        }
        return name.trimmingCharacters(in: .whitespaces)
    }

    private static func quoted(_ line: String) -> String? {
        guard let start = line.firstIndex(of: "\""), let end = line.lastIndex(of: "\""), start < end else { return nil }
        return String(line[line.index(after: start)..<end])
    }

    /// « Crazy Taxi 2 (Europe) (En,Fr) » → « Crazy Taxi 2 »
    static func withoutTags(_ name: String) -> String {
        var result = name
        while let open = result.lastIndex(where: { $0 == "(" || $0 == "[" }) { result = String(result[..<open]) }
        return result.trimmingCharacters(in: .whitespaces)
    }
}

/// Résumé du jeu depuis Wikipédia (français, puis anglais), sans clé
struct WikipediaSource {
    private static let userAgent = "Retrova/1.0 (https://github.com/Kacembvs/Retrova)"

    func summary(for game: Game, languages: [String]) async -> (text: String, language: String)? {
        let title = LibretroSource.withoutTags(ScraperSettings.searchName(game))
        guard title.count >= 2 else { return nil }
        for language in languages where ["fr", "en", "de", "es", "it", "pt", "nl"].contains(language) {
            let hint: String
            switch language {
            case "fr": hint = "jeu vidéo"
            case "de": hint = "Computerspiel"
            case "es": hint = "videojuego"
            case "it": hint = "videogioco"
            default: hint = "video game"
            }
            guard let page = await search("\(title) \(hint) \(game.console.name)", language: language, title: title),
                  let text = await extract(page, language: language) else { continue }
            return (text, language)
        }
        return nil
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Premier résultat dont le titre contient bien le nom du jeu
    private func search(_ query: String, language: String, title: String) async -> String? {
        var components = URLComponents(string: "https://\(language).wikipedia.org/w/api.php")!
        components.queryItems = [URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "list", value: "search"),
                                 URLQueryItem(name: "srsearch", value: query), URLQueryItem(name: "srlimit", value: "5"),
                                 URLQueryItem(name: "srprop", value: ""), URLQueryItem(name: "format", value: "json")]
        guard let url = components.url,
              let (data, response) = try? await URLSession.shared.data(for: request(url)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = (json["query"] as? [String: Any])?["search"] as? [[String: Any]] else { return nil }
        let wanted = Self.words(title)
        return results.compactMap { $0["title"] as? String }.first { candidate in
            let found = Self.words(LibretroSource.withoutTags(candidate))
            return !wanted.isEmpty && wanted.isSubset(of: found) && found.count <= wanted.count + 2
        }
    }

    private func extract(_ page: String, language: String) async -> String? {
        let path = page.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? ""
        guard let url = URL(string: "https://\(language).wikipedia.org/api/rest_v1/page/summary/\(path)"),
              let (data, response) = try? await URLSession.shared.data(for: request(url)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["type"] as? String) != "disambiguation",
              let text = json["extract"] as? String, text.count > 40 else { return nil }
        return text
    }

    private static func words(_ text: String) -> Set<String> {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let parts = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return Set(parts.filter { $0.count > 1 || $0.allSatisfy(\.isNumber) })
    }
}
