import Foundation

/// Journal du scraper (Fichiers › Rétrova › Journaux › scraper.log) : chaque demande et la réponse du serveur,
/// sans jamais écrire de mot de passe ni de clé
enum ScraperLog {
    private static let queue = DispatchQueue(label: "retrova.scraperlog")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM HH:mm:ss"
        return f
    }()

    static var url: URL { Storage.logs.appendingPathComponent("scraper.log") }

    static func write(_ line: String) {
        let text = "\(formatter.string(from: Date()))  \(line)\n"
        queue.async {
            try? FileManager.default.createDirectory(at: Storage.logs, withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                let size = (try? handle.seekToEnd()) ?? 0
                if size > 1024 * 1024 { try? handle.truncate(atOffset: 0) }
                try? handle.write(contentsOf: Data(text.utf8))
            } else {
                try? Data(text.utf8).write(to: url)
            }
        }
    }

    /// Début de la réponse d'un serveur, sur une ligne
    static func snippet(_ data: Data, limit: Int = 220) -> String {
        let text = String(data: data, encoding: .utf8) ?? "(réponse non lisible)"
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return flat.count > limit ? String(flat.prefix(limit)) + "…" : flat
    }
}

/// Verdict du test d'une source
struct SourceCheck: Identifiable {
    let id: String
    let ok: Bool
    let summary: String
    let detail: String?
}

/// « Tester les sources » : une vraie demande à chaque source, avec la réponse du serveur en clair
enum ScraperDiagnostics {
    /// Pourquoi une source ne sera pas interrogée (nil si elle est prête)
    @MainActor
    static func skipReason(_ source: String) -> String? {
        switch source {
        case "ScreenScraper":
            if !ScraperSettings.bool(ScraperSettings.screenScraperEnabled, true) { return "ScreenScraper désactivé (interrupteur « Utiliser ScreenScraper »)" }
            if ScraperSettings.devID.isEmpty { return "ScreenScraper : identifiant développeur (devid) manquant" }
            if ScraperSettings.devPassword.isEmpty { return "ScreenScraper : mot de passe développeur manquant" }
            return nil
        case "TheGamesDB":
            if !ScraperSettings.bool(ScraperSettings.gamesDBEnabled, true) { return "TheGamesDB désactivé" }
            if ScraperSettings.gamesDBKey.isEmpty { return "TheGamesDB : clé d'API manquante" }
            return nil
        case "IGDB":
            if !ScraperSettings.bool(ScraperSettings.igdbEnabled, true) { return "IGDB désactivé" }
            if ScraperSettings.string(ScraperSettings.igdbClientID).isEmpty { return "IGDB : Client ID manquant" }
            if Keychain.get(ScraperSettings.igdbSecretAccount).isEmpty { return "IGDB : secret manquant" }
            return nil
        case "libretro":
            return ScraperSettings.bool(KeylessSettings.libretroEnabled, true) ? nil : "libretro désactivé"
        default:
            return nil
        }
    }

    @MainActor
    static func runAll() async -> [SourceCheck] {
        var results: [SourceCheck] = []
        results.append(await screenScraper())
        results.append(await theGamesDB())
        results.append(await igdb())
        results.append(await libretro())
        results.append(await wikipedia())
        for check in results {
            ScraperLog.write("TEST \(check.id) : \(check.ok ? "OK" : "ÉCHEC") — \(check.summary)\(check.detail.map { " — \($0)" } ?? "")")
        }
        return results
    }

