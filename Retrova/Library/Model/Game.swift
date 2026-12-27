import Foundation


struct Game: Identifiable, Hashable, Codable {
    let url: URL
    let console: Console
    /// Dossier de la console qui contient le jeu (ROMs/psx dans l'app, ou psx d'un dossier lié)
    var consoleRoot: URL {
        didSet { key = Self.makeKey(url: url, console: console, root: consoleRoot) }
    }
    /// Jeu lu directement dans un dossier lié (iCloud Drive, Sur mon iPhone…), pas copié dans l'app
    var isLinked = false
    /// Pas encore téléchargé depuis iCloud
    var inCloud = false
    /// Pistes (.bin…) citées par le .cue/.gdi mais absentes du dossier
    var missingTracks: [String] = []
    /// Fichier réellement lancé (ROM extraite d'un zip, par exemple) ; sinon `url`
    var launchURL: URL?
    /// Taille du fichier (sert à repérer un même jeu rangé dans plusieurs dossiers)
    var size: Int64 = 0

    /// Titre lisible, calculé une seule fois (le tri de milliers de jeux le relit sans cesse)
    let title: String

    /// Identifiant stable (chemin relatif au dossier de la console) : le même jeu garde ses statistiques et
    /// favoris qu'il soit dans l'app ou dans un dossier lié. Calculé une seule fois : il était recalculé à chaque
    /// lecture (deux chemins normalisés), des dizaines de milliers de fois par écran — c'était la lenteur des
    /// réglages et du scraper (journal des blocages, build-164).
    private(set) var key: String

    init(url: URL, console: Console, consoleRoot: URL? = nil) {
        self.url = url
        self.console = console
        let root = consoleRoot ?? console.gamesDir
        self.consoleRoot = root
        let key = Self.makeKey(url: url, console: console, root: root)
        self.title = Self.identifiedTitle(key: key) ?? Self.makeTitle(url: url, console: console)
        self.key = key
    }

    static func makeKey(url: URL, console: Console, root rootURL: URL) -> String {
        let root = rootURL.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        let relative = path.hasPrefix(root) ? String(path.dropFirst(root.count)) : "/" + url.lastPathComponent
        return console == .dreamcast ? relative : "\(console.rawValue):\(relative)"
    }

    // Liste des jeux gardée en JSON : l'identifiant n'y est pas écrit, il est recalculé une fois à la lecture
    private enum CodingKeys: String, CodingKey {
        case url, console, consoleRoot, isLinked, inCloud, missingTracks, launchURL, size, title
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(URL.self, forKey: .url)
        console = try c.decode(Console.self, forKey: .console)
        let root = try c.decode(URL.self, forKey: .consoleRoot)
        consoleRoot = root
        isLinked = try c.decodeIfPresent(Bool.self, forKey: .isLinked) ?? false
        inCloud = try c.decodeIfPresent(Bool.self, forKey: .inCloud) ?? false
        missingTracks = try c.decodeIfPresent([String].self, forKey: .missingTracks) ?? []
        launchURL = try c.decodeIfPresent(URL.self, forKey: .launchURL)
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        // Toujours recalculé : un titre enregistré par une ancienne version pouvait garder un numéro (« 021.Sonic »)
        let computedKey = Self.makeKey(url: url, console: console, root: root)
        title = Self.identifiedTitle(key: computedKey) ?? Self.makeTitle(url: url, console: console)
        key = computedKey
    }

    var id: String { url.path }
    var fileName: String { url.lastPathComponent }
    /// Jeu en dossier (PS3, PS Vita, Xbox 360) : reconnu à son nom, sans lire le disque
    var isFolderGame: Bool { console.hasFolderGames && !console.extensions.union(["zip", "7z"]).contains(url.pathExtension.lowercased()) }
    var format: String { url.pathExtension.uppercased() }
    /// Jeu d'arcade FBNeo : « mslug.zip »
    var arcadeName: String? { console.usesRomsets ? url.deletingPathExtension().lastPathComponent.lowercased() : nil }

    /// « Sonic Adventure (Europe) (En,Fr) [!].chd » → « Sonic Adventure » ; « mslug.zip » → « Metal Slug »
    private static func makeTitle(url: URL, console: Console) -> String {
        if console.usesRomsets, let full = ArcadeTitles.shared.title(for: url.deletingPathExtension().lastPathComponent.lowercased()) {
            return Self.clean(full.components(separatedBy: " / ").first ?? full)
        }
        // Dossier : son nom entier est le titre (« Jeu v1.05 » n'a pas d'extension)
        let folder = console.hasFolderGames && !console.extensions.union(["zip", "7z"]).contains(url.pathExtension.lowercased())
        var base = folder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        // « Jeu.nkit.rvz » / « Jeu.nkit.iso » : NKit est un format de réduction, pas une partie du titre
        if base.lowercased().hasSuffix(nkitSuffix) { base = String(base.dropLast(nkitSuffix.count)) }
        if base.lowercased().hasSuffix(".xiso") { base = String(base.dropLast(5)) }   // « Halo.xiso.iso »
        return Self.clean(base)
    }

    private static let nkitSuffix = ".nkit"

    /// Titre propre trouvé par « Identifier les jeux » (Réglages › Bibliothèque), sinon nil
    private static func identifiedTitle(key: String) -> String? {
        IdentificationStore.shared.record(forKey: key).map { clean($0.name) }
    }

    /// Titre tiré du nom du fichier seul (avant toute identification)
    static func fileTitle(url: URL, console: Console) -> String { makeTitle(url: url, console: console) }

    /// Titre sans numéro de rangement : « 0001 Sonic kid 3 » → « Sonic kid 3 »,
    /// « 349 RPG Final Fantasy 5 » → « Final Fantasy 5 », « 001 - Super Mario Bros. 3 » → « Super Mario Bros. 3 », « 021.Sonic » → « Sonic »
    static func stripNumbering(_ raw: String) -> String {
        var name = raw
        if let range = name.range(of: "^\\s*(0\\d{1,3}|[1-9]\\d{2}|\\d{1,3}\\s*[-–.)])(\\s*[-–._)]+\\s*|\\s+)", options: .regularExpression) {
            let rest = String(name[range.upperBound...])
            if !rest.isEmpty { name = rest }
            // Catégorie de la compilation après le numéro (« RPG », « ACT », « STG »…)
            if let genre = name.range(of: "^(RPG|ACT|STG|SLG|SPG|PUZ|FTG|AVG|RAC|ETC|TAB|SPT|SHT)\\s+", options: .regularExpression) {
                name = String(name[genre.upperBound...])
            }
        }
        return name
    }

    static func clean(_ raw: String) -> String {
        var name = stripNumbering(raw)
        for pattern in ["\\s*\\([^)]*\\)", "\\s*\\[[^\\]]*\\]"] {
            name = name.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        name = name.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? raw : name
    }
}
