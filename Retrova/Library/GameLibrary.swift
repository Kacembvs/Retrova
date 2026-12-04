import Foundation
import SwiftUI

enum Console: String, CaseIterable, Identifiable, Codable {
    // Ordre d'affichage dans le sélecteur
    case dreamcast, ps1, ps2, snes, megadrive, mastersystem, gamegear, gba, gbc, gb
    case neogeo, cps1, cps2, cps3, naomi, arcade, n64

    var id: String { rawValue }

    var name: String {
        switch self {
        case .dreamcast: return "Dreamcast"
        case .ps1: return "PlayStation"
        case .ps2: return "PlayStation 2"
        case .snes: return "Super Nintendo"
        case .megadrive: return "Mega Drive"
        case .mastersystem: return "Master System"
        case .gamegear: return "Game Gear"
        case .gba: return "Game Boy Advance"
        case .gbc: return "Game Boy Color"
        case .gb: return "Game Boy"
        case .neogeo: return "Neo Geo"
        case .cps1: return "CPS-1"
        case .cps2: return "CPS-2"
        case .cps3: return "CPS-3"
        case .naomi: return "Naomi / Atomiswave"
        case .arcade: return "Arcade"
        case .n64: return "Nintendo 64"
        }
    }

    /// Console jouable : au moins un de ses moteurs est intégré à cette version de l'app
    var available: Bool { !installedCores.isEmpty }

    /// Consoles qui ont besoin du JIT (StikDebug) sur iOS
    var needsJIT: Bool { self == .dreamcast || self == .naomi || self == .ps2 }

    /// Moteurs capables de faire tourner la console, le conseillé en premier
    var cores: [EmulatorCore] {
        switch self {
        case .dreamcast, .naomi: return [.flycast]
        case .ps1: return [.beetlePSX, .pcsxRearmed]
        case .ps2: return [.play]
        case .snes: return [.snes9x]
        case .megadrive, .mastersystem, .gamegear: return [.genesisPlusGX]
        case .gba, .gbc, .gb: return [.mgba]
        case .neogeo, .cps1, .cps2, .cps3, .arcade: return [.fbneo]
        case .n64: return []
        }
    }

    var installedCores: [EmulatorCore] { cores.filter(\.isInstalled) }

    static func coreKey(_ console: Console) -> String { "retrova.core.\(console.rawValue)" }

    /// Moteur choisi (Réglages › console › Moteur), sinon le conseillé
    var core: EmulatorCore? {
        let installed = installedCores
        if let raw = UserDefaults.standard.string(forKey: Self.coreKey(self)),
           let chosen = installed.first(where: { $0.rawValue == raw }) { return chosen }
        return installed.first
    }

    /// Framework du moteur choisi (chargé à la demande)
    var coreName: String { core?.framework ?? "" }

    /// Dossier des jeux : noms courts standard (ES-DE / RetroArch), dans Fichiers › Rétrova › ROMs
    var folderName: String {
        switch self {
        case .ps1: return "psx"
        default: return rawValue
        }
    }

    /// Ancien nom du dossier (builds ≤ 31), déplacé automatiquement
    var legacyFolderName: String {
        switch self {
        case .dreamcast: return "Dreamcast"
        case .ps1: return "PlayStation"
        case .ps2: return "PlayStation 2"
        case .snes: return "Super Nintendo"
        case .megadrive: return "Mega Drive"
        case .gba: return "Game Boy Advance"
        case .neogeo: return "Neo Geo"
        case .n64: return "Nintendo 64"
        default: return name
        }
    }

    /// Noms de dossiers reconnus dans une source liée (minuscules, sans espaces ni tirets)
    var folderAliases: Set<String> {
        switch self {
        case .dreamcast: return ["dreamcast", "dc", "segadreamcast"]
        case .naomi: return ["naomi", "naomi2", "naomigd", "seganaomi", "atomiswave", "awave", "sammyatomiswave"]
        case .ps1: return ["psx", "ps1", "playstation", "playstation1", "sonyplaystation"]
        case .ps2: return ["ps2", "playstation2", "sonyplaystation2"]
        case .snes: return ["snes", "sfc", "supernintendo", "superfamicom", "snesna", "superfami"]
        case .megadrive: return ["megadrive", "genesis", "md", "segamegadrive", "segagenesis"]
        case .mastersystem: return ["mastersystem", "sms", "segamastersystem", "markiii"]
        case .gamegear: return ["gamegear", "gg", "segagamegear"]
        case .gba: return ["gba", "gameboyadvance", "nintendogameboyadvance"]
        case .gbc: return ["gbc", "gameboycolor", "nintendogameboycolor"]
        case .gb: return ["gb", "gameboy", "nintendogameboy"]
        case .neogeo: return ["neogeo", "snkneogeo", "mvs", "aes"]
        case .cps1: return ["cps1", "cps"]
        case .cps2: return ["cps2"]
        case .cps3: return ["cps3"]
        case .arcade: return ["arcade", "fbneo", "fba", "fbalpha", "finalburnneo"]
        case .n64: return ["n64", "nintendo64"]
        }
    }

    /// Console correspondant à un nom de dossier (« PSX », « Mega Drive », « gba »…)
    static func forFolder(named name: String) -> Console? {
        let key = name.lowercased().filter { $0.isLetter || $0.isNumber }
        return allCases.first { $0.folderAliases.contains(key) }
    }

    var gamesDir: URL { Storage.roms.appendingPathComponent(folderName, isDirectory: true) }

    /// Fichiers reconnus comme jeux
    var extensions: Set<String> {
        switch self {
        case .dreamcast: return ["chd", "cdi", "gdi", "cue", "m3u", "iso"]
        case .ps1: return ["chd", "cue", "pbp", "m3u", "iso", "img", "ccd", "mds", "ecm"]
        case .ps2: return ["chd", "iso", "cso", "isz", "cue", "elf"]
        case .snes: return ["sfc", "smc", "fig", "swc", "bs"]
        case .megadrive: return ["md", "gen", "smd", "bin", "68k"]
        case .mastersystem: return ["sms", "sg"]
        case .gamegear: return ["gg"]
        case .gba: return ["gba"]
        case .gbc: return ["gbc"]
        case .gb: return ["gb", "sgb"]
        case .neogeo, .cps1, .cps2, .cps3, .arcade: return ["zip", "7z"]
        case .naomi: return ["zip", "7z", "lst"]
        case .n64: return ["n64", "z64", "v64"]
        }
    }

    /// Jeux sur cartouche : un fichier ROM, pas de .cue/.bin ni de conversion CHD
    var isCartridge: Bool { [.snes, .megadrive, .mastersystem, .gamegear, .gba, .gbc, .gb, .n64].contains(self) }

