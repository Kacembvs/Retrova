import Foundation

/// Analyse « Doublons et hacks » : repère les jeux présents en double (même identité reconnue par « Identifier les jeux »)
/// et les versions modifiées (hacks, traductions, mauvais dumps) d'après les étiquettes du nom de fichier.
/// L'analyse ne touche à rien : l'utilisateur voit la liste, coche ce qu'il veut, puis confirme.
struct CleanupGroup: Identifiable {
    let id: String
    let title: String
    let kept: Game
    let keptVerified: Bool
    let removals: [Game]
}

struct CleanupPlan {
    var groups: [CleanupGroup] = []
    var hacks: [(game: Game, tag: String)] = []
    /// Jeux inconnus à nom numéroté (« 0257 Action 4 in 1 ») : probables hacks, jamais cochés d'avance
    var suspects: [Game] = []
    var examined = 0
    var identified = 0
    var notLinked = 0
    /// Dossier de rangement de chaque jeu proposé (Doublons, Hacks, Inconnus numérotés)
    var categories: [String: String] = [:]
    /// Cochés au départ : doublons dont l'exemplaire gardé est vérifié par empreinte, et hacks marqués par leur nom
    var preselected: Set<String> = []
}

enum LibraryCleanup {
    private static let hackPattern = try? NSRegularExpression(
        pattern: "\\(\\s*(hack|pirate|translated|traducido|trad)[^)]*\\)|\\[(h\\d*[a-z0-9 ]*|t[+-][^\\]]*|b\\d*)\\]",
        options: [.caseInsensitive])

    /// Étiquette de version modifiée trouvée dans le nom du fichier, ou nil
    static func hackTag(_ fileName: String) -> String? {
        guard let regex = hackPattern else { return nil }
        let range = NSRange(fileName.startIndex..., in: fileName)
        guard let match = regex.firstMatch(in: fileName, range: range), let r = Range(match.range, in: fileName) else { return nil }
        return String(fileName[r])
    }

    /// La console du fichier convient-elle à la région du jeu reconnu ? Seules les consoles sœurs sont concernées
    /// (SNES / Super Famicom, NES / Famicom, Mega Drive / Genesis, PC Engine / TurboGrafx-16) ; les autres vont toujours.
    /// Un jeu japonais va en Super Famicom, Famicom, PC Engine ; un jeu américain en SNES, NES, Genesis, TurboGrafx-16 ;
    /// les autres régions (Europe, Monde…) en SNES, NES, Mega Drive, PC Engine ; une sortie japonaise ET étrangère va dans les deux.
    nonisolated static func regionFits(_ console: Console, name: String) -> Bool {
        let tags = name.lowercased()
        let japan = tags.contains("japan")
        let usa = tags.contains("usa") || tags.contains("brazil") || tags.contains("canada")
        let other = !japan && !usa
        let europeLike = tags.contains("europe") || tags.contains("world") || tags.contains("australia") || tags.contains("asia")
            || tags.contains("korea") || tags.contains("france") || tags.contains("germany") || tags.contains("spain")
            || tags.contains("italy") || tags.contains("sweden") || other
        switch console {
        case .snes, .nes: return usa || europeLike
        case .sfc, .famicom: return japan
        case .genesis: return usa
        case .megadrive: return europeLike || japan
        case .tg16: return usa
        case .pcengine: return japan || europeLike
        default: return true
        }
    }

    private static func hasNumberPrefix(_ name: String) -> Bool {
        name.range(of: "^\\s*\\d{2,3}(?!\\d)", options: .regularExpression) != nil
    }

