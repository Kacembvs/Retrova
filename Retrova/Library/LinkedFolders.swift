import Foundation

// MARK: - Sources de jeux liées (jamais copiées)

/// Une source de jeux choisie dans Fichiers : toute une collection (consoles reconnues par le nom
/// des dossiers), le dossier d'une console précise, ou un fichier de jeu. Rien n'est copié :
/// on garde un signet (« bookmark ») qui redonne l'accès à chaque lancement.
struct LinkedSource: Identifiable, Hashable {
    let url: URL
    /// nil = collection complète (dossiers psx, snes… reconnus) ; sinon tous les jeux vont à cette console
    var console: Console?
    var isFile: Bool
    var id: String { url.standardizedFileURL.path }
    var name: String { url.lastPathComponent }

    var kindLabel: String {
        if isFile { return "Jeu \(console?.name ?? "")" }
        if let console { return "Dossier \(console.name)" }
        return "Collection (consoles reconnues automatiquement)"
    }
}

enum LinkedFolders {
    private static let defaultsKey = "retrova.sources"
    private static let legacyKey = "retrova.linkedFolders"
    private static var accessing: [LinkedSource] = []

    private static func load() -> [[String: Any]] {
        if let entries = UserDefaults.standard.array(forKey: defaultsKey) as? [[String: Any]] { return entries }
        // Builds 34-39 : simple liste de signets de collections
        let legacy = (UserDefaults.standard.array(forKey: legacyKey) as? [Data] ?? []).map { ["bookmark": $0] as [String: Any] }
        if !legacy.isEmpty { UserDefaults.standard.set(legacy, forKey: defaultsKey) }
        return legacy
    }

    private static func save(_ entries: [[String: Any]]) {
        UserDefaults.standard.set(entries, forKey: defaultsKey)
    }

