import Foundation
import CryptoKit

/// Contenu d'une archive (.zip, .7z), lu sans l'extraire
enum GameArchive {
    struct Entry {
        let name: String
        let size: UInt64
        let crc: UInt32
        var ext: String { (name as NSString).pathExtension.lowercased() }
        var fileName: String { (name as NSString).lastPathComponent }
    }

    private final class Collector { var entries: [Entry] = [] }

    /// nil : archive illisible
    static func entries(of url: URL) -> [Entry]? {
        let collector = Collector()
        if url.pathExtension.lowercased() == "7z" {
            let count = Retrova7zList(url.path, Unmanaged.passUnretained(collector).toOpaque()) { context, name, size, crc in
                guard let context, let name else { return }
                Unmanaged<Collector>.fromOpaque(context).takeUnretainedValue().entries
                    .append(Entry(name: String(cString: name), size: size, crc: crc))
            }
            return count < 0 ? nil : collector.entries
        }
        let count = RetrovaZipList(url.path) { collector.entries.append(Entry(name: $0, size: $1, crc: $2)) }
        return count < 0 ? nil : collector.entries
    }

    enum Problem: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
    }
}

/// Jeux Naomi, Naomi 2 et Atomiswave : Flycast ne reconnaît un jeu qu'au nom court de son archive (« asndynmt.zip »).
/// Rétrova regarde donc ce qu'il y a dedans : puces de la borne (retrouvées par leur empreinte, sous n'importe quel nom),
/// jeu en un seul fichier (.dat, .bin, .lst) ou archive rangée dans une autre.
enum NaomiGame {
    struct Set {
        let name: String
        let parent: String
        let disc: String          // image GD-ROM (« gdl-0010 »), vide pour une cartouche
        let crcs: Swift.Set<UInt32>
    }

    static let sets: [Set] = {
        guard let url = Bundle.main.url(forResource: "naomi_roms", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 4 else { return nil }
            return Set(name: f[0], parent: f[1], disc: f[2], crcs: Swift.Set(f[3].split(separator: " ").compactMap { UInt32($0, radix: 16) }))
        }
    }()

    // MARK: Reconnaître un jeu en un seul fichier (.dat, .bin, .lst), quel que soit son nom