    /// Jeux d'arcade (FBNeo) : l'archive EST le jeu, on la garde telle quelle
    var isArcade: Bool { [.neogeo, .cps1, .cps2, .cps3, .arcade].contains(self) }
    /// Archive = jeu (romset) : FBNeo et Naomi/Atomiswave (Flycast) la lisent telle quelle
    var keepsArchives: Bool { isArcade || self == .naomi }

    /// Images de disque convertibles en .chd par le moteur de MAME
    var chdConvertible: Set<String> {
        switch self {
        case .dreamcast: return ["cue", "gdi", "iso"]
        case .ps1: return ["cue", "iso"]
        default: return []
        }
    }

    /// Dossier « système » passé au cœur (BIOS)
    var systemDir: URL { self == .dreamcast || self == .naomi ? Storage.system : Storage.bios }

    /// Dossier de la base libretro-thumbnails
    var thumbnailSystem: String {
        switch self {
        case .dreamcast: return "Sega_-_Dreamcast"
        case .ps1: return "Sony_-_PlayStation"
        case .ps2: return "Sony_-_PlayStation_2"
        case .snes: return "Nintendo_-_Super_Nintendo_Entertainment_System"
        case .megadrive: return "Sega_-_Mega_Drive_-_Genesis"
        case .mastersystem: return "Sega_-_Master_System_-_Mark_III"
        case .gamegear: return "Sega_-_Game_Gear"
        case .gba: return "Nintendo_-_Game_Boy_Advance"
        case .gbc: return "Nintendo_-_Game_Boy_Color"
        case .gb: return "Nintendo_-_Game_Boy"
        case .neogeo, .cps1, .cps2, .cps3, .arcade: return "FBNeo_-_Arcade_Games"
        case .naomi: return "Sega_-_Naomi"
        case .n64: return "Nintendo_-_Nintendo_64"
        }
    }

    /// BIOS attendus par la console (texte du panneau BIOS)
    var biosHint: String {
        switch self {
        case .dreamcast: return "dc_boot.bin (facultatif)"
        case .ps1: return core == .beetlePSX ? "scph5501.bin… (obligatoire avec Beetle)" : "scph5501.bin… (facultatif)"
        case .gba: return "gba_bios.bin (facultatif)"
        case .neogeo: return "neogeo.zip (obligatoire)"
        case .naomi: return "naomi.zip, awbios.zip (obligatoires)"
        case .ps2: return "aucun (BIOS intégré de Play!)"
        default: return "aucun"
        }
    }

    var colors: [Color] {
        switch self {
        case .dreamcast: return [Color(red: 0.95, green: 0.45, blue: 0.10), Color(red: 0.80, green: 0.15, blue: 0.20)]
        case .ps1: return [Color(white: 0.55), Color(white: 0.30)]
        case .ps2: return [Color(red: 0.10, green: 0.20, blue: 0.60), Color(red: 0.05, green: 0.08, blue: 0.30)]
        case .snes: return [Color(red: 0.55, green: 0.50, blue: 0.80), Color(red: 0.30, green: 0.25, blue: 0.55)]
        case .megadrive: return [Color(red: 0.15, green: 0.15, blue: 0.18), Color(red: 0.75, green: 0.10, blue: 0.12)]
        case .mastersystem: return [Color(red: 0.75, green: 0.12, blue: 0.12), Color(red: 0.12, green: 0.12, blue: 0.14)]
        case .gamegear: return [Color(red: 0.20, green: 0.20, blue: 0.24), Color(red: 0.10, green: 0.35, blue: 0.70)]
        case .gba: return [Color(red: 0.40, green: 0.25, blue: 0.75), Color(red: 0.20, green: 0.10, blue: 0.45)]
        case .gbc: return [Color(red: 0.85, green: 0.20, blue: 0.45), Color(red: 0.25, green: 0.55, blue: 0.85)]
        case .gb: return [Color(red: 0.55, green: 0.65, blue: 0.25), Color(red: 0.25, green: 0.35, blue: 0.15)]
        case .neogeo: return [Color(red: 0.85, green: 0.70, blue: 0.20), Color(red: 0.15, green: 0.12, blue: 0.10)]
        case .cps1: return [Color(red: 0.20, green: 0.45, blue: 0.90), Color(red: 0.08, green: 0.12, blue: 0.35)]
        case .cps2: return [Color(red: 0.10, green: 0.65, blue: 0.55), Color(red: 0.05, green: 0.20, blue: 0.25)]
        case .cps3: return [Color(red: 0.90, green: 0.35, blue: 0.15), Color(red: 0.30, green: 0.08, blue: 0.08)]
        case .naomi: return [Color(red: 0.15, green: 0.55, blue: 0.95), Color(red: 0.85, green: 0.45, blue: 0.10)]
        case .arcade: return [Color(red: 0.60, green: 0.20, blue: 0.80), Color(red: 0.10, green: 0.05, blue: 0.25)]
        case .n64: return [Color(red: 0.15, green: 0.55, blue: 0.25), Color(red: 0.70, green: 0.15, blue: 0.15)]
        }
    }

    var symbol: String {
        switch self {
        case .dreamcast: return "circle.hexagongrid.fill"
        case .ps1, .ps2: return "opticaldisc.fill"
        case .snes, .megadrive, .mastersystem, .n64: return "gamecontroller.fill"
        case .gba, .gbc, .gb, .gamegear: return "rectangle.portrait.fill"
        case .neogeo, .cps1, .cps2, .cps3, .naomi, .arcade: return "arcade.stick"
        }
    }

    /// Stick gauche de la manette recopié sur la croix (consoles sans stick analogique utile)
    var stickDrivesDpad: Bool { self != .dreamcast && self != .ps2 && self != .n64 }
}

/// Moteurs d'émulation (cœurs libretro) intégrés à Rétrova
enum EmulatorCore: String, CaseIterable, Identifiable {
    case flycast, beetlePSX, pcsxRearmed, play, snes9x, genesisPlusGX, mgba, fbneo

    var id: String { rawValue }

    var framework: String {
        switch self {
        case .flycast: return "Flycast"
        case .beetlePSX: return "BeetlePSXHW"
        case .pcsxRearmed: return "PCSXReARMed"
        case .play: return "Play"
        case .snes9x: return "Snes9x"
        case .genesisPlusGX: return "GenesisPlusGX"
        case .mgba: return "mGBA"
        case .fbneo: return "FBNeo"
        }
    }

    var displayName: String {
        switch self {
        case .flycast: return "Flycast"
        case .beetlePSX: return "Beetle PSX HW"
        case .pcsxRearmed: return "PCSX ReARMed"
        case .play: return "Play!"
        case .snes9x: return "Snes9x"
        case .genesisPlusGX: return "Genesis Plus GX"
        case .mgba: return "mGBA"
        case .fbneo: return "FinalBurn Neo"
        }
    }

    var summary: String {
        switch self {
        case .beetlePSX: return "Le plus fidèle (Mednafen), rendu 3D en haute définition. Demande un vrai BIOS."
        case .pcsxRearmed: return "Léger et rapide, BIOS de remplacement intégré, un peu moins fidèle."
        default: return ""
        }
    }

