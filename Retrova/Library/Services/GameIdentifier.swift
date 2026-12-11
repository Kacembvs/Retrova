import Compression
import Foundation
import SwiftUI

// MARK: - Base de référence (CRC32 → nom propre)

/// Noms de jeux d'après les DAT de No-Intro (via libretro-database, CC BY-SA 4.0) : `assets/identify/<clé>.tsv`,
/// générés par `scripts/make_identify_db.py`. Une ligne = « CRC32 (hex)\ttaille\tnom ».
final class IdentifyDatabase: @unchecked Sendable {
    static let shared = IdentifyDatabase()
    private var tables: [String: [UInt32: String]] = [:]
    private let lock = NSLock()

    /// Bases consultées pour un jeu, la plus probable d'abord (une console sœur sert à repérer un jeu rangé au mauvais endroit)
    static func datKeys(for console: Console) -> [String] {
        switch console {
        case .gb: return ["gb", "gbc"]
        case .gbc: return ["gbc", "gb"]
        case .gba: return ["gba"]
        case .nes, .famicom: return ["nes"]
        case .fds: return ["fds"]
        case .snes, .sfc: return ["snes"]
        case .megadrive, .genesis: return ["md"]
        case .mastersystem: return ["sms"]
        case .gamegear: return ["gg"]
        case .pcengine, .tg16: return ["pce", "sgx"]
        case .supergrafx: return ["sgx", "pce"]
        case .ngp: return ["ngp", "ngpc"]
        case .ngpc: return ["ngpc", "ngp"]
        default: return []
        }
    }

    /// Console dont la base a reconnu le jeu, seulement pour les consoles jumelles qui partagent leurs moteurs
    /// (Neo Geo Pocket / Color, Game Boy / Color) ; pour les autres, la console du dossier est gardée.
    static func console(forDat key: String, original: Console) -> Console {
        switch key {
        case "ngp": return original == .ngpc ? .ngp : original
        case "ngpc": return original == .ngp ? .ngpc : original
        case "gb": return original == .gbc ? .gb : original
        case "gbc": return original == .gb ? .gbc : original
        default: return original
        }
    }

    private func table(_ key: String) -> [UInt32: String] {
        lock.lock()
        if let cached = tables[key] { lock.unlock(); return cached }
        lock.unlock()
        var result: [UInt32: String] = [:]
        if let url = Bundle.main.resourceURL?.appendingPathComponent("assets/identify/\(key).tsv"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            result.reserveCapacity(text.count / 70)
            text.enumerateLines { line, _ in
                let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
                guard parts.count == 3, let crc = UInt32(parts[0], radix: 16) else { return }
                result[crc] = String(parts[2])
            }
        }
        lock.lock()
        tables[key] = result
        lock.unlock()
        return result
    }

    // MARK: Second essai : même taille et nom très proche (anciens dumps dont l'empreinte diffère)

    struct Entry { let name: String; let size: Int64; let tokens: Set<String> }
    private var entryTables: [String: [Entry]] = [:]

    private func entries(_ key: String) -> [Entry] {
        lock.lock()
        if let cached = entryTables[key] { lock.unlock(); return cached }
        lock.unlock()
        var result: [Entry] = []
        if let url = Bundle.main.resourceURL?.appendingPathComponent("assets/identify/\(key).tsv"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            text.enumerateLines { line, _ in
                let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
                guard parts.count == 3, let size = Int64(parts[1]) else { return }
                let name = String(parts[2])
                result.append(Entry(name: name, size: size, tokens: Set(Self.tokens(name))))
            }
        }
        lock.lock()
        entryTables[key] = result
        lock.unlock()
        return result
    }

