import Foundation
import CryptoKit

/// Rangement des fiches et des médias exactement comme ES-DE (mêmes dossiers, mêmes noms de fichiers) :
///   Fichiers › Rétrova › downloaded_media › psx › covers › Ape Escape.png
///   Fichiers › Rétrova › downloaded_media › psx › videos › Ape Escape.mp4
///   Fichiers › Rétrova › gamelists › psx › gamelist.xml
/// Un dossier downloaded_media ou gamelists d'ES-DE (PC, Android, Steam Deck) peut être copié tel quel dans
/// Rétrova, et ceux de Rétrova dans ES-DE. Un jeu rangé dans un sous-dossier garde ce sous-dossier, comme ES-DE.
enum ESDE {
    static var mediaRoot: URL { Storage.documents.appendingPathComponent("downloaded_media", isDirectory: true) }
    static var gamelistsRoot: URL { Storage.documents.appendingPathComponent("gamelists", isDirectory: true) }

    static func mediaFolder(_ console: Console) -> URL {
        mediaRoot.appendingPathComponent(console.folderName, isDirectory: true)
    }

    static func gamelistURL(_ console: Console) -> URL {
        gamelistsRoot.appendingPathComponent(console.folderName, isDirectory: true)
            .appendingPathComponent("gamelist.xml")
    }

    /// Dossier ES-DE de chaque type de média
    static func folder(_ kind: ScrapedMedia.Kind) -> String {
        switch kind {
        case .cover: return "covers"
        case .screenshot: return "screenshots"
        case .logo: return "marquees"
        case .video: return "videos"
        case .titleScreen: return "titlescreens"
        case .backCover: return "backcovers"
        case .box3D: return "3dboxes"
        case .mixImage: return "miximages"
        case .physicalMedia: return "physicalmedia"
        case .fanArt: return "fanart"
        case .manual: return "manuals"
        }
    }

    /// Chemin du jeu depuis le dossier de la console, avec son extension : « Crazy Taxi/Crazy Taxi.gdi »
    /// Tiré de l'identifiant du jeu (« ps1:/Crazy Taxi/Crazy Taxi.gdi »), déjà calculé : aucun accès disque
    static func relativePath(_ game: Game) -> String {
        let key = game.key
        var relative: Substring
        if key.hasPrefix("/") {
            relative = key.dropFirst()
        } else if let separator = key.range(of: ":/") {
            relative = key[separator.upperBound...]
        } else {
            return game.url.lastPathComponent
        }
        while relative.hasPrefix("/") { relative = relative.dropFirst() }
        let path = relative.isEmpty ? game.url.lastPathComponent : String(relative)
        // Jeu en dossier : ES-DE n'y voit un jeu que si le nom porte une extension de la console (make_systems.py)
        return game.isFolderGame ? path + "." + game.console.folderName + "dir" : path
    }

    /// Même chemin sans l'extension : nom des médias du jeu (« Crazy Taxi/Crazy Taxi »)
    static func stem(ofRelativePath relative: String) -> String {
        guard let dot = relative.lastIndex(of: "."), relative[dot...].contains("/") == false else { return relative }
        return String(relative[..<dot])
    }

    /// Médias d'un type pour un jeu, quelle que soit l'extension
    static func existingFiles(_ kind: ScrapedMedia.Kind, stem: String, console: Console) -> [URL] {
        let folder = mediaFolder(console).appendingPathComponent(Self.folder(kind), isDirectory: true)
        let base = folder.appendingPathComponent(stem)
        let directory = base.deletingLastPathComponent()
        let name = base.lastPathComponent
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { ($0 as NSString).deletingPathExtension == name && $0 != name }
            .map { directory.appendingPathComponent($0) }
    }