    var isInstalled: Bool {
        guard let dir = Bundle.main.privateFrameworksPath else { return true }
        return FileManager.default.fileExists(atPath: "\(dir)/\(framework).framework/\(framework)")
    }
}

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
        return Self.clean(url.deletingPathExtension().lastPathComponent)
    }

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

@MainActor
final class GameLibrary: ObservableObject {

    @Published private(set) var games: [Game] = []
    @Published private(set) var hasBIOS = false
    @Published private(set) var ps1BIOS: [String] = []
    @Published var lastImportMessage: String?

    /// Sources de jeux liées (accès ouvert), jamais copiées
    @Published private(set) var sources: [LinkedSource] = []
    var linkedFolders: [URL] { sources.map(\.url) }
    /// Jeu en cours de préparation (téléchargement iCloud, extraction) avant lancement
    @Published private(set) var preparing: PreparingGame?
    private var preparingCancellation: CloudFile.Cancellation?

    struct PreparingGame: Equatable {
        var title: String
        var detail: String
        var fraction: Double?
    }

    /// Dossiers masqués par l'utilisateur (appui long › Masquer ce dossier)
    @Published private(set) var hiddenFolders: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "retrova.hiddenFolders") ?? [])

    init() {
        Storage.prepare()
        sources = LinkedFolders.restore()
        loadIndex()
        refresh()
    }

    /// Jeux par console (évite de refiltrer des milliers de jeux à chaque affichage)
    @Published private(set) var gamesByConsole: [Console: [Game]] = [:]
    @Published private(set) var isScanning = false
    private var scanRunning = false
    private var scanPending = false
    private var scanCompletions: [() -> Void] = []

    private func publish(_ list: [Game]) {
        // Rien n'a changé : on ne touche à rien, l'écran ne se recalcule pas
        guard list != games else { return }
        games = list
        gamesByConsole = Dictionary(grouping: list, by: \.console)
        uniqueCache.removeAll()
        listingCache.removeAll()
        gamesByKey = nil
    }

    func games(for console: Console) -> [Game] { gamesByConsole[console] ?? [] }

    // MARK: Listes prêtes à afficher (calculées une fois, gardées jusqu'au prochain changement)

    private var uniqueCache: [Console: [Game]] = [:]
    private var listingCache: [String: FolderListing] = [:]
    private var gamesByKey: [String: Game]?

    struct FolderListing {
        let folders: [FolderNode]
        let games: [Game]
    }

    /// Tous les jeux d'une console, triés A→Z, sans les doublons (même titre, même taille)
    func uniqueGames(for console: Console) -> [Game] {
        if let cached = uniqueCache[console] { return cached }
        var seen = Set<String>()
        let list = games(for: console)
            .filter { seen.insert("\($0.title.lowercased())|\($0.size)").inserted }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        uniqueCache[console] = list
        return list
    }

    /// Contenu d'un dossier (nil = racine de la console)
    func listing(for console: Console, folder: String?) -> FolderListing {
        let key = console.rawValue + "|" + (folder ?? "")
        if let cached = listingCache[key] { return cached }
        let contents = FolderNode.contents(of: folder, games: games(for: console), internalName: "Dans Rétrova")
        let listing = FolderListing(folders: contents.folders, games: contents.games)
        listingCache[key] = listing
        return listing
    }

    /// Dossier parent dans le fil d'Ariane (nil = racine)
    func parentFolder(of path: String, console: Console) -> String? {
        let trail = FolderNode.trail(to: path, games: games(for: console), internalName: "")
        return trail.count > 1 ? trail[trail.count - 2].path : nil
    }

    func game(forKey key: String) -> Game? {
        if gamesByKey == nil {
            var map: [String: Game] = [:]
            for game in games where map[game.key] == nil { map[game.key] = game }
            gamesByKey = map
        }
        return gamesByKey?[key]
    }

    /// Dernière analyse terminée : évite de tout relire à chaque retour dans l'app
    private var lastScan: Date?

    /// Retour dans l'app : on ne relit les dossiers que si la dernière analyse date un peu
    func refreshIfStale() {
        hasBIOS = Storage.hasBIOS
        ps1BIOS = Storage.ps1BIOSFiles
        if scanRunning { return }
        if let lastScan, Date().timeIntervalSince(lastScan) < 15 * 60 { return }
        refresh()
    }

    /// Bibliothèque mémorisée : affichée tout de suite au lancement, puis mise à jour en arrière-plan
    nonisolated private static var indexURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("bibliotheque-v2.json")
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: Self.indexURL),
              let list = try? JSONDecoder().decode([Game].self, from: data) else { return }
        publish(list)
    }

    /// Relit les sources en arrière-plan. Les dossiers inchangés depuis la dernière fois ne sont pas
    /// relus (une simple date à vérifier) : après la première analyse, c'est quasi instantané.
    func refresh(then completion: (() -> Void)? = nil) {
        hasBIOS = Storage.hasBIOS
        ps1BIOS = Storage.ps1BIOSFiles
        if let completion { scanCompletions.append(completion) }
        if scanRunning { scanPending = true; return }
        scanRunning = true
        isScanning = true
        let sources = self.sources
        let hidden = hiddenFolders
        let showPartial = games.isEmpty
        Task.detached(priority: .utility) {
            let report: @Sendable ([Game]) -> Void = { partial in
                Task { @MainActor in
                    self.progressText = "Analyse de tes dossiers… \(partial.count) jeux trouvés"
                    if showPartial { self.publish(partial) }
                }
            }
            let list = LibraryIndexer.scanAll(sources: sources, hidden: hidden, report: report)
            if let data = try? JSONEncoder().encode(list) { try? data.write(to: Self.indexURL, options: .atomic) }
            await MainActor.run {
                self.publish(list)
                self.lastScan = Date()
                self.scanRunning = false
                self.isScanning = false
                if self.progressText?.hasPrefix("Analyse") == true { self.progressText = nil }
                let completions = self.scanCompletions
                self.scanCompletions = []
                completions.forEach { $0() }
                if self.scanPending {
                    self.scanPending = false
                    self.refresh()
                }
            }
        }
    }

    // MARK: Sources liées (sans copie)

    /// Lie une collection complète (console = nil) ou un dossier / un jeu pour une console précise
    func link(_ url: URL, console requested: Console? = nil, quiet: Bool = false) {
        // Un dossier qui contient plusieurs dossiers de consoles (psx, snes…) est une collection complète,
        // même choisi depuis la page d'une console
        var console = requested
        if requested != nil {
            let started = url.startAccessingSecurityScopedResource()
            if Console.forFolder(named: url.lastPathComponent) == nil, LinkedFolders.consoleFolders(in: url).count >= 2 { console = nil }
            if started { url.stopAccessingSecurityScopedResource() }
        }
        guard LinkedFolders.add(url, console: console) else {
            lastImportMessage = "Impossible d'accéder à « \(url.lastPathComponent) »."
            return
        }
        sources = LinkedFolders.sources
        guard !quiet, let source = sources.first(where: { $0.id == url.standardizedFileURL.path }) else { refresh(); return }
        refresh { [weak self] in
            guard let self else { return }
            let mapping = LinkedFolders.consoleFolders(in: source)
            var lines: [String] = []
            for (console, dir) in mapping {
                let path = dir.standardizedFileURL.path
                let count = self.games(for: console).filter { $0.isLinked && $0.consoleRoot.standardizedFileURL.path.hasPrefix(path) }.count
                let suffix = console.available ? "\(count) jeu\(count > 1 ? "x" : "")" : "console pas encore disponible"
                lines.append(source.console == nil ? "• \(dir.lastPathComponent) → \(console.name) : \(suffix)" : "• \(console.name) : \(suffix)")
            }
            var message: String
            if source.isFile {
                message = "« \(source.name) » ajouté à \(source.console?.name ?? "ta bibliothèque"), sans copie."
            } else if mapping.isEmpty {
                message = "Aucun dossier de console reconnu dans « \(source.name) ».\n\nNoms reconnus : dreamcast, psx, ps2, snes, megadrive, gba, gb, gbc, neogeo, fbneo, arcade… Tu peux aussi l'attribuer à une console dans Réglages › Mes sources de jeux."
            } else {
                message = "« \(source.name) » ajouté. Les jeux restent où ils sont, rien n'est copié.\n\n" + lines.joined(separator: "\n")
                if source.console == nil {
                    let unknown = LinkedFolders.unknownFolders(in: source.url).filter { !LinkedFolders.isIgnoredFolder($0) }
                    if !unknown.isEmpty { message += "\n\nPas (encore) gérés : " + unknown.prefix(30).joined(separator: ", ") + (unknown.count > 30 ? "…" : "") }
                }
            }
            self.lastImportMessage = message
        }
    }

    func unlink(_ url: URL) {
        LinkedFolders.remove(url)
        sources = LinkedFolders.sources
        refresh()
    }

    func setConsole(_ console: Console?, for source: LinkedSource) {
        LinkedFolders.setConsole(console, for: source.url)
        sources = LinkedFolders.sources
        refresh()
    }

    func setHidden(_ hidden: Bool, folder: URL) {
        let path = folder.standardizedFileURL.path
        if hidden { hiddenFolders.insert(path) } else { hiddenFolders.remove(path) }
        UserDefaults.standard.set(Array(hiddenFolders), forKey: "retrova.hiddenFolders")
        refresh()
    }

    // MARK: Préparation avant lancement (iCloud, zip)

    /// Fichiers nécessaires au jeu : le jeu, les pistes d'un .cue/.gdi, les disques d'un .m3u
    nonisolated static func requiredFiles(for url: URL, cancellation: CloudFile.Cancellation,
                                          onFile: (URL) throws -> Void) throws {
        try onFile(url)
        let ext = url.pathExtension.lowercased()
        let dir = url.deletingLastPathComponent()
        // Romset d'arcade « clone » : le jeu parent (même dossier) est lu aussi
        if ["zip", "7z"].contains(ext),
           let parent = ArcadeTitles.shared.parent(of: url.deletingPathExtension().lastPathComponent.lowercased()) {
            let parentURL = dir.appendingPathComponent(parent + "." + ext)
            if CloudFile.exists(parentURL) { try onFile(parentURL) }
        }
        if DiscSheet.sheetExtensions.contains(ext) {
            for name in DiscSheet.referencedFiles(in: url) { try onFile(dir.appendingPathComponent(name)) }
        } else if ext == "m3u", let text = try? String(contentsOf: url, encoding: .utf8) {
            for line in text.split(whereSeparator: \.isNewline) {
                let entry = line.trimmingCharacters(in: .whitespaces)
                guard !entry.isEmpty, !entry.hasPrefix("#") else { continue }
                try requiredFiles(for: dir.appendingPathComponent(entry), cancellation: cancellation, onFile: onFile)
            }
        }
    }

    /// Télécharge (iCloud) et extrait (cartouche zippée) ce qu'il faut ; renvoie le jeu prêt à lancer
    func prepareForLaunch(_ game: Game) async -> Game? {
        let needsExtraction = !game.console.keepsArchives && ["zip", "7z"].contains(game.url.pathExtension.lowercased())
        guard game.isLinked || needsExtraction else { return game }
        let cancellation = CloudFile.Cancellation()
        preparingCancellation = cancellation
        preparing = PreparingGame(title: game.title, detail: "Vérification…", fraction: nil)
        defer { preparing = nil; preparingCancellation = nil }

        let update: @Sendable (String, Double?) -> Void = { detail, fraction in
            Task { @MainActor in self.preparing?.detail = detail; self.preparing?.fraction = fraction }
        }
        let result: Result<Game, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try Self.requiredFiles(for: game.url, cancellation: cancellation) { file in
                    guard CloudFile.isInCloud(file) else { return }
                    let total = CloudFile.size(file)
                    let label = "Téléchargement iCloud : \(file.lastPathComponent)"
                    update(label, total > 0 ? 0 : nil)
                    // Progression : on surveille la place occupée par le fichier pendant qu'il arrive
                    let watcher = Task.detached {
                        while !Task.isCancelled {
                            try? await Task.sleep(nanoseconds: 400_000_000)
                            if total > 0 {
                                let done = CloudFile.downloadedBytes(file)
                                let text = "\(label)\n\(ByteCountFormatter.string(fromByteCount: done, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))"
                                update(text, min(1, Double(done) / Double(total)))
                            }
                        }
                    }
                    defer { watcher.cancel() }
                    try CloudFile.download(file, cancellation: cancellation)
                }
                let missing = DiscSheet.missingFiles(for: game.url)
                if !missing.isEmpty {
                    throw CHDConverter.InPlaceError.message("Il manque des pistes pour \(game.title) : \(missing.joined(separator: ", ")).")
                }
                var ready = game
                if needsExtraction {
                    update("Extraction de la ROM…", nil)
                    ready.launchURL = try ROMCache.extract(game)
                }
                return .success(ready)
            } catch {
                return .failure(error)
            }
        }.value
        switch result {
        case .success(let ready):
            refreshCloudState(of: game)
            return ready
        case .failure(let error):
            if case CloudFile.DownloadError.cancelled = error { return nil }
            lastImportMessage = error.localizedDescription
            return nil
        }
    }

    func cancelPreparation() { preparingCancellation?.cancel() }

    /// Remet à jour l'icône « nuage » d'un jeu après téléchargement ou libération
    private func refreshCloudState(of game: Game, forceCloud: Bool = false) {
        guard let index = games.firstIndex(where: { $0.id == game.id }) else { return }
        var list = games
        list[index].inCloud = forceCloud || CloudFile.isInCloud(game.url)
        if !list[index].inCloud { list[index].missingTracks = DiscSheet.missingFiles(for: game.url) }
        publish(list)
    }

    /// Renvoie le jeu (et ses pistes) dans le nuage : il reste dans la bibliothèque, la place est libérée
    func freeSpace(_ game: Game) {
        let cancellation = CloudFile.Cancellation()
        var freed: Int64 = 0
        try? Self.requiredFiles(for: game.url, cancellation: cancellation) { file in
            let size = CloudFile.size(file)
            if CloudFile.evict(file) { freed += size }
        }
        refreshCloudState(of: game, forceCloud: freed > 0)
        lastImportMessage = freed > 0
            ? "\(game.title) est retourné dans iCloud : \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)) libérés. Il se retéléchargera au prochain lancement."
            : "Rien à libérer pour \(game.title) (le jeu n'est pas sur l'iPhone ou n'est pas dans iCloud)."
    }

    func canFreeSpace(_ game: Game) -> Bool {
        game.isLinked && !game.inCloud && CloudFile.isDownloadedCloudItem(game.url)
    }

    @Published private(set) var isImporting = false
    @Published private(set) var progressText: String?

    /// Convertit en .chd les jeux déjà présents (.cue/.gdi/.iso rangés dans leur dossier).
    func convertExistingToCHD() {
        isImporting = true
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var result = CHDConverter.Result()
            let report: (String) -> Void = { text in Task { @MainActor in self.progressText = text.isEmpty ? nil : text } }
            for console in Console.allCases where console.available {
            let root = console.gamesDir
            let folders = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            for folder in folders {
                let r = CHDConverter.convertFolder(folder, console: console, progress: report)
                result.converted += r.converted
                result.savedBytes += r.savedBytes
                result.errors += r.errors
            }
            // .cue/.gdi/.iso posés directement à la racine
            let loose = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
                .filter { console.chdConvertible.contains($0.pathExtension.lowercased()) && DiscSheet.missingFiles(for: $0).isEmpty }
            for sheet in loose {
                let name = sheet.deletingPathExtension().lastPathComponent
                let output = root.appendingPathComponent(name + ".chd")
                let refs = DiscSheet.referencedFiles(in: sheet).map { sheet.deletingLastPathComponent().appendingPathComponent($0) }
                let before = ([sheet] + refs).reduce(Int64(0)) { $0 + ((try? fm.attributesOfItem(atPath: $1.path)[.size] as? Int64) ?? 0) }
                if let error = CHDConverter.convert(sheet, to: output, onProgress: { c, _ in report("Conversion CHD — \(name) : \(Int(c * 100)) %") }) {
                    result.errors.append("\(sheet.lastPathComponent) : \(error)")
                } else {
                    result.converted += 1
                    let after = (try? fm.attributesOfItem(atPath: output.path)[.size] as? Int64) ?? 0
                    result.savedBytes += before - after
                    ([sheet] + refs).forEach { try? fm.removeItem(at: $0) }
                }
            }
            }
            report("")
            let saved = ByteCountFormatter.string(fromByteCount: max(0, result.savedBytes), countStyle: .file)
            var message = result.converted == 0 ? "Aucun jeu à convertir (les .cdi ne sont pas convertibles)." : "\(result.converted) jeu\(result.converted > 1 ? "x" : "") converti\(result.converted > 1 ? "s" : "") en CHD, \(saved) gagnés."
            if !result.errors.isEmpty { message += "\n\n" + result.errors.joined(separator: "\n") }
            await MainActor.run {
                self.isImporting = false
                self.lastImportMessage = message
                self.refresh()
            }
        }
    }

    /// Conversion en .chd des jeux d'un dossier lié (iCloud…), un par un et proprement :
    /// téléchargement, conversion dans un dossier de travail, vérification complète du .chd,
    /// puis le .chd remplace l'original dans le dossier (l'original part dans « Supprimés récemment »).
    func convertLinkedToCHD(_ selection: [Game]? = nil) {
        let candidates = (selection ?? games.filter { $0.isLinked })
            .filter { $0.isLinked && $0.console.chdConvertible.contains($0.url.pathExtension.lowercased()) }
        guard !candidates.isEmpty else {
            lastImportMessage = "Aucun jeu à convertir dans tes dossiers liés (.cue, .gdi ou .iso)."
            return
        }
        isImporting = true
        Task.detached(priority: .userInitiated) {
            let report: @Sendable (String) -> Void = { text in Task { @MainActor in self.progressText = text.isEmpty ? nil : text } }
            var converted: [(old: Game, new: URL)] = []
            var errors: [String] = []
            var saved: Int64 = 0
            for (index, game) in candidates.enumerated() {
                let prefix = candidates.count > 1 ? "[\(index + 1)/\(candidates.count)] " : ""
                switch CHDConverter.convertInPlace(game, progress: { report(prefix + $0) }) {
                case .success(let (chd, gained)):
                    converted.append((game, chd))
                    saved += gained
                case .failure(let error):
                    errors.append("\(game.fileName) : \(error.localizedDescription)")
                }
            }
            report("")
            let savedText = ByteCountFormatter.string(fromByteCount: max(0, saved), countStyle: .file)
            var message = converted.isEmpty ? "Aucun jeu converti."
                : "\(converted.count) jeu\(converted.count > 1 ? "x" : "") converti\(converted.count > 1 ? "s" : "") en CHD dans ton dossier, \(savedText) gagnés.\nLes originaux sont dans « Supprimés récemment » d'iCloud pendant 30 jours."
            if !errors.isEmpty { message += "\n\n" + errors.joined(separator: "\n") }
            await MainActor.run {
                for (old, chd) in converted {
                    let renamed = Game(url: chd, console: old.console, consoleRoot: old.consoleRoot)
                    GameStatsStore.shared.rename(from: old.key, to: renamed.key)
                    Storage.renameStates(from: old.fileName, to: renamed.fileName)
                }
                self.isImporting = false
                self.lastImportMessage = message
                self.refresh()
            }
        }
    }

    /// Dossier (ou fichiers) de BIOS : chaque BIOS est reconnu et rangé pour sa console
    func importBIOS(_ urls: [URL]) {
        isImporting = true
        Task.detached(priority: .userInitiated) {
            let message = BIOSScanner.run(urls) { text in
                Task { @MainActor in self.progressText = text.isEmpty ? nil : text }
            }
            await MainActor.run {
                self.isImporting = false
                self.lastImportMessage = message
                self.refresh()
            }
        }
    }

    static let copyImportsKey = "retrova.copyImports"

    /// Ajout de jeux : par défaut, Rétrova pointe vers les fichiers là où ils sont (aucune copie).
    /// Les BIOS, eux, sont rangés dans l'app (quelques centaines de Ko).
    func importFiles(_ urls: [URL], console: Console = .dreamcast) {
        if !UserDefaults.standard.bool(forKey: Self.copyImportsKey) {
            let bios = urls.filter { url in
                let started = url.startAccessingSecurityScopedResource()
                defer { if started { url.stopAccessingSecurityScopedResource() } }
                return Storage.isBIOSFile(url, console: console)
            }
            if !bios.isEmpty { importBIOS(bios) }
            let games = urls.filter { !bios.contains($0) }
            guard !games.isEmpty else { return }
            if games.count == 1 {
                link(games[0], console: console)
            } else {
                games.forEach { link($0, console: console, quiet: true) }
                lastImportMessage = "\(games.count) éléments ajoutés à \(console.name), sans copie. Ils restent où ils sont."
            }
            return
        }
        isImporting = true
        Task.detached(priority: .userInitiated) {
            let message = GameImporter.run(urls, console: console) { text in
                Task { @MainActor in self.progressText = text.isEmpty ? nil : text }
            }
            await MainActor.run {
                self.isImporting = false
                self.lastImportMessage = message
                self.refresh()
            }
        }
    }

    func delete(_ game: Game) {
        guard !game.isLinked else { return } // un jeu d'un dossier lié se gère dans Fichiers
        let root = game.console.gamesDir.standardizedFileURL.pathComponents
        let parts = game.url.standardizedFileURL.pathComponents
        if parts.count > root.count + 1, Array(parts.prefix(root.count)) == root {
            // Jeu dans son propre dossier (zip/7z extrait, .cue + .bin) : on supprime tout le dossier de premier niveau
            let top = game.console.gamesDir.appendingPathComponent(parts[root.count], isDirectory: true)
            try? FileManager.default.removeItem(at: top)
        } else {
            try? FileManager.default.removeItem(at: game.url)
        }
        refresh()
    }

    nonisolated static func containsGame(_ folder: URL, console: Console) -> Bool {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return false }
        for case let url as URL in e where console.extensions.contains(url.pathExtension.lowercased()) { return true }
        return false
    }
}