    private static func resolve(_ data: Data) -> (URL, Bool)? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        return (url, stale)
    }

    /// Sources liées, accès ouvert (appelé au lancement de l'app)
    @discardableResult
    static func restore() -> [LinkedSource] {
        accessing.forEach { $0.url.stopAccessingSecurityScopedResource() }
        accessing = []
        var entries = load()
        var changed = false
        for (index, entry) in entries.enumerated() {
            guard let data = entry["bookmark"] as? Data, let (url, stale) = resolve(data) else { continue }
            _ = url.startAccessingSecurityScopedResource()
            var isDir: ObjCBool = true
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            let console = (entry["console"] as? String).flatMap(Console.init(rawValue:))
            accessing.append(LinkedSource(url: url, console: console, isFile: exists ? !isDir.boolValue : (entry["file"] as? Bool ?? false)))
            if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                entries[index]["bookmark"] = fresh
                changed = true
            }
        }
        if changed { save(entries) }
        return accessing
    }

    static var sources: [LinkedSource] { accessing }
    /// Compatibilité : URL des sources
    static var folders: [URL] { accessing.map(\.url) }

    /// Ajoute une source (dossier ou fichier) ; console = nil pour une collection complète
    @discardableResult
    static func add(_ url: URL, console: Console? = nil) -> Bool {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else { return false }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        var entries = load()
        let path = url.standardizedFileURL.path
        entries.removeAll { ($0["bookmark"] as? Data).flatMap(resolve)?.0.standardizedFileURL.path == path }
        var entry: [String: Any] = ["bookmark": data, "file": !isDir.boolValue]
        if let console { entry["console"] = console.rawValue }
        entries.append(entry)
        save(entries)
        restore()
        return true
    }

    static func remove(_ url: URL) {
        let path = url.standardizedFileURL.path
        var entries = load()
        entries.removeAll { ($0["bookmark"] as? Data).flatMap(resolve)?.0.standardizedFileURL.path == path }
        save(entries)
        restore()
    }

    /// Change la console d'une source (nil = reconnaissance automatique des dossiers)
    static func setConsole(_ console: Console?, for url: URL) {
        let path = url.standardizedFileURL.path
        var entries = load()
        for index in entries.indices where (entries[index]["bookmark"] as? Data).flatMap(resolve)?.0.standardizedFileURL.path == path {
            if let console { entries[index]["console"] = console.rawValue } else { entries[index].removeValue(forKey: "console") }
        }
        save(entries)
        restore()
    }

    /// Dossiers techniques jamais parcourus (images, vidéos, manuels des lanceurs…)
    static let ignoredFolderNames: Set<String> = [
        "downloadedimages", "downloadedvideos", "downloadedmedia", "media", "images", "videos", "manuals",
        "snap", "snaps", "boxart", "boxarts", "covers", "screenshots", "titles", "wheel", "wheels", "marquees",
        "thumbnails", "fanart", "bios", "saves", "states", "screenshot", "mixart", "logos"
    ]

    static func isIgnoredFolder(_ name: String) -> Bool {
        ignoredFolderNames.contains(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// Dossiers de consoles d'une source : la source elle-même si elle est attribuée à une console,
    /// sinon le dossier lui-même (« psx »), ses sous-dossiers (« ROMs/psx ») ou un niveau plus bas.
    static func consoleFolders(in source: LinkedSource) -> [(console: Console, url: URL)] {
        if let console = source.console { return [(console, source.isFile ? source.url.deletingLastPathComponent() : source.url)] }
        return consoleFolders(in: source.url)
    }

    static func consoleFolders(in root: URL) -> [(console: Console, url: URL)] {
        if let console = Console.forFolder(named: root.lastPathComponent) { return [(console, root)] }
        var found: [(Console, URL)] = []
        for child in subfolders(of: root) {
            if let console = Console.forFolder(named: child.lastPathComponent) {
                found.append((console, child))
            } else {
                for grandChild in subfolders(of: child) {
                    if let console = Console.forFolder(named: grandChild.lastPathComponent) { found.append((console, grandChild)) }
                }
            }
        }
        return found
    }

    /// Sous-dossiers ignorés (pas de console reconnue), pour le message après liaison
    static func unknownFolders(in root: URL) -> [String] {
        guard Console.forFolder(named: root.lastPathComponent) == nil else { return [] }
        return subfolders(of: root)
            .filter { Console.forFolder(named: $0.lastPathComponent) == nil
                && !subfolders(of: $0).contains { Console.forFolder(named: $0.lastPathComponent) != nil } }
            .map(\.lastPathComponent)
    }

    private static func subfolders(of dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                      options: [.skipsHiddenFiles])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }
}

// MARK: - Fichiers iCloud (téléchargés à la demande)

enum CloudFile {
    /// Ancien format iCloud pour un fichier pas encore téléchargé : « .Nom du jeu.chd.icloud »
    static func isPlaceholder(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name.hasPrefix(".") && name.hasSuffix(".icloud")
    }

    /// URL du vrai fichier pour un fichier fantôme « .X.icloud »
    static func realURL(_ url: URL) -> URL {
        guard isPlaceholder(url) else { return url }
        let name = String(url.lastPathComponent.dropFirst().dropLast(".icloud".count))
        return url.deletingLastPathComponent().appendingPathComponent(name)
    }

    static func placeholderURL(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
    }

    /// Nouvelle URL sans valeurs en cache : Foundation mémorise l'état iCloud d'une URL déjà lue,
    /// et ne verrait jamais la fin du téléchargement
    static func fresh(_ url: URL) -> URL { URL(fileURLWithPath: url.path) }