    private static func fetch(_ request: URLRequest) async -> (status: Int, data: Data, error: String?) {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data, nil)
        } catch {
            return (0, Data(), error.localizedDescription)
        }
    }

    @MainActor
    private static func screenScraper() async -> SourceCheck {
        if let reason = skipReason("ScreenScraper") { return SourceCheck(id: "ScreenScraper", ok: false, summary: reason, detail: nil) }
        var components = URLComponents(string: "https://api.screenscraper.fr/api2/ssuserInfos.php")!
        var items = [URLQueryItem(name: "devid", value: ScraperSettings.devID),
                     URLQueryItem(name: "devpassword", value: ScraperSettings.devPassword),
                     URLQueryItem(name: "softname", value: "Retrova"),
                     URLQueryItem(name: "output", value: "json")]
        let user = ScraperSettings.string(ScraperSettings.screenScraperUser)
        let password = Keychain.get(ScraperSettings.screenScraperPasswordAccount)
        if !user.isEmpty, !password.isEmpty {
            items.append(URLQueryItem(name: "ssid", value: user))
            items.append(URLQueryItem(name: "sspassword", value: password))
        }
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 20
        let answer = await fetch(request)
        if let error = answer.error { return SourceCheck(id: "ScreenScraper", ok: false, summary: "Pas de connexion", detail: error) }
        guard answer.status == 200,
              let json = try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any],
              let body = json["response"] as? [String: Any] else {
            return SourceCheck(id: "ScreenScraper", ok: false, summary: "Refusé (code \(answer.status))",
                               detail: ScraperLog.snippet(answer.data))
        }
        if let ssuser = body["ssuser"] as? [String: Any] {
            func value(_ key: String) -> String { "\(ssuser[key] ?? "?")" }
            let login = value("id")
            return SourceCheck(id: "ScreenScraper", ok: true,
                               summary: "Connecté\(login == "?" ? " (sans compte joueur)" : " : \(login)")",
                               detail: "Niveau \(value("niveau")) · \(value("maxthreads")) jeu(x) à la fois · \(value("requeststoday")) / \(value("maxrequestsperday")) demandes aujourd'hui")
        }
        return SourceCheck(id: "ScreenScraper", ok: true, summary: "Identifiants développeur acceptés",
                           detail: user.isEmpty ? "Compte joueur non renseigné : quotas réduits" : "Compte joueur non reconnu : vérifie pseudo et mot de passe")
    }

    @MainActor
    private static func theGamesDB() async -> SourceCheck {
        if let reason = skipReason("TheGamesDB") { return SourceCheck(id: "TheGamesDB", ok: false, summary: reason, detail: nil) }
        var components = URLComponents(string: "https://api.thegamesdb.net/v1/Platforms")!
        components.queryItems = [URLQueryItem(name: "apikey", value: ScraperSettings.gamesDBKey)]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 20
        let answer = await fetch(request)
        if let error = answer.error { return SourceCheck(id: "TheGamesDB", ok: false, summary: "Pas de connexion", detail: error) }
        guard answer.status == 200, let json = try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any] else {
            return SourceCheck(id: "TheGamesDB", ok: false, summary: "Refusé (code \(answer.status))", detail: ScraperLog.snippet(answer.data))
        }
        let remaining = json["remaining_monthly_allowance"].map { "\($0)" } ?? "?"
        return SourceCheck(id: "TheGamesDB", ok: true, summary: "Clé acceptée", detail: "Demandes restantes ce mois-ci : \(remaining)")
    }

    @MainActor
    private static func igdb() async -> SourceCheck {
        if let reason = skipReason("IGDB") { return SourceCheck(id: "IGDB", ok: false, summary: reason, detail: nil) }
        var components = URLComponents(string: "https://id.twitch.tv/oauth2/token")!
        components.queryItems = [URLQueryItem(name: "client_id", value: ScraperSettings.string(ScraperSettings.igdbClientID)),
                                 URLQueryItem(name: "client_secret", value: Keychain.get(ScraperSettings.igdbSecretAccount)),
                                 URLQueryItem(name: "grant_type", value: "client_credentials")]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        let answer = await fetch(request)
        if let error = answer.error { return SourceCheck(id: "IGDB", ok: false, summary: "Pas de connexion", detail: error) }
        guard answer.status == 200, let json = try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any],
              json["access_token"] != nil else {
            return SourceCheck(id: "IGDB", ok: false, summary: "Twitch refuse (code \(answer.status))", detail: ScraperLog.snippet(answer.data))
        }
        return SourceCheck(id: "IGDB", ok: true, summary: "Application Twitch acceptée", detail: nil)
    }

    @MainActor
    private static func libretro() async -> SourceCheck {
        if let reason = skipReason("libretro") { return SourceCheck(id: "libretro", ok: false, summary: reason, detail: nil) }
        var request = URLRequest(url: URL(string: "https://raw.githubusercontent.com/libretro/libretro-database/master/metadat/developer/Sega%20-%20Dreamcast.dat")!)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 20
        let answer = await fetch(request)
        if let error = answer.error { return SourceCheck(id: "libretro", ok: false, summary: "Pas de connexion", detail: error) }
        return SourceCheck(id: "libretro", ok: answer.status == 200, summary: answer.status == 200 ? "Accessible" : "Code \(answer.status)", detail: nil)
    }

    @MainActor
    private static func wikipedia() async -> SourceCheck {
        guard ScraperSettings.bool(KeylessSettings.wikipediaEnabled, true) else {
            return SourceCheck(id: "Wikipédia", ok: false, summary: "Wikipédia désactivé", detail: nil)
        }
        var request = URLRequest(url: URL(string: "https://fr.wikipedia.org/api/rest_v1/page/summary/Dreamcast")!)
        request.setValue("Retrova/1.0 (https://github.com/Kacembvs/Retrova)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let answer = await fetch(request)
        if let error = answer.error { return SourceCheck(id: "Wikipédia", ok: false, summary: "Pas de connexion", detail: error) }
        return SourceCheck(id: "Wikipédia", ok: answer.status == 200, summary: answer.status == 200 ? "Accessible" : "Code \(answer.status)", detail: nil)
    }
}