// MARK: - Feuilles de disque (.cue / .gdi) et leurs pistes

enum DiscSheet {
    static let sheetExtensions: Set<String> = ["cue", "gdi"]
    static let trackExtensions: Set<String> = ["bin", "raw", "img", "iso", "wav"]

    /// Noms des fichiers de pistes cités par un .cue ou un .gdi
    static func referencedFiles(in sheet: URL) -> [String] {
        guard let data = try? Data(contentsOf: sheet),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return [] }
        var names: [String] = []
        let ext = sheet.pathExtension.lowercased()
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if ext == "cue" {
                guard line.uppercased().hasPrefix("FILE ") else { continue }
                let rest = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if rest.hasPrefix("\""), let close = rest.dropFirst().firstIndex(of: "\"") {
                    names.append(String(rest[rest.index(after: rest.startIndex)..<close]))
                } else if let first = rest.split(separator: " ").first {
                    names.append(String(first))
                }
            } else {
                // GDI : « n° lba type taille fichier offset », le nom peut être entre guillemets
                if let q1 = line.firstIndex(of: "\""), let q2 = line[line.index(after: q1)...].firstIndex(of: "\"") {
                    names.append(String(line[line.index(after: q1)..<q2]))
                } else {
                    let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                    if parts.count >= 6 { names.append(String(parts[4])) }
                }
            }
        }
        return names.map { ($0 as NSString).lastPathComponent }
    }

    static func missingFiles(for game: URL) -> [String] {
        guard sheetExtensions.contains(game.pathExtension.lowercased()) else { return [] }
        let dir = game.deletingLastPathComponent()
        // Une piste encore dans iCloud (« .Track 02.bin.icloud ») compte comme présente
        let present = Set(((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).map {
            CloudFile.realURL(URL(fileURLWithPath: $0)).lastPathComponent.lowercased()
        })
        return referencedFiles(in: game).filter { !present.contains($0.lowercased()) }
    }
}