    /// Jaquette d'un jeu, lue hors du fil principal par CoverLoader
    static func coverFile(for game: Game) -> URL? {
        let stem = stem(ofRelativePath: relativePath(game))
        let folder = mediaFolder(game.console).appendingPathComponent("covers", isDirectory: true)
        for ext in ["png", "jpg", "jpeg", "webp"] {
            let url = folder.appendingPathComponent(stem + "." + ext)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    /// Tous les médias d'une console : type (« covers ») → nom du jeu sans extension → fichier relatif au
    /// dossier de la console (« covers/Ape Escape.png »). Lu une fois, hors du fil principal.
    static func scanMedia(_ console: Console) -> [String: [String: String]] {
        let root = mediaFolder(console)
        var result: [String: [String: String]] = [:]
        let fm = FileManager.default
        for kind in ScrapedMedia.Kind.allCases {
            let name = folder(kind)
            let folderURL = root.appendingPathComponent(name, isDirectory: true)
            guard let walker = fm.enumerator(at: folderURL, includingPropertiesForKeys: [.isRegularFileKey],
                                             options: [.skipsHiddenFiles]) else { continue }
            var prefix = folderURL.standardizedFileURL.path
            if !prefix.hasSuffix("/") { prefix += "/" }
            var table: [String: String] = [:]
            for case let file as URL in walker {
                guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let path = file.standardizedFileURL.path
                guard path.hasPrefix(prefix) else { continue }
                let relative = String(path.dropFirst(prefix.count))
                let key = stem(ofRelativePath: relative)
                if table[key] == nil { table[key] = name + "/" + relative }
            }
            if !table.isEmpty { result[name] = table }
        }
        return result
    }
}

// MARK: - gamelist.xml

/// Un élément de gamelist.xml (<game>, <folder>) et ses informations dans l'ordre du fichier.
/// Les informations qu'ES-DE connaît et que Rétrova n'utilise pas (favorite, hidden, playcount, sortname…)
/// sont gardées telles quelles et réécrites.
struct GamelistEntry: Sendable {
    var tag: String
    var fields: [Field]

    struct Field: Sendable {
        var name: String
        var value: String
    }

    var path: String? { fields.first { $0.name == "path" }.map { Gamelist.normalize($0.value) } }

    func value(_ name: String) -> String? {
        fields.first { $0.name == name }.map(\.value).flatMap { $0.isEmpty ? nil : $0 }
    }

    mutating func set(_ name: String, _ value: String?) {
        if let value, !value.isEmpty {
            if let index = fields.firstIndex(where: { $0.name == name }) {
                fields[index].value = value
            } else {
                fields.append(Field(name: name, value: value))
            }
        } else {
            fields.removeAll { $0.name == name }
        }
    }
}

struct Gamelist: Sendable {
    /// Bloc <alternativeEmulator> d'ES-DE, recopié tel quel
    var header: String?
    var entries: [GamelistEntry] = []
    /// Chemin du jeu (« Crazy Taxi/Crazy Taxi.gdi ») → position dans `entries`
    var index: [String: Int] = [:]

    mutating func reindex() {
        index = [:]
        for (position, entry) in entries.enumerated() where entry.tag == "game" {
            if let path = entry.path { index[path] = position }
        }
    }

    /// « ./Crazy Taxi/Crazy Taxi.gdi » → « Crazy Taxi/Crazy Taxi.gdi »
    static func normalize(_ path: String) -> String {
        var value = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("./") { value.removeFirst(2) }
        return value
    }

    // MARK: Lecture

    static func read(_ url: URL) -> Gamelist {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return Gamelist() }
        var list = Gamelist()
        if let start = text.range(of: "<alternativeEmulator"),
           let end = text.range(of: "</alternativeEmulator>", range: start.upperBound..<text.endIndex) {
            list.header = String(text[start.lowerBound..<end.upperBound])
        }
        // Seule la partie <gameList> est lue : le fichier d'ES-DE a deux éléments racines
        guard let start = text.range(of: "<gameList"),
              let end = text.range(of: "</gameList>", options: .backwards) else { return list }
        let body = String(text[start.lowerBound..<end.upperBound])
        let reader = GamelistReader()
        let parser = XMLParser(data: Data(body.utf8))
        parser.delegate = reader
        parser.parse()
        list.entries = reader.entries
        list.reindex()
        return list
    }

    // MARK: Écriture

    func xml() -> String {
        var out = "<?xml version=\"1.0\"?>\n"
        if let header { out += header + "\n" }
        out += "<gameList>\n"
        for entry in entries {
            out += "\t<\(entry.tag)>\n"
            for field in entry.fields {
                out += "\t\t<\(field.name)>\(Self.escape(field.value))</\(field.name)>\n"
            }
            out += "\t</\(entry.tag)>\n"
        }
        out += "</gameList>\n"
        return out
    }

    func write(to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(xml().utf8).write(to: url, options: .atomic)
    }

    static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default: out.append(ch)
            }
        }
        return out
    }

    // MARK: Fiche Rétrova ↔ informations ES-DE

    private static let iso = ISO8601DateFormatter()

    /// Informations d'ES-DE lues dans une fiche
    static func metadata(from entry: GamelistEntry) -> GameMetadata {
        var meta = GameMetadata()
        meta.title = entry.value("name")
        meta.summary = entry.value("desc")
        if let raw = entry.value("rating"), let value = Double(raw), value > 0 {
            meta.rating = Int((min(1, value) * 100).rounded())
        }
        meta.releaseDate = entry.value("releasedate").flatMap(readDate)
        meta.developer = entry.value("developer")
        meta.publisher = entry.value("publisher")
        meta.genre = entry.value("genre")
        meta.players = entry.value("players")
        meta.summarySource = entry.value("retrova_summarysource")
        meta.sources = entry.value("retrova_sources")?.components(separatedBy: "|").filter { !$0.isEmpty } ?? []
        if let raw = entry.value("retrova_origins") {
            var map: [String: String] = [:]
            for pair in raw.components(separatedBy: "|") {
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                if parts.count == 2 { map[parts[0]] = parts[1] }
            }
            meta.origins = map
        }
        meta.userEdited = entry.value("retrova_edited") == "true"
        if let raw = entry.value("retrova_updated"), let date = iso.date(from: raw) { meta.updated = date }
        return meta
    }

    /// Fiche écrite au format d'ES-DE ; les informations inconnues de Rétrova restent à leur place
    static func entry(for meta: GameMetadata, path: String, fallbackName: String, keeping existing: GamelistEntry?) -> GamelistEntry {
        var entry = existing ?? GamelistEntry(tag: "game", fields: [])
        entry.set("path", "./" + path)
        entry.set("name", meta.title ?? entry.value("name") ?? fallbackName)
        entry.set("desc", meta.summary)
        entry.set("rating", meta.rating.map { formatRating($0) })
        entry.set("releasedate", meta.releaseDate.map(writeDate))
        entry.set("developer", meta.developer)
        entry.set("publisher", meta.publisher)
        entry.set("genre", meta.genre)
        entry.set("players", meta.players)
        entry.set("retrova_summarysource", meta.summarySource)
        entry.set("retrova_sources", meta.sources.isEmpty ? nil : meta.sources.joined(separator: "|"))
        let origins = (meta.origins ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        entry.set("retrova_origins", origins.isEmpty ? nil : origins.joined(separator: "|"))
        entry.set("retrova_edited", meta.userEdited ? "true" : nil)
        entry.set("retrova_updated", iso.string(from: meta.updated))
        // ES-DE écrit le chemin en premier, puis le nom
        let order = ["path", "name"]
        let head = order.compactMap { name in entry.fields.first { $0.name == name } }
        entry.fields = head + entry.fields.filter { !order.contains($0.name) }
        return entry
    }

    /// Note sur 100 → note ES-DE entre 0 et 1 (« 0.8 »)
    private static func formatRating(_ value: Int) -> String {
        let scaled = Double(max(0, min(100, value))) / 100
        var text = String(format: "%.2f", scaled)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// « 1999-06-19 » → « 19990619T000000 » ; année seule → 1er janvier, comme ES-DE
    private static func writeDate(_ raw: String) -> String {
        let digits = raw.prefix(10).split(separator: "-").map(String.init)
        let year = digits.first.map { String($0.prefix(4)) } ?? ""
        let month = digits.count > 1 ? digits[1].padding(toLength: 2, withPad: "0", startingAt: 0) : "01"
        let day = digits.count > 2 ? digits[2].padding(toLength: 2, withPad: "0", startingAt: 0) : "01"
        return "\(year)\(month)\(day)T000000"
    }

    /// « 19990619T000000 » → « 1999-06-19 » ; « 19990101T000000 » → « 1999 »
    private static func readDate(_ raw: String) -> String? {
        let digits = raw.prefix(8)
        guard digits.count == 8, digits.allSatisfy(\.isNumber) else { return raw.count >= 4 ? String(raw.prefix(4)) : nil }
        let year = digits.prefix(4), month = digits.dropFirst(4).prefix(2), day = digits.suffix(2)
        if year == "1970" && month == "01" && day == "01" { return nil }
        if month == "01" && day == "01" { return String(year) }
        return "\(year)-\(month)-\(day)"
    }
}

/// Lecture des éléments <game> et <folder> de <gameList>
private final class GamelistReader: NSObject, XMLParserDelegate {
    var entries: [GamelistEntry] = []
    private var depth = 0
    private var current: GamelistEntry?
    private var fieldName: String?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        depth += 1
        if depth == 2 {
            current = GamelistEntry(tag: name, fields: [])
        } else if depth == 3 {
            fieldName = name
            text = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if depth == 3 { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if depth == 3, let field = fieldName {
            current?.fields.append(.init(name: field, value: text.trimmingCharacters(in: .whitespacesAndNewlines)))
            fieldName = nil
        } else if depth == 2, let entry = current {
            entries.append(entry)
            current = nil
        }
        depth -= 1
    }
}

// MARK: - Fiches des jeux

/// Fiches des jeux : un gamelist.xml par console, lu une fois (au démarrage, hors du fil principal) puis
/// gardé en mémoire ; les médias sont retrouvés d'après le nom du jeu, comme ES-DE. Un jeu scrapé redessine
/// les écrans qui l'affichent ; les fichiers sont réécrits quelques secondes après, en arrière-plan.
@MainActor
final class GameMetadataStore: ObservableObject {
    static let shared = GameMetadataStore()

    @Published private(set) var revision = 0
    private var cache: [String: GameMetadata?] = [:]
    private var lists: [Console: Gamelist] = [:]
    private var media: [Console: [String: [String: String]]] = [:]
    private var paths: [String: String] = [:]
    private var dirty: Set<Console> = []
    private var flushTask: Task<Void, Never>?
    private var preparing: Set<Console> = []
    private var migrated = false

    // MARK: Chemins

    /// Chemin du jeu dans gamelist.xml, calculé une seule fois par jeu
    func path(_ game: Game) -> String {
        if let known = paths[game.key] { return known }
        let value = ESDE.relativePath(game)
        paths[game.key] = value
        return value
    }

    /// Nom des médias du jeu, sans extension
    func stem(_ game: Game) -> String { ESDE.stem(ofRelativePath: path(game)) }

    // MARK: Lecture

    private func gamelist(_ console: Console) -> Gamelist {
        if let list = lists[console] { return list }
        HangDetector.mark("gamelist.xml \(console.folderName)")
        let list = Gamelist.read(ESDE.gamelistURL(console))
        lists[console] = list
        return list
    }

    private func mediaIndex(_ console: Console) -> [String: [String: String]] {
        if let table = media[console] { return table }
        HangDetector.mark("Médias \(console.folderName)")
        let table = ESDE.scanMedia(console)
        media[console] = table
        return table
    }

    /// Lit d'avance les gamelist.xml et les médias des consoles, hors du fil principal, et reprend une fois
    /// les anciennes fiches (dossier « Fiches » des builds précédents)
    func prepare(_ games: [Game]) {
        let consoles = Set(games.map(\.console)).subtracting(lists.keys).subtracting(preparing)
        if !migrated {
            migrated = true
            if FileManager.default.fileExists(atPath: LegacyFiches.root.path) {
                let snapshot = games
                Task.detached(priority: .utility) {
                    let moved = LegacyFiches.migrate(snapshot)
                    await MainActor.run { GameMetadataStore.shared.adopt(moved) }
                }
            }
        }
        guard !consoles.isEmpty else { return }
        preparing.formUnion(consoles)
        Task.detached(priority: .utility) {
            var read: [(Console, Gamelist, [String: [String: String]])] = []
            for console in consoles {
                read.append((console, Gamelist.read(ESDE.gamelistURL(console)), ESDE.scanMedia(console)))
            }
            await MainActor.run {
                let store = GameMetadataStore.shared
                for (console, list, table) in read {
                    store.preparing.remove(console)
                    if store.lists[console] == nil { store.lists[console] = list }
                    if store.media[console] == nil { store.media[console] = table }
                }
            }
        }
    }

    func metadata(for game: Game) -> GameMetadata? {
        if let cached = cache[game.key] { return cached }
        let console = game.console
        let list = gamelist(console)
        var meta: GameMetadata? = list.index[path(game)].map { Gamelist.metadata(from: list.entries[$0]) }
        let files = mediaIndex(console)
        let stem = stem(game)
        for kind in ScrapedMedia.Kind.allCases {
            if let file = files[ESDE.folder(kind)]?[stem] {
                if meta == nil { meta = GameMetadata() }
                meta?.setFile(kind, file)
            }
        }
        cache[game.key] = .some(meta)
        return meta
    }

    func hasMetadata(_ game: Game) -> Bool { metadata(for: game) != nil }

    func mediaURL(_ file: String?, console: Console) -> URL? {
        guard let file else { return nil }
        return ESDE.mediaFolder(console).appendingPathComponent(file)
    }

    /// Jaquette scrapée, lue par CoverLoader avant toute autre
    nonisolated static func coverFile(for game: Game) -> URL? { ESDE.coverFile(for: game) }

    // MARK: Écriture

    func save(_ metadata: GameMetadata, for game: Game) {
        let console = game.console
        var list = gamelist(console)
        let path = path(game)
        let existing = list.index[path].map { list.entries[$0] }
        let entry = Gamelist.entry(for: metadata, path: path, fallbackName: game.title, keeping: existing)
        if let position = list.index[path] {
            list.entries[position] = entry
        } else {
            list.entries.append(entry)
            list.index[path] = list.entries.count - 1
        }
        lists[console] = list
        var files = mediaIndex(console)
        let stem = stem(game)
        for kind in ScrapedMedia.Kind.allCases {
            if let file = metadata.file(kind) { files[ESDE.folder(kind), default: [:]][stem] = file }
        }
        media[console] = files
        cache[game.key] = .some(metadata)
        dirty.insert(console)
        scheduleFlush()
        revision += 1
    }

    func remove(_ game: Game) {
        let console = game.console
        let stem = stem(game)
        for kind in ScrapedMedia.Kind.allCases {
            for file in ESDE.existingFiles(kind, stem: stem, console: console) { try? FileManager.default.removeItem(at: file) }
            media[console]?[ESDE.folder(kind)]?[stem] = nil
        }
        var list = gamelist(console)
        if let position = list.index[path(game)] {
            list.entries.remove(at: position)
            list.reindex()
            lists[console] = list
            dirty.insert(console)
            scheduleFlush()
        }
        cache[game.key] = .some(nil)
        revision += 1
    }

    /// Écrit tout de suite, sur ce fil, les gamelist.xml modifiés : avant qu'ES-DE les lise
    func flushNow() {
        flushTask?.cancel()
        let pending = dirty.compactMap { console in lists[console].map { (ESDE.gamelistURL(console), $0) } }
        dirty.removeAll()
        for (url, list) in pending { list.write(to: url) }
    }

    /// Relit les gamelist.xml et les médias depuis le disque : après ES-DE (scraper, fiches modifiées)
    func reloadFromDisk() {
        flushTask?.cancel()
        dirty.removeAll()
        cache.removeAll()
        lists.removeAll()
        media.removeAll()
        revision += 1
    }

    /// Efface toutes les fiches et tous les médias (Réglages › Scraper › Avancé)
    func removeAll() {
        flushTask?.cancel()
        dirty.removeAll()
        try? FileManager.default.removeItem(at: ESDE.mediaRoot)
        try? FileManager.default.removeItem(at: ESDE.gamelistsRoot)
        try? FileManager.default.removeItem(at: LegacyFiches.root)
        cache.removeAll()
        lists.removeAll()
        media.removeAll()
        revision += 1
    }

    private func scheduleFlush() {
        flushTask?.cancel()
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Écrit tout de suite les gamelist.xml modifiés (fin d'un scraping, appli mise en arrière-plan)
    func flush() {
        guard !dirty.isEmpty else { return }
        let pending = dirty.compactMap { console in lists[console].map { (ESDE.gamelistURL(console), $0) } }
        dirty.removeAll()
        Task.detached(priority: .utility) {
            for (url, list) in pending { list.write(to: url) }
        }
    }

    /// Anciennes fiches reprises : leurs médias sont déjà dans downloaded_media
    private func adopt(_ moved: [(Game, GameMetadata)]) {
        media.removeAll()
        cache.removeAll()
        for (game, meta) in moved {
            var merged = metadata(for: game) ?? GameMetadata()
            if merged.title == nil && merged.summary == nil && merged.genre == nil {
                var text = meta
                for kind in ScrapedMedia.Kind.allCases { text.setFile(kind, merged.file(kind)) }
                merged = text
            }
            save(merged, for: game)
        }
        flush()
        revision += 1
    }
}

// MARK: - Anciennes fiches (builds 160 à 169)

/// Fiches des builds précédents (Fichiers › Rétrova › Fiches › <console> › <jeu>-<empreinte>.json et leurs
/// images à côté) : déplacées une fois dans l'arborescence d'ES-DE, sans rien re-télécharger
enum LegacyFiches {
    static var root: URL { Storage.documents.appendingPathComponent("Fiches", isDirectory: true) }

    /// Ancien nom de fichier : « Crazy Taxi 2 (Europe)-3fa2c1 »
    private static func baseName(for game: Game) -> String {
        let stem = game.url.deletingPathExtension().lastPathComponent
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "_")
        let digits = Array("0123456789abcdef")
        var digest = ""
        for byte in SHA256.hash(data: Data(game.key.utf8)).prefix(3) {
            digest.append(digits[Int(byte >> 4)])
            digest.append(digits[Int(byte & 0x0F)])
        }
        return "\(stem.prefix(80))-\(digest)"
    }

    static func migrate(_ games: [Game]) -> [(Game, GameMetadata)] {
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var moved: [(Game, GameMetadata)] = []
        for game in games {
            let folder = root.appendingPathComponent(game.console.folderName, isDirectory: true)
            let json = folder.appendingPathComponent(baseName(for: game) + ".json")
            guard let data = try? Data(contentsOf: json),
                  var meta = try? decoder.decode(GameMetadata.self, from: data) else { continue }
            let stem = ESDE.stem(ofRelativePath: ESDE.relativePath(game))
            for kind in ScrapedMedia.Kind.allCases {
                guard let old = meta.file(kind) else { continue }
                meta.setFile(kind, nil)
                let source = folder.appendingPathComponent(old)
                guard fm.fileExists(atPath: source.path) else { continue }
                let ext = source.pathExtension.isEmpty ? "png" : source.pathExtension
                let relative = ESDE.folder(kind) + "/" + stem + "." + ext
                let destination = ESDE.mediaFolder(game.console).appendingPathComponent(relative)
                try? fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: destination.path) {
                    try? fm.removeItem(at: source)
                } else {
                    try? fm.moveItem(at: source, to: destination)
                }
                meta.setFile(kind, relative)
            }
            try? fm.removeItem(at: json)
            moved.append((game, meta))
        }
        // Le cache libretro part ; le dossier Fiches disparaît dès qu'il ne contient plus aucune fiche
        // (celles des jeux pas encore listés seront reprises au prochain lancement)
        try? fm.removeItem(at: root.appendingPathComponent("_libretro", isDirectory: true))
        let remaining = fm.enumerator(atPath: root.path)?.contains { ($0 as? String)?.hasSuffix(".json") == true } ?? false
        if !remaining { try? fm.removeItem(at: root) }
        return moved
    }
}
