import Foundation


struct Game: Identifiable, Hashable, Codable {
    let url: URL
    let console: Console
    /// Dossier de la console qui contient le jeu (ROMs/psx dans l'app, ou psx d'un dossier lié)
    var consoleRoot: URL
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

    init(url: URL, console: Console, consoleRoot: URL? = nil) {
        self.url = url
        self.console = console
        self.consoleRoot = consoleRoot ?? console.gamesDir
        self.title = Self.makeTitle(url: url, console: console)
    }

    var id: String { url.path }
    /// Identifiant stable (chemin relatif au dossier de la console) : le même jeu garde ses
    /// statistiques et favoris qu'il soit dans l'app ou dans un dossier lié.
    var key: String {
        let root = consoleRoot.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        let relative = path.hasPrefix(root) ? String(path.dropFirst(root.count)) : "/" + url.lastPathComponent
        return console == .dreamcast ? relative : "\(console.rawValue):\(relative)"
    }
    var fileName: String { url.lastPathComponent }
    var format: String { url.pathExtension.uppercased() }
    /// Jeu d'arcade FBNeo : « mslug.zip »
    var arcadeName: String? { console.keepsArchives ? url.deletingPathExtension().lastPathComponent.lowercased() : nil }

    /// « Sonic Adventure (Europe) (En,Fr) [!].chd » → « Sonic Adventure » ; « mslug.zip » → « Metal Slug »
    private static func makeTitle(url: URL, console: Console) -> String {
        if console.keepsArchives, let full = ArcadeTitles.shared.title(for: url.deletingPathExtension().lastPathComponent.lowercased()) {
            return Self.clean(full.components(separatedBy: " / ").first ?? full)
        }
        var base = url.deletingPathExtension().lastPathComponent
        // « Jeu.nkit.rvz » / « Jeu.nkit.iso » : NKit est un format de réduction, pas une partie du titre
        if base.lowercased().hasSuffix(nkitSuffix) { base = String(base.dropLast(nkitSuffix.count)) }
        return Self.clean(base)
    }

    private static let nkitSuffix = ".nkit"

    /// Titre sans numéro de rangement : « 0001 Sonic kid 3 » → « Sonic kid 3 »,
    /// « 349 RPG Final Fantasy 5 » → « Final Fantasy 5 », « 001 - Super Mario Bros. 3 » → « Super Mario Bros. 3 »
    static func stripNumbering(_ raw: String) -> String {
        var name = raw
        if let range = name.range(of: "^\\s*(0\\d{1,3}|[1-9]\\d{2}|\\d{1,3}\\s*[-–.)])\\s*[-–._)]*\\s+", options: .regularExpression) {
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