// MARK: - Import

enum GameImporter {
    /// Copie / extrait les fichiers choisis et renvoie le message à afficher.
    static func run(_ selection: [URL], console: Console, progress: @escaping (String) -> Void = { _ in }) -> String {
        let root = console.gamesDir
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fm = FileManager.default
        var accessed: [URL] = []
        for url in selection where url.startAccessingSecurityScopedResource() { accessed.append(url) }
        defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }

        // Un dossier choisi donne accès à tout son contenu : on le parcourt (sous-dossiers compris).
        // C'est la seule façon de récupérer les .bin d'un .cue : iOS n'autorise que les fichiers choisis.
        var urls: [URL] = []
        for url in selection {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
               let e = fm.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for case let file as URL in e {
                    var sub: ObjCBool = false
                    if fm.fileExists(atPath: file.path, isDirectory: &sub), !sub.boolValue { urls.append(file) }
                }
            } else {
                urls.append(url)
            }
        }

        var games = 0, bios = 0, zips = 0
        var problems: [String] = []
        var createdFolders: [URL] = []   // dossiers de jeux créés pendant cet import (candidats à la conversion CHD)
        var tracks: [URL] = []   // pistes choisies (.bin…), pas encore rangées
        var sheets: [URL] = []

        for url in urls {
            let name = url.lastPathComponent
            let lower = name.lowercased()
            let ext = url.pathExtension.lowercased()
            if Storage.isBIOSFile(url, console: console) {
                if copy(url, to: Storage.bios.appendingPathComponent(lower)) { bios += 1 }
            } else if console.keepsArchives && console.extensions.contains(ext) {
                // Arcade : le .zip est le jeu lui-même (nom de « romset » : mslug.zip, kof98.zip…)
                if copy(url, to: root.appendingPathComponent(name)) { games += 1 }
            } else if console.isCartridge && console.extensions.contains(ext) {
                if copy(url, to: root.appendingPathComponent(name)) { games += 1 }
            } else if console.isCartridge && (ext == "zip" || ext == "7z") {
                // Cartouche compressée : on extrait la ROM à la racine du dossier de la console
                let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                defer { try? fm.removeItem(at: temp) }
                var message: NSString?
                let count: Int
                if ext == "zip" {
                    count = RetrovaUnzip(url.path, temp.path, &message)
                } else {
                    var buffer = [CChar](repeating: 0, count: 512)
                    count = Int(Retrova7zExtract(url.path, temp.path, &buffer, buffer.count))
                    if count < 0 { message = String(cString: buffer) as NSString }
                }
                var found = 0
                if count >= 0, let e = fm.enumerator(at: temp, includingPropertiesForKeys: nil) {
                    for case let rom as URL in e where console.extensions.contains(rom.pathExtension.lowercased()) {
                        try? fm.removeItem(at: root.appendingPathComponent(rom.lastPathComponent))
                        if (try? fm.moveItem(at: rom, to: root.appendingPathComponent(rom.lastPathComponent))) != nil { found += 1 }
                    }
                }
                if found == 0 {
                    problems.append(count < 0 ? "\(name) : \(message.map { String($0) } ?? "extraction impossible")"
                                              : "\(name) ne contient pas de jeu \(console.name) reconnu.")
                } else {
                    zips += 1
                    games += found
                }
            } else if ext == "zip" || ext == "7z" {
                let folder = root.appendingPathComponent(url.deletingPathExtension().lastPathComponent, isDirectory: true)
                try? fm.removeItem(at: folder)
                var message: NSString?
                let count: Int
                if ext == "zip" {
                    count = RetrovaUnzip(url.path, folder.path, &message)
                } else {
                    var buffer = [CChar](repeating: 0, count: 512)
                    count = Int(Retrova7zExtract(url.path, folder.path, &buffer, buffer.count))
                    if count < 0 { message = String(cString: buffer) as NSString }
                }
                if count < 0 || !GameLibrary.containsGame(folder, console: console) {
                    try? fm.removeItem(at: folder)
                    problems.append(count < 0 ? "\(name) : \(message.map { String($0) } ?? "extraction impossible")"
                                              : "\(name) ne contient pas de jeu \(console.name) reconnu.")
                } else {
                    zips += 1
                    createdFolders.append(folder)
                }
            } else if DiscSheet.sheetExtensions.contains(ext) && (ext != "gdi" || console == .dreamcast) {
                sheets.append(url)
            } else if DiscSheet.trackExtensions.contains(ext) && ext != "iso" {
                tracks.append(url)
            } else if console.extensions.contains(ext) {
                if copy(url, to: root.appendingPathComponent(name)) { games += 1 }
            }
        }

        // Chaque .cue/.gdi va dans son propre dossier, avec les pistes qu'il cite
        for sheet in sheets {
            let folder = root.appendingPathComponent(sheet.deletingPathExtension().lastPathComponent, isDirectory: true)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            guard copy(sheet, to: folder.appendingPathComponent(sheet.lastPathComponent)) else { continue }
            createdFolders.append(folder)
            var missing: [String] = []
            for ref in DiscSheet.referencedFiles(in: sheet) {
                if let track = takeTrack(named: ref, near: sheet, from: &tracks) {
                    _ = copy(track, to: folder.appendingPathComponent(ref))
                } else if !fm.fileExists(atPath: folder.appendingPathComponent(ref).path) {
                    missing.append(ref)
                }
            }
            games += 1
            if !missing.isEmpty {
                problems.append("\(sheet.lastPathComponent) : il manque \(missing.joined(separator: ", ")). Utilise + › « Importer un dossier » sur le dossier du jeu, ou importe le .zip / .7z complet.")
            }
        }

        // Pistes importées seules : on les range à côté du .cue/.gdi déjà présent qui les attend
        if !tracks.isEmpty, let e = fm.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let sheet as URL in e where DiscSheet.sheetExtensions.contains(sheet.pathExtension.lowercased()) {
                for ref in DiscSheet.missingFiles(for: sheet) {
                    if let track = takeTrack(named: ref, near: sheet, from: &tracks) {
                        _ = copy(track, to: sheet.deletingLastPathComponent().appendingPathComponent(ref))
                    }
                }
            }
        }
        if !tracks.isEmpty {
            problems.append("Pistes sans .cue/.gdi correspondant, ignorées : \(tracks.map(\.lastPathComponent).sorted().joined(separator: ", ")).")
        }

        // Conversion automatique en .chd (un seul fichier, bien plus léger)
        var converted = 0
        var saved: Int64 = 0
        if CHDConverter.autoConvert {
            for folder in createdFolders {
                let result = CHDConverter.convertFolder(folder, console: console, progress: progress)
                converted += result.converted
                saved += result.savedBytes
                problems.append(contentsOf: result.errors)
            }
        }

        var parts: [String] = []
        if converted > 0 {
            parts.append("\(converted) converti\(converted > 1 ? "s" : "") en CHD (\(ByteCountFormatter.string(fromByteCount: max(0, saved), countStyle: .file)) gagnés)")
        }
        if zips > 0 { parts.append("\(zips) zip\(zips > 1 ? "s" : "") extrait\(zips > 1 ? "s" : "")") }
        if games > 0 { parts.append("\(games) jeu\(games > 1 ? "x" : "")") }
        if bios > 0 { parts.append("\(bios) fichier\(bios > 1 ? "s" : "") BIOS") }
        var message = parts.isEmpty ? "" : "Importé : " + parts.joined(separator: ", ") + "."
        if !problems.isEmpty { message += (message.isEmpty ? "" : "\n\n") + problems.joined(separator: "\n") }
        return message.isEmpty ? "Aucun fichier compatible." : message
    }

    /// Piste du même nom, de préférence dans le même dossier que le .cue/.gdi
    /// (plusieurs jeux ont souvent des « Track 01.bin » homonymes).
    private static func takeTrack(named name: String, near sheet: URL, from tracks: inout [URL]) -> URL? {
        let lower = name.lowercased()
        let dir = sheet.deletingLastPathComponent().standardizedFileURL.path
        let index = tracks.firstIndex { $0.lastPathComponent.lowercased() == lower && $0.deletingLastPathComponent().standardizedFileURL.path == dir }
            ?? tracks.firstIndex { $0.lastPathComponent.lowercased() == lower }
        guard let index else { return nil }
        return tracks.remove(at: index)
    }

    @discardableResult
    private static func copy(_ src: URL, to dest: URL) -> Bool {
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.copyItem(at: src, to: dest)
            return true
        } catch {
            return false
        }
    }
}

