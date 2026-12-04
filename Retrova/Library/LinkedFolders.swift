import Foundation

// MARK: - Dossiers de ROMs liés

/// Dossiers de ROMs choisis une fois dans Fichiers (iCloud Drive, Sur mon iPhone, disque externe…).
/// Les jeux restent où ils sont : rien n'est copié dans Rétrova. On garde un signet (« bookmark »)
/// qui redonne l'accès au dossier à chaque lancement.
enum LinkedFolders {
    private static let defaultsKey = "retrova.linkedFolders"
    private static var accessing: [URL] = []

    /// Dossiers liés, accès ouvert (appelé au lancement de l'app)
    static func restore() -> [URL] {
        accessing.forEach { $0.stopAccessingSecurityScopedResource() }
        accessing = []
        var bookmarks = UserDefaults.standard.array(forKey: defaultsKey) as? [Data] ?? []
        var changed = false
        for (index, data) in bookmarks.enumerated() {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
            if url.startAccessingSecurityScopedResource() { accessing.append(url) }
            if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                bookmarks[index] = fresh
                changed = true
            }
        }
        if changed { UserDefaults.standard.set(bookmarks, forKey: defaultsKey) }
        return accessing
    }

    static var folders: [URL] { accessing }

    /// Lie un dossier choisi dans le sélecteur de fichiers
    @discardableResult
    static func add(_ url: URL) -> Bool {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else { return false }
        var bookmarks = UserDefaults.standard.array(forKey: defaultsKey) as? [Data] ?? []
        // Pas de doublon : on remplace un signet qui pointe déjà vers ce dossier
        let path = url.standardizedFileURL.path
        bookmarks.removeAll { old in
            var stale = false
            let resolved = try? URL(resolvingBookmarkData: old, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
            return resolved?.standardizedFileURL.path == path
        }
        bookmarks.append(data)
        UserDefaults.standard.set(bookmarks, forKey: defaultsKey)
        _ = restore()
        return true
    }

    static func remove(_ url: URL) {
        let path = url.standardizedFileURL.path
        var bookmarks = UserDefaults.standard.array(forKey: defaultsKey) as? [Data] ?? []
        bookmarks.removeAll { old in
            var stale = false
            let resolved = try? URL(resolvingBookmarkData: old, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
            return resolved?.standardizedFileURL.path == path
        }
        UserDefaults.standard.set(bookmarks, forKey: defaultsKey)
        _ = restore()
    }

    /// Dossiers de consoles reconnus dans un dossier lié : le dossier lui-même (« psx »),
    /// ses sous-dossiers (« ROMs/psx », « ROMs/snes »…) ou un niveau plus bas (« ROMs/Sony/psx »).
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

    static func coordinatedDelete(_ url: URL) {
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { target in
            try? FileManager.default.removeItem(at: target)
        }
        if FileManager.default.fileExists(atPath: placeholderURL(for: url).path) {
            try? FileManager.default.removeItem(at: placeholderURL(for: url))
        }
    }
}
