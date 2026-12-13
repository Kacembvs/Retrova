import Foundation

/// Jeu rangé dans le dossier d'une autre console que la sienne (un jeu Neo Geo Pocket Color dans « ngp », par exemple)
/// et dossier de console où il doit aller.
struct MisplacedGame: Identifiable {
    let game: Game
    let target: Console
    var id: String { game.key }
}

/// « Jeux mal rangés » : compare la console du dossier avec la console trouvée par « Identifier les jeux » (empreinte),
/// ou, pour la Neo Geo Pocket, par l'en-tête du fichier : c'est exactement la console sous laquelle ES-DE voit chaque jeu.
/// Rien ne bouge sans que l'utilisateur ait coché : la recherche est une simple liste.
enum LibraryMisplaced {
    nonisolated static func find(_ games: [Game]) -> [MisplacedGame] {
        var found: [MisplacedGame] = []
        for game in games {
            let target = ESDEBridge.esdeConsole(for: game)
            if target != game.console { found.append(MisplacedGame(game: game, target: target)) }
        }
        return found.sorted {
            ($0.game.console.rawValue, $0.game.fileName.lowercased()) < ($1.game.console.rawValue, $1.game.fileName.lowercased())
        }
    }

    /// Dossier de la console cible, à côté du dossier actuel (créé s'il n'existe pas)
    private nonisolated static func targetFolder(for item: MisplacedGame, created: inout [String]) -> URL? {
        let fm = FileManager.default
        let parent = item.game.consoleRoot.deletingLastPathComponent()
        let children = (try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for child in children where Console.forFolder(named: child.lastPathComponent) == item.target
            && (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return child
        }
        let folder = parent.appendingPathComponent(item.target.folderName, isDirectory: true)
        do { try fm.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return nil }
        created.append(folder.lastPathComponent)
        return folder
    }

    /// Déplace les jeux dans le dossier de leur console, en gardant leurs sous-dossiers. Copie, vérifie la taille,
    /// puis retire l'original (comme « Déplacer » du nettoyage). Un fichier déjà présent à l'arrivée n'est jamais écrasé.
    nonisolated static func move(_ items: [MisplacedGame], progress: @Sendable (Int) -> Void = { _ in }) -> (done: Int, failed: [String]) {
        let fm = FileManager.default
        let store = IdentificationStore.shared
        let cancellation = CloudFile.Cancellation()
        var done = 0
        var failed: [String] = []
        var lines: [String] = []
        var created: [String] = []
        var folders: [String: URL] = [:]
        for (index, item) in items.enumerated() {
            if index % 5 == 0 { progress(index) }
            let game = item.game
            let label = "\(game.console.rawValue)/\(game.fileName) → \(item.target.rawValue)"
            let cacheKey = game.consoleRoot.path + "|" + item.target.rawValue
            let root: URL
            if let cached = folders[cacheKey] { root = cached }
            else if let found = targetFolder(for: item, created: &created) { folders[cacheKey] = found; root = found }
            else { failed.append(label + " (dossier de la console introuvable)"); continue }
            let sourceRoot = game.consoleRoot.standardizedFileURL.path
            var ok = true
            var leftBehind = false
            var newURL: URL?
            for source in GameLibrary.deletableFiles(for: CloudFile.realURL(game.url)) {
                do {
                    try CloudFile.download(source, cancellation: cancellation)
                    var relative = source.deletingLastPathComponent().standardizedFileURL.path
                    relative = relative.hasPrefix(sourceRoot) ? String(relative.dropFirst(sourceRoot.count)) : ""
                    while relative.hasPrefix("/") { relative.removeFirst() }
                    let folder = relative.isEmpty ? root : root.appendingPathComponent(relative, isDirectory: true)
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    let target = folder.appendingPathComponent(source.lastPathComponent)
                    if fm.fileExists(atPath: target.path) { ok = false; failed.append(label + " (existe déjà à l'arrivée, laissé en place)"); break }
                    let expected = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    try CloudFile.coordinatedCopy(from: source, to: target)
                    let copied = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
                    guard copied == expected, copied > 0 else { try? fm.removeItem(at: target); throw CocoaError(.fileWriteUnknown) }
                    if source == CloudFile.realURL(game.url) { newURL = target }
                    if !CloudFile.coordinatedDelete(source) { ok = false; leftBehind = true }
                } catch { ok = false }
            }
            if ok, let newURL {
                done += 1
                lines.append(label)
                // Le jeu garde son nom propre : l'identification suit le fichier à son nouvel emplacement
                let newKey = Game.makeKey(url: newURL, console: item.target, root: root)
                if var record = store.record(forKey: game.key) {
                    record.console = item.target.rawValue
                    store.set(record, forKey: newKey)
                }
                if let hash = store.hash(forKey: game.key) { store.setHash(hash, forKey: newKey) }
            } else if !failed.contains(where: { $0.hasPrefix(label) }) {
                failed.append(label + (leftBehind ? " (copié, mais l'original n'a pas pu être supprimé)" : ""))
            }
        }
        store.save()
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short)
        var body = "# Rétrova — rangement des jeux mal classés, \(stamp)\n# \(done) jeu\(done > 1 ? "x" : "") déplacé\(done > 1 ? "s" : "") dans le dossier de leur console\n"
        if !created.isEmpty { body += "# Dossier\(created.count > 1 ? "s" : "") créé\(created.count > 1 ? "s" : "") : " + Set(created).sorted().joined(separator: ", ") + "\n" }
        body += "\n" + lines.joined(separator: "\n") + "\n"
        if !failed.isEmpty { body += "\n# Échecs (laissés à leur place) :\n" + failed.joined(separator: "\n") + "\n" }
        LibraryCleanup.appendReport(body)
        return (done, failed)
    }
}