// MARK: - Conversion CHD

enum CHDConverter {
    static let autoConvertKey = "retrova.autoCHD"
    static var autoConvert: Bool { UserDefaults.standard.object(forKey: autoConvertKey) as? Bool ?? true }

    private final class ProgressBox {
        let handler: (Double, Double) -> Void
        init(_ handler: @escaping (Double, Double) -> Void) { self.handler = handler }
    }

    /// Convertit une image de disque en .chd. Renvoie nil si tout va bien, sinon le message d'erreur.
    static func convert(_ sheet: URL, to output: URL, onProgress: @escaping (Double, Double) -> Void) -> String? {
        let box = ProgressBox(onProgress)
        let context = Unmanaged.passRetained(box).toOpaque()
        defer { Unmanaged<ProgressBox>.fromOpaque(context).release() }
        var err = [CChar](repeating: 0, count: 512)
        try? FileManager.default.removeItem(at: output)
        let rc = retrova_chd_create_cd(sheet.path, output.path, { ctx, complete, ratio in
            guard let ctx else { return 1 }
            Unmanaged<ProgressBox>.fromOpaque(ctx).takeUnretainedValue().handler(complete, ratio)
            return 1
        }, context, &err, err.count)
        return rc == 0 ? nil : String(cString: err)
    }

