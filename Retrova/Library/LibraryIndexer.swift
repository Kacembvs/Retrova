import Foundation

/// Parcours des dossiers de jeux, pensé pour des collections de milliers de fichiers sur iCloud :
/// - chaque dossier est lu en une seule fois (propriétés iCloud et taille comprises) ;
/// - un dossier dont la date n'a pas changé depuis la dernière analyse n'est pas relu ;
/// - les dossiers techniques (images, vidéos des lanceurs) et ceux que tu as masqués sont ignorés.
enum LibraryIndexer {
    struct FolderSnapshot: Codable {
        var stamp: Double
        var games: [Game]
        var subfolders: [String]
    }

    private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("dossiers-v4.json")
    }

    private static func loadCache() -> [String: FolderSnapshot] {
        guard let data = try? Data(contentsOf: cacheURL),
              let cache = try? JSONDecoder().decode([String: FolderSnapshot].self, from: data) else { return [:] }
        return cache
    }

    private static func saveCache(_ cache: [String: FolderSnapshot]) {
        if let data = try? JSONEncoder().encode(cache) { try? data.write(to: cacheURL, options: .atomic) }
    }

    private static let keys: [URLResourceKey] = [.isDirectoryKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
                                                  .fileSizeKey]

    /// `full` : relit tous les dossiers, même ceux dont la date n'a pas changé (iCloud ne met pas toujours
    /// à jour la date d'un dossier quand un fichier y est supprimé depuis un autre appareil)
    static func scanAll(sources: [LinkedSource], hidden: Set<String>, full: Bool = false,
                        report: @escaping ([Game]) -> Void) -> [Game] {
        let old = full ? [:] : loadCache()
        var fresh: [String: FolderSnapshot] = [:]
        var all: [Game] = []
        var seen = Set<String>()
        var lastReport = Date()
        func add(_ list: [Game]) {
            for game in list where seen.insert(game.id).inserted { all.append(game) }
            if Date().timeIntervalSince(lastReport) > 0.6 { lastReport = Date(); report(all) }
        }

        // 1. Jeux copiés dans l'app (anciens imports)
        for console in Console.allCases where console.available {
            walk(console.gamesDir, console: console, root: console.gamesDir, linked: false,
                 hidden: hidden, old: old, fresh: &fresh, add: add)
        }
        // 2. Sources liées
        for source in sources {
            if source.isFile {
                guard let console = source.console, console.available else { continue }
                var game = Game(url: source.url, console: console, consoleRoot: source.url.deletingLastPathComponent())
                game.isLinked = true
                game.inCloud = CloudFile.isInCloud(source.url)
                game.size = CloudFile.size(source.url)
                add([game])
                continue
            }
            for (console, dir) in LinkedFolders.consoleFolders(in: source) where console.available {
                walk(dir, console: console, root: dir, linked: true, hidden: hidden, old: old, fresh: &fresh, add: add)
            }
        }
        saveCache(fresh)
        return all.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private static func walk(_ dir: URL, console: Console, root: URL, linked: Bool, hidden: Set<String>,
                             old: [String: FolderSnapshot], fresh: inout [String: FolderSnapshot],
                             add: ([Game]) -> Void, depth: Int = 0) {
        guard depth < 8 else { return }
        let path = dir.standardizedFileURL.path
        if hidden.contains(path) { return }
        let stamp = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let snapshot: FolderSnapshot
        let cacheKey = console.rawValue + "|" + path
        if stamp > 0, let cached = old[cacheKey], cached.stamp == stamp {
            snapshot = cached
        } else {
            snapshot = list(dir, console: console, root: root, linked: linked, stamp: stamp)
        }
        fresh[cacheKey] = snapshot
        add(snapshot.games)
        for name in snapshot.subfolders {
            walk(dir.appendingPathComponent(name, isDirectory: true), console: console, root: root, linked: linked,
                 hidden: hidden, old: old, fresh: &fresh, add: add, depth: depth + 1)
        }
    }

    /// Lecture d'un seul dossier (sans descendre dans les sous-dossiers)
    private static func list(_ dir: URL, console: Console, root: URL, linked: Bool, stamp: Double) -> FolderSnapshot {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [])) ?? []
        var extensions = console.extensions
        // Dossier lié : les jeux zippés se lancent directement (extraits à la volée au lancement)
        if linked && !console.keepsArchives { extensions.formUnion(["zip", "7z"]) }
        var games: [Game] = []
        var subfolders: [String] = []
        var referenced = Set<String>()
        for raw in items {
            let name = raw.lastPathComponent
            let values = try? raw.resourceValues(forKeys: Set(keys))
            let placeholder = CloudFile.isPlaceholder(raw)
            if name.hasPrefix(".") && !placeholder { continue }
            if values?.isDirectory == true {
                if console.isGameFolder(raw) {
                    var game = Game(url: raw, console: console, consoleRoot: root)
                    game.isLinked = linked
                    games.append(game)
                    continue
                }
                if !LinkedFolders.isIgnoredFolder(name) { subfolders.append(name) }
                continue
            }
            let url = CloudFile.realURL(raw)
            let ext = url.pathExtension.lowercased()
            guard extensions.contains(ext) else { continue }
            let lower = url.lastPathComponent.lowercased()
            if lower == "neogeo.zip" || Storage.naomiBIOSNames.contains(lower) { continue } // BIOS
            if Storage.isBIOSFile(url, console: nil) && ext != "zip" { continue }
            // Arcade : chaque jeu rejoint sa carte (Neo Geo, CPS-1/2/3, autres), même si tout est mélangé
            var gameConsole = console
            if console.isArcade, let system = ArcadeTitles.shared.system(for: url.deletingPathExtension().lastPathComponent.lowercased()),
               system.available {
                gameConsole = system
            }
            // Naomi et Atomiswave mélangés dans un même dossier : chaque jeu rejoint sa borne
            if console.hardware == .naomi, let system = ArcadeTitles.shared.system(for: url.deletingPathExtension().lastPathComponent.lowercased()),
               system.hardware == .naomi {
                gameConsole = system
            }
            var gameRoot = root
            // Naomi / Atomiswave rangés avec la Dreamcast (dossier « Naomi » dans « dc »…) : ce sont des
            // bornes d'arcade, elles rejoignent leur propre système, sans mélange
            if console == .dreamcast, ["zip", "7z"].contains(ext),
               let system = ArcadeTitles.shared.system(for: url.deletingPathExtension().lastPathComponent.lowercased()),
               system.hardware == .naomi {
                gameConsole = system
                gameRoot = dir
            }
            var game = Game(url: url, console: gameConsole, consoleRoot: gameRoot)
            game.isLinked = linked
            game.inCloud = placeholder
                || (values?.isUbiquitousItem == true && values?.ubiquitousItemDownloadingStatus == .notDownloaded)
            game.size = Int64(values?.fileSize ?? 0)
            if placeholder { game.size = CloudFile.size(url) }
            // Dossier lié : on n'ouvre pas les .cue (ça forcerait des téléchargements) ; contrôle au lancement
            if !linked { game.missingTracks = DiscSheet.missingFiles(for: url) }
            games.append(game)
            if ext == "m3u", !game.inCloud, let text = try? String(contentsOf: url, encoding: .utf8) {
                text.split(whereSeparator: \.isNewline).forEach {
                    referenced.insert(dir.appendingPathComponent(String($0).trimmingCharacters(in: .whitespaces)).lastPathComponent.lowercased())
                }
            }
        }
        if !referenced.isEmpty { games.removeAll { referenced.contains($0.url.lastPathComponent.lowercased()) } }
        if console.hardware == .naomi { games = NaomiGame.withoutDuplicates(games) }
        subfolders.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        return FolderSnapshot(stamp: stamp, games: games, subfolders: subfolders)
    }
}