    /// Mots d'un nom de jeu : sans numéro de tête, sans (régions) ni [tags], en minuscules
    static func tokens(_ text: String) -> [String] {
        var t = text.replacingOccurrences(of: "\\([^)]*\\)|\\[[^\\]]*\\]", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "^\\s*\\d{2,3}(?!\\d)[.\\-_)]?\\s*", with: "", options: .regularExpression)
        let cleaned = t.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }
        let synonyms = ["championship": "champ"]
        let ignored: Set<String> = ["puzzle"]
        return String(cleaned).split(separator: " ").map(String.init).compactMap { word in
            let word = synonyms[word] ?? word
            return ignored.contains(word) ? nil : word
        }
    }

    /// Titre sans (régions) ni [tags] : deux noms de la base qui ne diffèrent que par la région s'affichent pareil
    static func plainTitle(_ name: String) -> String {
        name.replacingOccurrences(of: "\\([^)]*\\)|\\[[^\\]]*\\]", with: " ", options: .regularExpression)
            .split(separator: " ").joined(separator: " ").lowercased()
    }

    enum NameMatch { case sure(name: String, key: String), probable(name: String) }

    /// `sure` : même taille et nom identique ou contenu dans un nom de la base, tous les candidats s'affichant pareil
    /// (seule la région diffère) ; `probable` : plusieurs titres différents possibles (seulement signalé)
    func nameMatch(fileStem: String, size: Int64, keys: [String]) -> NameMatch? {
        let file = Set(Self.tokens(fileStem))
        guard file.count >= 2, size > 0 else { return nil }
        var exact: [(name: String, key: String)] = []
        var partial: [(score: Double, name: String, key: String)] = []
        for key in keys {
            for entry in entries(key) where entry.size == size {
                if entry.tokens == file { exact.append((entry.name, key)); continue }
                guard file.isSubset(of: entry.tokens) else { continue }
                let score = Double(file.count) / Double(entry.tokens.count)
                if score >= 0.5 { partial.append((score, entry.name, key)) }
            }
        }
        var candidates = exact
        if candidates.isEmpty, let top = partial.map({ $0.score }).max() {
            candidates = partial.filter { $0.score == top }.map { ($0.name, $0.key) }
        }
        guard let first = candidates.first else { return nil }
        let titles = Set(candidates.map { Self.plainTitle($0.name) })
        return titles.count == 1 ? .sure(name: first.name, key: first.key) : .probable(name: first.name)
    }

    /// Nom et base où le CRC est connu
    func lookup(_ crc: UInt32, keys: [String]) -> (name: String, key: String)? {
        for key in keys {
            if let name = table(key)[crc] { return (name, key) }
        }
        return nil
    }
}

// MARK: - Résultats gardés

/// Jeu reconnu : nom propre de la base, console, CRC32 (clé = identifiant stable du jeu, `Game.key`).
struct IdentifiedGame: Codable, Sendable {
    var name: String
    var console: String
    var crc: String
    /// Reconnu par le nom et la taille seulement (l'empreinte diffère de la base : ancien dump, ou version modifiée)
    var byName: Bool?
}

/// Résultats gardés dans Application Support/identification.json
final class IdentificationStore: @unchecked Sendable {
    static let shared = IdentificationStore()
    private var records: [String: IdentifiedGame]?
    private var hashes: [String: String]?
    private let lock = NSLock()

    private var hashesURL: URL { fileURL.deletingLastPathComponent().appendingPathComponent("identification-empreintes.json") }

    private func loadedHashes() -> [String: String] {
        if let hashes { return hashes }
        let read = (try? Data(contentsOf: hashesURL)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        hashes = read
        return read
    }

    /// Empreinte (CRC32 hex) d'un jeu non reconnu : sert à repérer deux fichiers au contenu identique
    func hash(forKey key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return loadedHashes()[key]
    }

    func setHash(_ hash: String, forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        var all = loadedHashes()
        all[key] = hash
        hashes = all
    }

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("identification.json")
    }