    struct Result { var converted = 0; var savedBytes: Int64 = 0; var errors: [String] = [] }

    /// Convertit chaque .cue/.gdi/.iso complet du dossier en « Dreamcast/<nom>.chd ».
    /// Si tout le dossier a été converti, il est supprimé (pistes .bin comprises).
    static func convertFolder(_ folder: URL, console: Console, progress: @escaping (String) -> Void) -> Result {
        let fm = FileManager.default
        var result = Result()
        guard let e = fm.enumerator(at: folder, includingPropertiesForKeys: nil) else { return result }
        var sheets: [URL] = []
        var otherGames = false
        for case let url as URL in e {
            let ext = url.pathExtension.lowercased()
            if console.chdConvertible.contains(ext) { sheets.append(url) }
            else if console.extensions.contains(ext) && ext != "m3u" { otherGames = true }
        }
        // Un .iso cité par un .cue est une piste, pas un jeu à part
        let referenced = Set(sheets.flatMap { DiscSheet.referencedFiles(in: $0).map { $0.lowercased() } })
        sheets = sheets.filter { !($0.pathExtension.lowercased() == "iso" && referenced.contains($0.lastPathComponent.lowercased())) }

        var allOK = !sheets.isEmpty
        let before = folderSize(folder)
        for sheet in sheets {
            if !DiscSheet.missingFiles(for: sheet).isEmpty { allOK = false; continue }
            let name = sheet.deletingPathExtension().lastPathComponent
            let output = console.gamesDir.appendingPathComponent(name + ".chd")
            if let error = convert(sheet, to: output, onProgress: { complete, _ in
                progress("Conversion CHD — \(name) : \(Int(complete * 100)) %")
            }) {
                allOK = false
                result.errors.append("\(sheet.lastPathComponent) : conversion CHD impossible (\(error)). Le jeu reste dans son format d'origine.")
            } else {
                result.converted += 1
            }
        }
        if allOK && !otherGames {
            let after = sheets.reduce(Int64(0)) { sum, sheet in
                let chd = console.gamesDir.appendingPathComponent(sheet.deletingPathExtension().lastPathComponent + ".chd")
                return sum + ((try? fm.attributesOfItem(atPath: chd.path)[.size] as? Int64) ?? 0)
            }
            result.savedBytes = before - after
            try? fm.removeItem(at: folder)
        }
        progress("")
        return result
    }

