import Foundation

/// Préparation d'un jeu avant lancement : téléchargement iCloud, extraction, place libérée
extension GameLibrary {
    // MARK: Préparation avant lancement (iCloud, zip)

    /// Fichiers nécessaires au jeu : le jeu, les pistes d'un .cue/.gdi, les disques d'un .m3u
    nonisolated static func requiredFiles(for url: URL, cancellation: CloudFile.Cancellation,
                                          onFile: (URL) throws -> Void) throws {
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
            // Jeu en dossier (PS3, PS Vita, Xbox 360) : tous ses fichiers
            let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [])
            while let item = walker?.nextObject() as? URL {
                if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
                try onFile(CloudFile.realURL(item))
            }
            return
        }
        try onFile(url)
        let ext = url.pathExtension.lowercased()
        let dir = url.deletingLastPathComponent()
        // Naomi / Atomiswave : fichiers cités par un .lst, image GD-ROM rangée à côté
        if ext == "lst" || (["zip", "7z"].contains(ext) && ArcadeTitles.shared.system(for: url.deletingPathExtension().lastPathComponent.lowercased())?.hardware == .naomi) {
            for file in NaomiGame.companions(of: url) where CloudFile.exists(file) { try onFile(file) }
        }
        // Romset d'arcade « clone » : le jeu parent (même dossier) est lu aussi
        if ["zip", "7z"].contains(ext),
           let parent = ArcadeTitles.shared.parent(of: url.deletingPathExtension().lastPathComponent.lowercased()) {
            let parentURL = dir.appendingPathComponent(parent + "." + ext)
            if CloudFile.exists(parentURL) { try onFile(parentURL) }
        }
        // Jeu PSN : sa licence du même nom, à côté (.rap pour la PS3, .zrif pour la PS Vita)
        if ext == "pkg" {
            for license in ["rap", "zrif"] {
                let file = url.deletingPathExtension().appendingPathExtension(license)
                if CloudFile.exists(file) { try onFile(file) }
            }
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
        let looksInside = game.console.hardware == .naomi || game.console == .psvita
        guard game.isLinked || needsExtraction || looksInside else { return game }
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
                // Le contenu compte, pas le nom du fichier (voir GameArchive.swift)
                if looksInside {
                    update("Lecture du jeu…", nil)
                    ready.launchURL = try game.console == .psvita ? VitaArchive.resolve(game) : NaomiGame.resolve(game)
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
}
