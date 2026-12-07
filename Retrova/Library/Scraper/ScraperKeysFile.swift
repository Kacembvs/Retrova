import Foundation

/// Clés du scraper déposées par le joueur dans Fichiers › Rétrova › BIOS › cles-scraper.txt (idée de Kacem) :
/// rien à saisir, et aucune clé dans le code public de Rétrova. Une ligne par clé, « nom = valeur » ;
/// les lignes commençant par # sont des commentaires ; une valeur vide est ignorée. Relu à chaque lancement et
/// à l'ouverture de Réglages › Scraper.
enum ScraperKeysFile {
    static let fileName = "cles-scraper.txt"
    static var url: URL { Storage.bios.appendingPathComponent(fileName) }

    private static let template = """
    # Clés du scraper de Rétrova — remplis ce que tu as, laisse vide le reste.
    # Une ligne par clé : nom = valeur. Rétrova relit ce fichier à chaque lancement.
    # Ce fichier reste sur ton iPhone : ne le partage pas.

    # TheGamesDB : clé d'API (forums.thegamesdb.net)
    thegamesdb =

    # ScreenScraper : ton compte (plus de jeux par jour)
    screenscraper_utilisateur =
    screenscraper_motdepasse =

    # ScreenScraper : identifiants développeur de Rétrova (demandés sur leur forum)
    screenscraper_devid =
    screenscraper_devpassword =

    # IGDB : application Twitch (dev.twitch.tv › Console › Applications)
    igdb_client_id =
    igdb_secret =

    """

    /// Crée le modèle vide s'il n'existe pas encore (dans le dossier BIOS, préparé au lancement)
    static func writeTemplateIfMissing() {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try? template.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Lit le fichier et range les clés trouvées ; renvoie les sources configurées par le fichier
    @MainActor @discardableResult
    static func importKeys() -> [String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var imported: [String] = []
        let secrets = ScraperSecrets.shared
        let defaults = UserDefaults.standard
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"),
                  let sep = line.firstIndex(where: { $0 == "=" || $0 == ":" }) else { continue }
            let name = normalize(String(line[..<sep]))
            let value = line[line.index(after: sep)...].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            guard !value.isEmpty else { continue }
            switch name {
            case "thegamesdb", "thegamesdbapikey", "tgdb", "gamesdb":
                if secrets.gamesDBKey != value { secrets.set(value, account: ScraperSettings.gamesDBKeyAccount) }
                imported.append("TheGamesDB")
            case "screenscraperutilisateur", "screenscraperuser", "screenscraperpseudo", "ssid":
                if defaults.string(forKey: ScraperSettings.screenScraperUser) != value {
                    defaults.set(value, forKey: ScraperSettings.screenScraperUser)
                }
                imported.append("compte ScreenScraper")
            case "screenscrapermotdepasse", "screenscraperpassword", "sspassword":
                if secrets.ssPassword != value { secrets.set(value, account: ScraperSettings.screenScraperPasswordAccount) }
            case "screenscraperdevid", "devid":
                if defaults.string(forKey: ScraperSettings.screenScraperDevID) != value {
                    defaults.set(value, forKey: ScraperSettings.screenScraperDevID)
                }
                imported.append("ScreenScraper (développeur)")
            case "screenscraperdevpassword", "devpassword":
                if secrets.devPassword != value { secrets.set(value, account: ScraperSettings.screenScraperDevPasswordAccount) }
            case "igdbclientid", "twitchclientid":
                if defaults.string(forKey: ScraperSettings.igdbClientID) != value {
                    defaults.set(value, forKey: ScraperSettings.igdbClientID)
                }
                imported.append("IGDB")
            case "igdbsecret", "twitchsecret":
                if secrets.igdbSecret != value { secrets.set(value, account: ScraperSettings.igdbSecretAccount) }
            default:
                continue
            }
        }
        var unique: [String] = []
        for name in imported where !unique.contains(name) { unique.append(name) }
        secrets.fromFile = unique
        return unique
    }

    /// « ScreenScraper_MotDePasse » → « screenscrapermotdepasse »
    private static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }
}