    enum InPlaceError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    private final class VerifyBox {
        let handler: (Double) -> Void
        init(_ handler: @escaping (Double) -> Void) { self.handler = handler }
    }

    /// Relit le .chd en entier et contrôle son empreinte. nil = intact.
    static func verify(_ chd: URL, onProgress: @escaping (Double) -> Void) -> String? {
        let box = VerifyBox(onProgress)
        let context = Unmanaged.passRetained(box).toOpaque()
        defer { Unmanaged<VerifyBox>.fromOpaque(context).release() }
        var err = [CChar](repeating: 0, count: 512)
        let rc = retrova_chd_verify(chd.path, { ctx, complete, _ in
            guard let ctx else { return 1 }
            Unmanaged<VerifyBox>.fromOpaque(ctx).takeUnretainedValue().handler(complete)
            return 1
        }, context, &err, err.count)
        return rc == 0 ? nil : String(cString: err)
    }

    /// Un jeu d'un dossier lié devient un .chd à la même place ; renvoie le .chd et les octets gagnés.
    static func convertInPlace(_ game: Game, progress: @escaping (String) -> Void) -> Swift.Result<(URL, Int64), Error> {
        let fm = FileManager.default
        let sheet = game.url
        let name = sheet.deletingPathExtension().lastPathComponent
        let destination = sheet.deletingLastPathComponent().appendingPathComponent(name + ".chd")
        if CloudFile.exists(destination) { return .failure(InPlaceError.message("un \(name).chd existe déjà à côté.")) }

        // 1. Récupérer le jeu complet (pistes comprises) depuis iCloud
        let cancellation = CloudFile.Cancellation()
        var sources: [URL] = []
        do {
            try GameLibrary.requiredFiles(for: sheet, cancellation: cancellation) { file in
                sources.append(file)
                if CloudFile.isInCloud(file) {
                    progress("Téléchargement — \(file.lastPathComponent)")
                    try CloudFile.download(file, cancellation: cancellation)
                }
            }
        } catch { return .failure(error) }
        let missing = DiscSheet.missingFiles(for: sheet)
        if !missing.isEmpty { return .failure(InPlaceError.message("pistes manquantes : \(missing.joined(separator: ", ")).")) }
        let before = sources.reduce(Int64(0)) { $0 + CloudFile.size($1) }

        // 2. Assez de place pour le .chd dans le dossier de travail ?
        let work = fm.temporaryDirectory.appendingPathComponent("Conversion-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        if let free = try? work.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free < before + 200_000_000 {
            return .failure(InPlaceError.message("pas assez de place sur l'iPhone (il faut environ \(ByteCountFormatter.string(fromByteCount: before, countStyle: .file)) de libre)."))
        }

        // 3. Conversion puis vérification complète
        let output = work.appendingPathComponent(name + ".chd")
        if let error = convert(sheet, to: output, onProgress: { c, _ in progress("Conversion CHD — \(name) : \(Int(c * 100)) %") }) {
            return .failure(InPlaceError.message(error))
        }
        if let error = verify(output, onProgress: { c in progress("Vérification — \(name) : \(Int(c * 100)) %") }) {
            return .failure(InPlaceError.message("vérification échouée (\(error)), l'original est conservé."))
        }

        // 4. Le .chd rejoint le dossier lié, puis l'original est retiré
        progress("Envoi du .chd — \(name)")
        do { try CloudFile.coordinatedCopy(from: output, to: destination) } catch {
            return .failure(InPlaceError.message("écriture du .chd impossible (\(error.localizedDescription)), l'original est conservé."))
        }
        let after = CloudFile.size(output)
        guard CloudFile.size(destination) == after else {
            CloudFile.coordinatedDelete(destination)
            return .failure(InPlaceError.message("copie du .chd incomplète, l'original est conservé."))
        }
        // Les .m3u du dossier qui citaient l'ancien fichier pointent maintenant vers le .chd
        let dir = sheet.deletingLastPathComponent()
        for m3u in ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []) where m3u.pathExtension.lowercased() == "m3u" {
            guard let text = try? String(contentsOf: m3u, encoding: .utf8), text.contains(sheet.lastPathComponent) else { continue }
            try? text.replacingOccurrences(of: sheet.lastPathComponent, with: destination.lastPathComponent)
                .write(to: m3u, atomically: true, encoding: .utf8)
        }
        for file in sources { CloudFile.coordinatedDelete(file) }
        return .success((destination, before - after))
    }

    static func folderSize(_ folder: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