    /// Lettres et chiffres seulement : « The House of the Dead 2 » → « thehouseofthedead2 »
    static func plain(_ text: String) -> String {
        String(text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// Titres des jeux, sans « The » ni la parenthèse de révision, le plus long d'abord ; un jeu à deux noms
    /// (« Asian Dynamite / Dynamite Deka EX ») compte pour chacun
    private static let titles: [(plain: String, name: String)] = {
        var list: [(plain: String, name: String)] = []
        for game in ArcadeTitles.shared.all(of: .naomi) {
            let title = String(game.title.prefix { $0 != "(" && $0 != "[" })
            for part in title.components(separatedBy: "/") {
                let text = withoutArticle(plain(part))
                if text.count >= 5 { list.append((plain: text, name: game.name)) }
            }
        }
        return list.sorted { a, b in a.plain.count == b.plain.count ? a.name < b.name : a.plain.count > b.plain.count }
    }()

    private static func withoutArticle(_ text: String) -> String { text.hasPrefix("the") ? String(text.dropFirst(3)) : text }

    /// Nom de borne du jeu (« confmiss »), ou nil. `accept` : le nom sert-il à l'appelant ?
    static func identify(_ url: URL, names: [String], accept: (String) -> Bool) -> String? {
        let known = titles.filter { accept($0.name) }
        // 1. L'étiquette écrite dans le jeu, celle que lit le moteur : « CONFIDENTIAL MISSION --------- »
        if let label = bootLabel(of: url) {
            if label.hasPrefix("hotd2"), accept("hotd2") { return "hotd2" }
            let text = withoutArticle(plain(label))
            if text.count >= 5, let match = known.first(where: { text.hasPrefix($0.plain) && !isSequel(text, $0.plain) })
                ?? known.last(where: { $0.plain.hasPrefix(text) }) { return match.name }
        }
        // 2. Le nom donné par le joueur
        for name in names.map(plain) {
            if let match = known.first(where: { title in
                guard let range = name.range(of: title.plain) else { return false }
                return !isSequel(String(name[range.lowerBound...]), title.plain)
            }) { return match.name }
        }
        return nil
    }

    /// « crazytaxi2… » n'est pas « crazytaxi »
    private static func isSequel(_ text: String, _ title: String) -> Bool { text.dropFirst(title.count).first?.isNumber == true }

    /// Titre interne d'un jeu : 32 caractères à 0x30, après « NAOMI » (carte Naomi, Naomi 2) ou « ATOMISWAVE »
    private static func bootLabel(of url: URL) -> String? {
        var file = url
        switch url.pathExtension.lowercased() {
        case "lst":
            guard let first = listed(in: url).first else { return nil }
            file = url.deletingLastPathComponent().appendingPathComponent(first)
        case "dat", "bin": break
        default: return nil
        }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 0x50), data.count == 0x50 else { return nil }
        let board = String(decoding: data.prefix(16), as: UTF8.self).uppercased()
        guard ["NAOMI", "ATOMISWAVE", "SYSTEM_X_APP"].contains(where: { board.contains($0) }) else { return nil }
        return String(decoding: data.dropFirst(0x30), as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }

    static let singleFileExtensions: Swift.Set<String> = ["lst", "dat", "bin"]
    /// En dessous, un .dat ou un .bin n'est pas un jeu (réglages, triches, BIOS de 2 Mo)
    static let smallestGame: UInt64 = 4_000_000

    /// Fichier à donner au moteur, ou nil si le jeu se lance tel quel
    static func resolve(_ game: Game) throws -> URL? { try resolve(game.url, key: game.key, nested: false) }

    private static func resolve(_ url: URL, key: String, nested: Bool) throws -> URL? {
        guard ["zip", "7z"].contains(url.pathExtension.lowercased()) else { return nil }
        let dir = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        guard let entries = GameArchive.entries(of: url) else {
            throw GameArchive.Problem.message("« \(url.lastPathComponent) » est abîmé ou incomplet : télécharge-le ou copie-le à nouveau.")
        }
        let found = Swift.Set(entries.map(\.crc))
        let named = sets.first { $0.name == base.lowercased() }
        // Le nom est bon et le contenu correspond : rien à faire
        if let named, !named.crcs.isDisjoint(with: found) { return nil }

        // 1. Les puces de la borne, sous un autre nom
        var candidates: [(set: Set, missing: Swift.Set<UInt32>)] = []
        for set in sets where !set.crcs.isDisjoint(with: found) {
            candidates.append((set, set.crcs.subtracting(found)))
        }
        candidates.sort { a, b in
            if a.missing.count != b.missing.count { return a.missing.count < b.missing.count }
            // Révisions d'un même GD-ROM : celle dont l'image est là
            let discA = discFolder(for: a.set, base: base, in: dir) != nil, discB = discFolder(for: b.set, base: base, in: dir) != nil
            if discA != discB { return discA }
            return a.set.crcs.count > b.set.crcs.count
        }
        var incomplete: Set?
        for (set, missing) in candidates {
            let parent = missing.isEmpty ? nil : parentArchive(of: set, in: dir)
            if !missing.isEmpty {
                let inParent = parent.flatMap(GameArchive.entries).map { Swift.Set($0.map(\.crc)) } ?? []
                guard missing.isSubset(of: inParent) else { if incomplete == nil { incomplete = set }; continue }
            }
            return try alias(url, as: set, parent: parent, disc: discFolder(for: set, base: base, in: dir), key: key)
        }

        // 2. Le jeu en un seul fichier, ou une archive dans l'archive
        let isGame = entries.contains { $0.ext == "lst" }
            || entries.contains { singleFileExtensions.contains($0.ext) && $0.size >= smallestGame }
        let hasArchive = !nested && entries.contains { ["zip", "7z"].contains($0.ext) }
        if isGame || hasArchive {
            let folder = try ROMCache.unpack(url, key: key)
            let files = ROMCache.files(in: folder)
            if let list = files.first(where: { $0.pathExtension.lowercased() == "lst" }) { return list }
            let single = files.filter { singleFileExtensions.contains($0.pathExtension.lowercased()) && CloudFile.size($0) >= Int64(smallestGame) }
            if let rom = single.max(by: { CloudFile.size($0) < CloudFile.size($1) }) { return rom }
            if let inner = files.filter({ ["zip", "7z"].contains($0.pathExtension.lowercased()) }).max(by: { CloudFile.size($0) < CloudFile.size($1) }) {
                return try resolve(inner, key: key + "|interne", nested: true) ?? inner
            }
        }
        if let incomplete {
            let title = ArcadeTitles.shared.title(for: incomplete.name) ?? incomplete.name
            let help = incomplete.parent.isEmpty ? "" : " Il a peut-être besoin du jeu d'origine, « \(incomplete.parent).zip », dans le même dossier."
            throw GameArchive.Problem.message("« \(url.lastPathComponent) » est incomplet : c'est « \(title) », mais il lui manque des fichiers.\(help)")
        }
        // Nom connu, empreintes inconnues : le moteur essaiera avec les noms des fichiers
        if named != nil { return nil }
        throw GameArchive.Problem.message("Rétrova ne reconnaît aucun jeu Naomi ou Atomiswave dans « \(url.lastPathComponent) ». Le fichier vient peut-être d'une autre console, ou d'une version que le moteur ne connaît pas.")
    }

    private static func parentArchive(of set: Set, in dir: URL) -> URL? {
        guard !set.parent.isEmpty else { return nil }
        return ["zip", "7z"].map { dir.appendingPathComponent("\(set.parent).\($0)") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Dossier qui contient l'image GD-ROM : au nom de l'archive, du jeu ou de son parent, sinon à côté de l'archive
    private static func discFolder(for set: Set, base: String, in dir: URL) -> URL? {
        guard !set.disc.isEmpty else { return nil }
        return ([base, set.name, set.parent].filter { !$0.isEmpty }.map { dir.appendingPathComponent($0, isDirectory: true) } + [dir])
            .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(set.disc + ".chd").path) }
    }

    /// Le jeu sous le nom attendu par le moteur : des liens dans le cache, aucune copie, l'original n'est pas renommé
    private static func alias(_ url: URL, as set: Set, parent: URL?, disc: URL?, key: String) throws -> URL {
        let fm = FileManager.default
        let folder = ROMCache.folder(for: key + "|nom")
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let link = folder.appendingPathComponent("\(set.name).\(url.pathExtension.lowercased())")
        try fm.createSymbolicLink(at: link, withDestinationURL: url)
        if let parent { try? fm.createSymbolicLink(at: folder.appendingPathComponent(parent.lastPathComponent), withDestinationURL: parent) }
        if let disc { try? fm.createSymbolicLink(at: folder.appendingPathComponent(set.name), withDestinationURL: disc) }
        return link
    }

    /// Fichiers à avoir sur l'iPhone en plus du jeu : ceux que cite un .lst, l'image GD-ROM rangée dans le dossier du jeu
    static func companions(of url: URL) -> [URL] {
        let dir = url.deletingLastPathComponent()
        if url.pathExtension.lowercased() == "lst" { return listed(in: url).map { dir.appendingPathComponent($0) } }
        let base = url.deletingPathExtension().lastPathComponent
        var folders = [base]
        if let set = sets.first(where: { $0.name == base.lowercased() }), !set.parent.isEmpty { folders.append(set.parent) }
        return folders.flatMap { name -> [URL] in
            let folder = dir.appendingPathComponent(name, isDirectory: true)
            return ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .map(CloudFile.realURL).filter { $0.pathExtension.lowercased() == "chd" }
        }
    }

    /// Noms cités par un .lst : « "Jeu.dat",0,F000000 »
    static func listed(in list: URL) -> [String] {
        guard let data = try? Data(contentsOf: list), data.count < 1_000_000,
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return [] }
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasPrefix("\""), let close = line.dropFirst().firstIndex(of: "\"") else { return nil }
            let name = (String(line[line.index(after: line.startIndex)..<close]) as NSString).lastPathComponent
            return name == "null" ? nil : name
        }
    }