    nonisolated static func analyse(_ games: [Game]) -> CleanupPlan {
        var plan = CleanupPlan()
        let store = IdentificationStore.shared
        plan.examined = games.count
        var byIdentity: [String: [(game: Game, record: IdentifiedGame)]] = [:]
        for game in games {
            guard let record = store.record(forKey: game.key) else { continue }
            plan.identified += 1
            byIdentity["\(game.console.hardware.rawValue)|\(record.name.lowercased())", default: []].append((game, record))
        }
        var inGroup = Set<String>()
        for (key, items) in byIdentity where items.count > 1 {
            let ranked = items.sorted { a, b in
                func score(_ x: (game: Game, record: IdentifiedGame)) -> [Int] {
                    let stem = x.game.url.deletingPathExtension().lastPathComponent.lowercased()
                    // Même identité : on garde d'abord l'exemplaire rangé dans la console de sa région (USA / Europe → SNES,
                    // Japon → Super Famicom…), au nom propre, puis le plus petit (un zip plutôt que le fichier brut)
                    return [x.record.byName == true ? 1 : 0,
                            regionFits(x.game.console, name: x.record.name) ? 0 : 1,
                            hasNumberPrefix(x.game.fileName) ? 1 : 0,
                            Int(x.game.size),
                            stem == x.record.name.lowercased() ? 0 : 1,
                            x.game.fileName.count]
                }
                let (sa, sb) = (score(a), score(b))
                if sa != sb { return sa.lexicographicallyPrecedes(sb) }
                return a.game.fileName < b.game.fileName
            }
            let kept = ranked[0]
            let removable = ranked.dropFirst().map { $0.game }.filter { $0.isLinked }
            plan.notLinked += ranked.dropFirst().filter { !$0.game.isLinked }.count
            guard !removable.isEmpty else { continue }
            let verified = kept.record.byName != true
            plan.groups.append(CleanupGroup(id: key, title: kept.record.name, kept: kept.game, keptVerified: verified, removals: removable))
            if verified { removable.forEach { plan.preselected.insert($0.key) } }
            removable.forEach { inGroup.insert($0.key) }
            inGroup.insert(kept.game.key)
        }
        // Jeux non reconnus au contenu strictement identique (même empreinte) : un seul exemplaire suffit
        var byHash: [String: [Game]] = [:]
        for game in games where !inGroup.contains(game.key) && store.record(forKey: game.key) == nil {
            guard let hash = store.hash(forKey: game.key), !hash.isEmpty else { continue }
            byHash["\(game.console.hardware.rawValue)|\(hash)", default: []].append(game)
        }
        for (key, items) in byHash where items.count > 1 {
            let ranked = items.sorted { a, b in
                let sa = [hasNumberPrefix(a.fileName) ? 1 : 0, hackTag(a.fileName) == nil ? 0 : 1, Int(a.size), a.fileName.count]
                let sb = [hasNumberPrefix(b.fileName) ? 1 : 0, hackTag(b.fileName) == nil ? 0 : 1, Int(b.size), b.fileName.count]
                if sa != sb { return sa.lexicographicallyPrecedes(sb) }
                return a.fileName < b.fileName
            }
            let removable = ranked.dropFirst().filter { $0.isLinked }
            plan.notLinked += ranked.dropFirst().filter { !$0.isLinked }.count
            guard !removable.isEmpty else { continue }
            let kept = ranked[0]
            plan.groups.append(CleanupGroup(id: "hash|" + key, title: "Même contenu : " + kept.title, kept: kept, keptVerified: true, removals: Array(removable)))
            removable.forEach { plan.preselected.insert($0.key); inGroup.insert($0.key) }
            inGroup.insert(kept.key)
        }
        plan.groups.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        for game in games where !inGroup.contains(game.key) {
            // Inconnu au nom numéroté, sans étiquette : probable pack de hacks (à examiner, jamais coché)
            if game.isLinked, store.record(forKey: game.key) == nil, hackTag(game.fileName) == nil,
               !IdentifyDatabase.datKeys(for: game.console).isEmpty, hasNumberPrefix(game.fileName),
               store.hash(forKey: game.key) != nil {
                plan.suspects.append(game)
                continue
            }
            guard let tag = hackTag(game.fileName) else { continue }
            // Un jeu dont l'empreinte est exactement celle de la base est un original, quoi que dise son nom
            if let record = store.record(forKey: game.key), record.byName != true { continue }
            guard game.isLinked else { plan.notLinked += 1; continue }
            plan.hacks.append((game, tag))
            plan.preselected.insert(game.key)
        }
        for group in plan.groups { group.removals.forEach { plan.categories[$0.key] = "Doublons" } }
        for item in plan.hacks { plan.categories[item.game.key] = "Hacks" }
        for game in plan.suspects { plan.categories[game.key] = "Inconnus numérotés" }
        plan.suspects.sort { $0.fileName.localizedCaseInsensitiveCompare($1.fileName) == .orderedAscending }
        plan.hacks.sort { $0.game.fileName.localizedCaseInsensitiveCompare($1.game.fileName) == .orderedAscending }
        return plan
    }

