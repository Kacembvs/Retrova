import Foundation

/// Dossiers où Rétrova va chercher elle-même un BIOS manquant : ceux que le joueur a donnés (« Ajouter des BIOS »),
/// retenus d'une session à l'autre, et les dossiers « bios » de ses sources de jeux.
enum BIOSFolders {
    private static let defaultsKey = "retrova.bios.folders"
    /// Un dossier BIOS est peu profond (un niveau par console, parfois par région)
    private static let maximumDepth = 4

    private static func resolve(_ data: Data) -> URL? {
        var stale = false
        return try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Retient les dossiers choisis par le joueur (un fichier seul n'est pas retenu)
    static func remember(_ urls: [URL]) {
        var bookmarks = UserDefaults.standard.array(forKey: defaultsKey) as? [Data] ?? []
        for url in urls {
            let started = url.startAccessingSecurityScopedResource()
            defer { if started { url.stopAccessingSecurityScopedResource() } }
            guard isFolder(url), let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else { continue }
            let path = url.standardizedFileURL.path
            bookmarks.removeAll { resolve($0)?.standardizedFileURL.path == path }
            bookmarks.append(data)
        }
        UserDefaults.standard.set(bookmarks, forKey: defaultsKey)
    }

    /// Dossiers « bios » des sources de jeux : la source elle-même, ou jusqu'à deux niveaux dessous
    private static func linkedFolders() -> [URL] {
        func children(_ url: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []).filter(isFolder)
        }
        func isBIOS(_ url: URL) -> Bool { url.lastPathComponent.lowercased().contains("bios") }
        var found: [URL] = []
        for source in LinkedFolders.sources where !source.isFile {
            // Dossier « bios » rangé à côté des consoles (ROMs/bios) ou dans l'une d'elles (ROMs/ps3/bios)
            let level1 = children(source.url)
            if isBIOS(source.url) { found.append(source.url) }
            found += level1.filter(isBIOS)
            found += level1.filter { !isBIOS($0) }.flatMap { children($0).filter(isBIOS) }
        }
        return found
    }

    /// Cherche le logiciel système PS3 et le confie à `body` pendant que l'accès au dossier est ouvert.
    /// Rend nil si aucun dossier ne le contient. À appeler hors du fil principal.
    static func withPS3Firmware<T>(_ body: (URL) throws -> T) rethrows -> T? {
        let remembered = (UserDefaults.standard.array(forKey: defaultsKey) as? [Data] ?? []).compactMap(resolve)
        let opened = remembered.filter { $0.startAccessingSecurityScopedResource() }
        defer { opened.forEach { $0.stopAccessingSecurityScopedResource() } }
        for folder in remembered + linkedFolders() {
            if let file = firmware(in: folder, depth: 0) { return try body(file) }
        }
        return nil
    }

    private static func firmware(in folder: URL, depth: Int) -> URL? {
        guard depth < maximumDepth else { return nil }
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])) ?? []
        var subfolders: [URL] = []
        for raw in items {
            if raw.lastPathComponent.hasPrefix(".") && !CloudFile.isPlaceholder(raw) { continue }
            if isFolder(raw) { subfolders.append(raw); continue }
            let file = CloudFile.realURL(raw)
            if file.pathExtension.lowercased() == "pup", CloudFile.size(file) >= PS3Kit.firmwareMinimumSize { return file }
        }
        return subfolders.lazy.compactMap { firmware(in: $0, depth: depth + 1) }.first
    }
}

extension GameLibrary {
    enum FirmwareSearch { case ready, notFound, cancelled, failed(String) }

    /// Logiciel système PS3 absent de Rétrova : pris dans les dossiers BIOS du joueur (téléchargé d'iCloud si besoin)
    func fetchPS3Firmware() async -> FirmwareSearch {
        guard preparing == nil else { return .cancelled }
        let cancellation = CloudFile.Cancellation()
        preparingCancellation = cancellation
        preparing = PreparingGame(title: "PlayStation 3", detail: "Recherche du logiciel système dans ton dossier BIOS…", fraction: nil)
        defer { preparing = nil; preparingCancellation = nil }
        let show: @Sendable (String) -> Void = { text in Task { @MainActor in self.preparing?.detail = text } }
        return await Task.detached(priority: .userInitiated) { () -> FirmwareSearch in
            do {
                let copied: Bool? = try BIOSFolders.withPS3Firmware { file in
                    if CloudFile.isInCloud(file) {
                        show("Téléchargement iCloud : \(file.lastPathComponent)")
                        try CloudFile.download(file, cancellation: cancellation)
                    }
                    show("Copie du logiciel système PS3…")
                    let fm = FileManager.default
                    let destination = Storage.bios.appendingPathComponent(PS3Kit.firmwareFileName)
                    let partial = Storage.bios.appendingPathComponent("PS3UPDAT.partiel")
                    try fm.createDirectory(at: Storage.bios, withIntermediateDirectories: true)
                    try? fm.removeItem(at: partial)
                    try fm.copyItem(at: file, to: partial)
                    try? fm.removeItem(at: destination)
                    try fm.moveItem(at: partial, to: destination)
                    return true
                }
                return copied == true ? .ready : .notFound
            } catch {
                if case CloudFile.DownloadError.cancelled = error { return .cancelled }
                return .failed(error.localizedDescription)
            }
        }.value
    }
}