    /// Un seul jeu par nom dans la liste : le .lst passe avant le .dat, qui passe avant l'archive dont ils viennent
    static func withoutDuplicates(_ games: [Game]) -> [Game] {
        func base(_ game: Game) -> String { game.url.deletingPathExtension().lastPathComponent.lowercased() }
        let lists = games.filter { $0.url.pathExtension.lowercased() == "lst" }
        let cited = Swift.Set(lists.filter { !$0.inCloud }.flatMap { listed(in: $0.url) }.map { $0.lowercased() })
        let listNames = Swift.Set(lists.map(base))
        let data = games.filter { $0.url.pathExtension.lowercased() == "dat" && $0.size >= Int64(smallestGame) }
        let singleNames = listNames.union(data.map(base))
        return games.filter { game in
            switch game.url.pathExtension.lowercased() {
            case "lst": return true
            case "dat": return game.size >= Int64(smallestGame) && !listNames.contains(base(game)) && !cited.contains(game.fileName.lowercased())
            default: return ArcadeTitles.shared.system(for: base(game)) != nil || !singleNames.contains(base(game))
            }
        }
    }
}

/// Jeu PS Vita en .zip : le moteur lit un jeu déchiffré ; Rétrova sort le .vpk ou le .pkg rangé dedans, ou explique ce qui manque.
enum VitaArchive {
    static func resolve(_ game: Game) throws -> URL? {
        guard game.url.pathExtension.lowercased() == "zip" else { return nil }
        guard let entries = GameArchive.entries(of: game.url) else {
            throw GameArchive.Problem.message("« \(game.fileName) » est abîmé ou incomplet : télécharge-le ou copie-le à nouveau.")
        }
        let names = entries.map { $0.name.lowercased() }
        func has(_ suffix: String) -> Bool { names.contains { $0 == suffix || $0.hasSuffix("/" + suffix) } }
        if has("eboot.bin") { return nil }
        if has("sce_sys/sealedkey") || has("sce_sys/sdslot.dat") {
            throw GameArchive.Problem.message("« \(game.fileName) » est une sauvegarde de joueur, pas un jeu.")
        }
        let vpk = entries.contains { $0.ext == "vpk" }, pkg = entries.contains { $0.ext == "pkg" }
        guard vpk || pkg else {
            if has("sce_sys/param.sfo") { return nil }   // mise à jour, contenu supplémentaire : le moteur l'explique
            throw GameArchive.Problem.message("« \(game.fileName) » ne contient pas de jeu PS Vita. Il faut un .vpk, ou un dossier avec eboot.bin et sce_sys.")
        }
        guard vpk || entries.contains(where: { $0.ext == "zrif" }) else {
            throw GameArchive.Problem.message("Ce jeu PS Vita est verrouillé. « \(game.fileName) » contient un .pkg du PlayStation Store, qui ne s'ouvre qu'avec sa licence (.zrif), et elle n'est pas dedans. Aucun réglage n'y changera rien : il faut la licence, ou une copie déjà déchiffrée (.vpk ou .zip).")
        }
        let files = ROMCache.files(in: try ROMCache.unpack(game.url, key: game.key))
        func biggest(_ ext: String) -> URL? {
            files.filter { $0.pathExtension.lowercased() == ext }.max { CloudFile.size($0) < CloudFile.size($1) }
        }
        if let file = biggest("vpk") { return file }
        guard let package = biggest("pkg") else { return nil }
        // La licence doit porter le nom du .pkg
        if let license = biggest("zrif") {
            let expected = package.deletingPathExtension().appendingPathExtension("zrif")
            if license.path != expected.path { try? FileManager.default.copyItem(at: license, to: expected) }
        }
        return package
    }
}