    private func loaded() -> [String: IdentifiedGame] {
        if let records { return records }
        let read = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([String: IdentifiedGame].self, from: $0) } ?? [:]
        records = read
        return read
    }

    func record(forKey key: String) -> IdentifiedGame? {
        lock.lock(); defer { lock.unlock() }
        return loaded()[key]
    }

    func set(_ record: IdentifiedGame, forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        var all = loaded()
        all[key] = record
        records = all
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return loaded().count
    }

    func save() {
        lock.lock()
        let snapshot = loaded()
        let hashSnapshot = loadedHashes()
        lock.unlock()
        if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: fileURL, options: .atomic) }
        if let data = try? JSONEncoder().encode(hashSnapshot) { try? data.write(to: hashesURL, options: .atomic) }
    }

    func removeAll() {
        lock.lock()
        records = [:]
        hashes = [:]
        lock.unlock()
        save()
    }
}

// MARK: - CRC32

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 { value = (value & 1) != 0 ? (0xEDB88320 ^ (value >> 1)) : (value >> 1) }
        return value
    }

    static func checksum(_ bytes: UnsafeRawBufferPointer) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        table.withUnsafeBufferPointer { table in
            for byte in bytes { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        }
        return ~crc
    }

    /// CRC32 d'un fichier mappé en mémoire (sans le copier), éventuellement sans ses premiers octets (en-tête)
    static func checksum(_ data: Data, dropping header: Int = 0) -> UInt32 {
        data.withUnsafeBytes { raw in
            checksum(UnsafeRawBufferPointer(rebasing: raw[min(header, raw.count)...]))
        }
    }

    struct ZipEntry {
        var crc: UInt32
        var method: Int
        var compressedSize: Int
        var uncompressedSize: Int
        var localOffset: UInt64
    }

    private static func u16(_ data: Data, _ at: Int) -> Int { Int(data[data.startIndex + at]) | Int(data[data.startIndex + at + 1]) << 8 }
    private static func u32(_ data: Data, _ at: Int) -> UInt32 {
        UInt32(data[data.startIndex + at]) | UInt32(data[data.startIndex + at + 1]) << 8
            | UInt32(data[data.startIndex + at + 2]) << 16 | UInt32(data[data.startIndex + at + 3]) << 24
    }

    /// L'unique fichier d'une archive .zip, lu dans son répertoire central (rien n'est décompressé)
    static func zipSingleEntryInfo(_ url: URL) -> ZipEntry? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end >= 22 else { return nil }
        let tailLength = min(end, 65_557)
        guard (try? handle.seek(toOffset: end - tailLength)) != nil,
              let tail = try? handle.read(upToCount: Int(tailLength)), tail.count >= 22 else { return nil }
        var position = tail.count - 22
        while position >= 0, u32(tail, position) != 0x06054b50 { position -= 1 }
        guard position >= 0 else { return nil }
        let entryCount = u16(tail, position + 10)
        let directorySize = Int(u32(tail, position + 12))
        let directoryOffset = UInt64(u32(tail, position + 16))
        guard entryCount > 0, entryCount < 5000, directorySize < 4_000_000,
              (try? handle.seek(toOffset: directoryOffset)) != nil,
              let directory = try? handle.read(upToCount: directorySize), directory.count == directorySize else { return nil }
        var offset = 0
        var files: [ZipEntry] = []
        for _ in 0..<entryCount {
            guard offset + 46 <= directory.count, u32(directory, offset) == 0x02014b50 else { break }
            let nameLength = u16(directory, offset + 28)
            let extraLength = u16(directory, offset + 30)
            let commentLength = u16(directory, offset + 32)
            let isFolder = offset + 46 + nameLength <= directory.count && nameLength > 0
                && directory[directory.startIndex + offset + 46 + nameLength - 1] == 0x2F
            if !isFolder {
                files.append(ZipEntry(crc: u32(directory, offset + 16), method: u16(directory, offset + 10),
                                      compressedSize: Int(u32(directory, offset + 20)), uncompressedSize: Int(u32(directory, offset + 24)),
                                      localOffset: UInt64(u32(directory, offset + 42))))
            }
            offset += 46 + nameLength + extraLength + commentLength
        }
        return files.count == 1 ? files[0] : nil
    }

    /// CRC32 de l'unique fichier d'une archive .zip (lu dans son répertoire central, sans rien décompresser)
    static func zipSingleEntry(_ url: URL) -> UInt32? { zipSingleEntryInfo(url)?.crc }

    /// Contenu de l'unique fichier du zip (stocké ou compressé), vérifié par son CRC ; nil si trop gros ou illisible
    static func zipEntryData(_ url: URL, entry: ZipEntry, limit: Int) -> Data? {
        guard entry.uncompressedSize > 0, entry.uncompressedSize <= limit, entry.compressedSize > 0, entry.compressedSize <= limit,
              entry.method == 0 || entry.method == 8,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: entry.localOffset)) != nil,
              let local = try? handle.read(upToCount: 30), local.count == 30, u32(local, 0) == 0x04034b50 else { return nil }
        let skip = UInt64(30 + u16(local, 26) + u16(local, 28))
        guard (try? handle.seek(toOffset: entry.localOffset + skip)) != nil,
              let packed = try? handle.read(upToCount: entry.compressedSize), packed.count == entry.compressedSize else { return nil }
        var result: Data
        if entry.method == 0 {
            result = packed
        } else {
            let capacity = entry.uncompressedSize
            result = Data(count: capacity)
            let written = result.withUnsafeMutableBytes { destination in
                packed.withUnsafeBytes { source in
                    compression_decode_buffer(destination.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                              source.bindMemory(to: UInt8.self).baseAddress!, packed.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard written == capacity else { return nil }
        }
        return checksum(result) == entry.crc ? result : nil
    }

    /// Mega Drive : fichier .smd (en-tête de 512 octets, blocs de 16 Ko entrelacés) remis dans l'ordre normal
    static func deinterleavedSMD(_ data: Data) -> Data? {
        guard data.count > 512, (data.count - 512) % 16384 == 0,
              data[data.startIndex + 8] == 0xAA, data[data.startIndex + 9] == 0xBB else { return nil }
        let blocks = (data.count - 512) / 16384
        var out = Data(count: blocks * 16384)
        data.withUnsafeBytes { source in
            out.withUnsafeMutableBytes { destination in
                for block in 0..<blocks {
                    let base = 512 + block * 16384
                    for i in 0..<8192 {
                        destination[block * 16384 + 2 * i + 1] = source[base + i]
                        destination[block * 16384 + 2 * i] = source[base + 8192 + i]
                    }
                }
            }
        }
        return out
    }
}

// MARK: - Identification à la demande

/// « Identifier les jeux » : calcule l'empreinte (CRC32) de chaque jeu et la compare à la base de référence pour
/// retrouver son vrai nom (et sa vraie console pour les consoles jumelles). Lancé seulement à la demande
/// (Réglages › Bibliothèque), jamais en arrière-plan ; les fichiers de l'utilisateur ne sont ni renommés ni déplacés.
@MainActor
final class GameIdentifier: ObservableObject {
    static let shared = GameIdentifier()

    @Published private(set) var running = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var identified = 0
    @Published private(set) var unknown = 0
    @Published private(set) var skipped = 0
    @Published private(set) var currentTitle = ""
    @Published private(set) var summary: String?
    private var task: Task<Void, Never>?
    private var cancellation = CloudFile.Cancellation()

    var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }

    /// Jeux que la base peut reconnaître (cartouches), parmi ceux donnés
    static func eligible(_ games: [Game]) -> [Game] {
        games.filter { !IdentifyDatabase.datKeys(for: $0.console).isEmpty }
    }

    func cancel() { task?.cancel(); cancellation.cancel() }

    func run(_ games: [Game], redo: Bool) {
        guard !running else { return }
        let store = IdentificationStore.shared
        var list = Self.eligible(games)
        let all = list
        if !redo { list = list.filter { store.record(forKey: $0.key) == nil } }
        done = 0; identified = 0; unknown = 0; skipped = 0
        total = list.count
        summary = nil
        guard !list.isEmpty else {
            summary = "Rien à identifier : tous les jeux choisis le sont déjà."
            return
        }
        running = true
        let jobs = list
        cancellation = CloudFile.Cancellation()
        let cancellation = self.cancellation
        task = Task.detached(priority: .utility) { [weak self] in
            var found = 0, notFound = 0, ignored = 0
            var report: [String] = []
            for (index, game) in jobs.enumerated() {
                if Task.isCancelled { break }
                switch Self.identify(game, cancellation: cancellation) {
                case .found(let record):
                    store.set(record, forKey: game.key)
                    found += 1
                case .unknown(let detail, let hash):
                    store.setHash(hash, forKey: game.key)
                    notFound += 1
                    report.append("Inconnu : \(game.console.rawValue)/\(game.fileName) [\(detail)]")
                case .probable(let detail, let hash):
                    store.setHash(hash, forKey: game.key)
                    notFound += 1
                    report.append("Probable, non appliqué : \(game.console.rawValue)/\(game.fileName) → \(detail)")
                case .skipped(let reason):
                    ignored += 1
                    report.append("\(reason) : \(game.console.rawValue)/\(game.fileName)")
                }
                do {
                    let title = game.fileName
                    let counts = (index + 1, found, notFound, ignored)
                    await MainActor.run {
                        self?.done = counts.0; self?.identified = counts.1
                        self?.unknown = counts.2; self?.skipped = counts.3
                        self?.currentTitle = title
                    }
                }
            }
            store.save()
            // Doublons : même jeu reconnu dans plusieurs fichiers (rien n'est supprimé)
            var byName: [String: [String]] = [:]
            for game in all {
                if let record = store.record(forKey: game.key) {
                    byName[record.name.lowercased(), default: []].append("\(game.console.rawValue)/\(game.fileName)")
                }
            }
            for (name, files) in byName.sorted(by: { $0.key < $1.key }) where files.count > 1 {
                report.append("Doublon : \(name) → " + files.sorted().joined(separator: " | "))
            }
            let cancelled = Task.isCancelled
            let reportText = report.joined(separator: "\n")
            await MainActor.run { self?.finish(found: found, unknown: notFound, skipped: ignored, cancelled: cancelled, report: reportText) }
        }
    }

    private func finish(found: Int, unknown: Int, skipped: Int, cancelled: Bool, report: String) {
        running = false
        currentTitle = ""
        var text = "\(found) jeu\(found > 1 ? "x" : "") identifié\(found > 1 ? "s" : "")"
        if unknown > 0 { text += ", \(unknown) inconnu\(unknown > 1 ? "s" : "")" }
        if skipped > 0 { text += ", \(skipped) ignoré\(skipped > 1 ? "s" : "") (iCloud, trop gros, illisible)" }
        if cancelled { text = "Arrêté : " + text }
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short)
        let file = Storage.documents.appendingPathComponent("identification_rapport.txt")
        let body = "# Rétrova — identification des jeux, \(stamp)\n# \(text)\n# Les noms trouvés apparaissent dans ES-DE au prochain démarrage de Rétrova (ferme l'app complètement, puis rouvre-la).\n\n" + report + "\n"
        try? body.write(to: file, atomically: true, encoding: .utf8)
        summary = text + ". Rapport : Fichiers › Rétrova › identification_rapport.txt"
    }

    private enum Outcome: Sendable {
        case found(IdentifiedGame)
        case unknown(String, String)
        case probable(String, String)
        case skipped(String)
    }

    private nonisolated static let sizeLimit: Int64 = 96 * 1024 * 1024

    private nonisolated static func identify(_ game: Game, cancellation: CloudFile.Cancellation) -> Outcome {
        let keys = IdentifyDatabase.datKeys(for: game.console)
        let url = CloudFile.realURL(game.url)
        // On regarde l'état réel du fichier (pas la note gardée par la bibliothèque, qui peut être périmée)
        // et, s'il est resté dans iCloud, on le télécharge nous-mêmes (sauf s'il est trop gros)
        if CloudFile.isInCloud(url) {
            if CloudFile.size(url) > sizeLimit { return .skipped("Trop gros, dans iCloud") }
            do { try CloudFile.download(url, cancellation: cancellation) }
            catch { return .skipped("Téléchargement iCloud impossible") }
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return .skipped("Introuvable") }
        let database = IdentifyDatabase.shared
        func record(_ hit: (name: String, key: String), crc: UInt32) -> Outcome {
            .found(IdentifiedGame(name: hit.name,
                                  console: IdentifyDatabase.console(forDat: hit.key, original: game.console).rawValue,
                                  crc: String(format: "%08X", crc)))
        }
        let stem = url.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == "zip" {
            guard let entry = CRC32.zipSingleEntryInfo(url) else { return .unknown("zip illisible ou à plusieurs fichiers", "") }
            if let hit = database.lookup(entry.crc, keys: keys) { return record(hit, crc: entry.crc) }
            // Empreinte inconnue : on lit l'intérieur du zip pour essayer sans l'en-tête (iNES, copieur, .smd) et par le nom
            guard let data = CRC32.zipEntryData(url, entry: entry, limit: Int(sizeLimit)) else {
                return .unknown("empreinte \(String(format: "%08X", entry.crc)), contenu non lu", String(format: "%08X", entry.crc))
            }
            return classify(data, crc: entry.crc, stem: stem, keys: keys, game: game, database: database)
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
        guard size > 0 else { return .skipped("Illisible") }
        guard size <= sizeLimit else { return .skipped("Trop gros") }
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return .skipped("Illisible") }
        let crc = CRC32.checksum(data)
        if let hit = database.lookup(crc, keys: keys) { return record(hit, crc: crc) }
        return classify(data, crc: crc, stem: stem, keys: keys, game: game, database: database)
    }

    /// Essais quand l'empreinte du fichier entier est inconnue : sans l'en-tête ajouté par d'anciens outils
    /// (iNES 16 octets, copieur SNES / PC Engine 512 octets, Mega Drive .smd), puis par la taille et le nom
    private nonisolated static func classify(_ data: Data, crc: UInt32, stem: String, keys: [String], game: Game,
                                             database: IdentifyDatabase) -> Outcome {
        func found(_ name: String, _ key: String, _ crc: UInt32, byName: Bool = false) -> Outcome {
            .found(IdentifiedGame(name: name,
                                  console: IdentifyDatabase.console(forDat: key, original: game.console).rawValue,
                                  crc: String(format: "%08X", crc), byName: byName ? true : nil))
        }
        var headerless: [Int] = []
        if data.count > 16, data.prefix(4) == Data([0x4E, 0x45, 0x53, 0x1A]) { headerless.append(16) }
        if data.count > 512, data.count % 1024 == 512 { headerless.append(512) }
        for header in headerless {
            let trimmed = CRC32.checksum(data, dropping: header)
            if let hit = database.lookup(trimmed, keys: keys) { return found(hit.name, hit.key, trimmed) }
        }
        if let plain = CRC32.deinterleavedSMD(data) {
            let smd = CRC32.checksum(plain)
            if let hit = database.lookup(smd, keys: keys) { return found(hit.name, hit.key, smd) }
        }
        let hex = String(format: "%08X", crc)
        let detail = "empreinte \(hex), taille \(data.count)"
        switch database.nameMatch(fileStem: stem, size: Int64(data.count), keys: keys) {
        case .sure(let name, let key): return found(name, key, crc, byName: true)
        case .probable(let name): return .probable("\(name) [\(detail)]", hex)
        case nil:
            // Taille de la base sans en-tête : le nom peut quand même correspondre
            for header in headerless {
                if case .sure(let name, let key)? = database.nameMatch(fileStem: stem, size: Int64(data.count - header), keys: keys) {
                    return found(name, key, crc, byName: true)
                }
            }
            return .unknown(detail, hex)
        }
    }
}