    /// Supprime les fichiers (iCloud les garde 30 jours dans « Supprimés récemment ») et note la liste dans un rapport
    nonisolated static func delete(_ games: [Game], progress: @Sendable (Int) -> Void = { _ in }) -> (freed: String, failed: Int) {
        var lines: [String] = []
        var failed: [String] = []
        var bytes: Int64 = 0
        for (index, game) in games.enumerated() {
            if index % 10 == 0 { progress(index) }
            var removed = true
            for file in GameLibrary.deletableFiles(for: CloudFile.realURL(game.url)) where !CloudFile.coordinatedDelete(file) { removed = false }
            if removed { bytes += game.size; lines.append("\(game.console.rawValue)/\(game.fileName)") }
            else { failed.append("\(game.console.rawValue)/\(game.fileName)") }
        }
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short)
        var body = "# Rétrova — nettoyage des doublons et hacks, \(stamp)\n# \(lines.count) fichier\(lines.count > 1 ? "s" : "") supprimé\(lines.count > 1 ? "s" : ""). Récupérables 30 jours dans Fichiers › iCloud Drive › Supprimés récemment.\n\n"
            + lines.joined(separator: "\n") + "\n"
        if !failed.isEmpty { body += "\n# Non supprimés (toujours en place) :\n" + failed.joined(separator: "\n") + "\n" }
        appendReport(body)
        return (ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file), failed.count)
    }

    /// Ajoute ce nettoyage à la suite de nettoyage_rapport.txt (l'historique n'est plus écrasé à chaque fois)
    nonisolated private static func appendReport(_ body: String) {
        let url = Storage.documents.appendingPathComponent("nettoyage_rapport.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let kept = old.count > 400_000 ? String(old.suffix(200_000)) : old
        try? (kept.isEmpty ? body : kept + "\n" + body).write(to: url, atomically: true, encoding: .utf8)
    }

    /// Dossier où « Déplacer » et « Copier » rangent les jeux : Fichiers › Rétrova › Doublons et hacks › <console> › <catégorie>
    nonisolated static var holdingFolder: URL { Storage.documents.appendingPathComponent("Doublons et hacks", isDirectory: true) }

    /// Déplace (ou copie) les jeux dans Rétrova, rangés par console puis par catégorie. Un fichier n'est retiré de sa
    /// source qu'après une copie réussie. Rend le nombre de jeux traités et la liste des échecs.
    nonisolated static func relocate(_ games: [Game], categories: [String: String], copy: Bool,
                                     progress: @Sendable (Int) -> Void = { _ in }) -> (done: Int, failed: [String], size: String) {
        var done = 0
        var failed: [String] = []
        var lines: [String] = []
        var bytes: Int64 = 0
        let fm = FileManager.default
        let cancellation = CloudFile.Cancellation()
        for (index, game) in games.enumerated() {
            if index % 5 == 0 { progress(index) }
            let folder = holdingFolder.appendingPathComponent(game.console.rawValue, isDirectory: true)
                .appendingPathComponent(categories[game.key] ?? "Divers", isDirectory: true)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var ok = true
            var leftBehind = false
            for source in GameLibrary.deletableFiles(for: CloudFile.realURL(game.url)) {
                do {
                    try CloudFile.download(source, cancellation: cancellation)
                    var target = folder.appendingPathComponent(source.lastPathComponent)
                    var counter = 2
                    while fm.fileExists(atPath: target.path) {
                        let base = source.deletingPathExtension().lastPathComponent
                        target = folder.appendingPathComponent("\(base) (\(counter))." + source.pathExtension)
                        counter += 1
                    }
                    try CloudFile.coordinatedCopy(from: source, to: target)
                    let copied = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    guard copied > 0 else { throw CocoaError(.fileWriteUnknown) }
                    if !copy, !CloudFile.coordinatedDelete(source) { ok = false; leftBehind = true }
                } catch { ok = false }
            }
            if ok {
                done += 1
                bytes += game.size
                lines.append("\(game.console.rawValue)/\(categories[game.key] ?? "Divers")/\(game.fileName)")
            } else {
                failed.append("\(game.console.rawValue)/\(game.fileName)" + (leftBehind ? " (copié, mais l'original n'a pas pu être supprimé)" : ""))
            }
        }
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short)
        var body = "# Rétrova — \(copy ? "copie" : "déplacement") des doublons et hacks, \(stamp)\n# \(done) jeu\(done > 1 ? "x" : "") rangé\(done > 1 ? "s" : "") dans Fichiers › Rétrova › Doublons et hacks\n\n"
            + lines.joined(separator: "\n") + "\n"
        if !failed.isEmpty { body += "\n# Échecs (laissés à leur place) :\n" + failed.joined(separator: "\n") + "\n" }
        appendReport(body)
        return (done, failed, ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
    }
}