    /// Le fichier est dans le nuage (pas encore sur l'iPhone)
    static func isInCloud(_ url: URL) -> Bool {
        let url = fresh(url)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) { return fm.fileExists(atPath: placeholderURL(for: url).path) }
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              values.isUbiquitousItem == true else { return false }
        return values.ubiquitousItemDownloadingStatus == .notDownloaded
    }

    /// Fichier iCloud présent sur l'iPhone (on peut libérer sa place)
    static func isDownloadedCloudItem(_ url: URL) -> Bool {
        let url = fresh(url)
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              values.isUbiquitousItem == true else { return false }
        return values.ubiquitousItemDownloadingStatus != .notDownloaded
    }

    /// Le fichier existe, sur l'iPhone ou dans le nuage
    static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) || FileManager.default.fileExists(atPath: placeholderURL(for: url).path)
    }

    static func size(_ url: URL) -> Int64 {
        let url = fresh(url)
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize { return Int64(size) }
        // Fichier fantôme : la taille réelle est notée dans le plist
        if let data = try? Data(contentsOf: placeholderURL(for: url)),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let size = plist["NSURLFileSizeKey"] as? Int64 {
            return size
        }
        return 0
    }

    /// Octets du fichier déjà présents sur l'iPhone (sert à la barre de progression)
    static func downloadedBytes(_ url: URL) -> Int64 {
        let values = try? fresh(url).resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
        return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
    }

    final class Cancellation {
        private let lock = NSLock()
        private var coordinator: NSFileCoordinator?
        private(set) var cancelled = false
        func attach(_ c: NSFileCoordinator) { lock.lock(); coordinator = c; lock.unlock() }
        func cancel() { lock.lock(); cancelled = true; coordinator?.cancel(); lock.unlock() }
    }

    enum DownloadError: LocalizedError {
        case failed(String), cancelled
        var errorDescription: String? {
            switch self {
            case .failed(let name): return "Impossible de télécharger « \(name) » depuis iCloud. Vérifie ta connexion."
            case .cancelled: return "Téléchargement annulé."
            }
        }
    }

    /// Télécharge le fichier s'il est dans le nuage (bloquant : à appeler hors du fil principal).
    static func download(_ url: URL, cancellation: Cancellation) throws {
        guard isInCloud(url) else { return }
        if cancellation.cancelled { throw DownloadError.cancelled }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        // La lecture « coordonnée » attend que le fichier soit entièrement arrivé
        let coordinator = NSFileCoordinator()
        cancellation.attach(coordinator)
        var error: NSError?
        coordinator.coordinate(readingItemAt: url, options: [], error: &error) { _ in }
        // La coordination peut rendre la main avant la fin : on attend que le fichier soit vraiment là
        // (au plus 10 min sans aucun progrès)
        var lastBytes: Int64 = -1
        var lastProgress = Date()
        while isInCloud(url) {
            if cancellation.cancelled { throw DownloadError.cancelled }
            let bytes = downloadedBytes(url)
            if bytes != lastBytes { lastBytes = bytes; lastProgress = Date() }
            if Date().timeIntervalSince(lastProgress) > 600 { throw DownloadError.failed(url.lastPathComponent) }
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            Thread.sleep(forTimeInterval: 0.3)
        }
        if cancellation.cancelled { throw DownloadError.cancelled }
        _ = error
    }

    /// Renvoie le fichier dans le nuage pour libérer la place sur l'iPhone
    @discardableResult
    static func evict(_ url: URL) -> Bool {
        guard isDownloadedCloudItem(url) else { return false }
        return (try? FileManager.default.evictUbiquitousItem(at: url)) != nil
    }

    /// Opérations d'écriture « propres » sur un dossier iCloud (copie, suppression)
    static func coordinatedCopy(from source: URL, to destination: URL) throws {
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing, error: &coordError) { target in
            do {
                if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
                try FileManager.default.copyItem(at: source, to: target)
            } catch { copyError = error }
        }
        if let e = coordError ?? copyError { throw e }
    }

    /// Supprime le fichier et rend `true` seulement s'il a bien disparu (sinon une seconde tentative, puis `false`)
    @discardableResult
    static func coordinatedDelete(_ url: URL) -> Bool {
        let fm = FileManager.default
        for _ in 0..<2 {
            var coordError: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { target in
                try? fm.removeItem(at: target)
            }
            if fm.fileExists(atPath: placeholderURL(for: url).path) {
                try? fm.removeItem(at: placeholderURL(for: url))
            }
            if !fm.fileExists(atPath: url.path) && !fm.fileExists(atPath: placeholderURL(for: url).path) { return true }
        }
        return false
    }
}
