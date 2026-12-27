import UIKit

/// Ajout de jeux et de BIOS, conversion CHD, suppression
extension GameLibrary {
    /// Convertit en .chd les jeux déjà présents (.cue/.gdi/.iso rangés dans leur dossier).
    func convertExistingToCHD() {
        isImporting = true
        UIApplication.shared.isIdleTimerDisabled = true   // un gros jeu prend du temps : l'écran reste allumé
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var result = CHDConverter.Result()
            let report: (String) -> Void = { text in Task { @MainActor in self.progressText = text.isEmpty ? nil : text } }
            for console in Console.allCases where console.available {
            let root = console.gamesDir
            let folders = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            for folder in folders {
                let r = CHDConverter.convertFolder(folder, console: console, progress: report)
                result.converted += r.converted
                result.savedBytes += r.savedBytes
                result.errors += r.errors
            }
            // .cue/.gdi/.iso posés directement à la racine
            let loose = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
                .filter { console.chdConvertible.contains($0.pathExtension.lowercased()) && DiscSheet.missingFiles(for: $0).isEmpty }
            for sheet in loose {
                if console == .ps3 {
                    switch CHDConverter.convertPS3(sheet, progress: report) {
                    case .success(let gained):
                        result.converted += 1
                        result.savedBytes += gained
                    case .failure(let error): result.errors.append("\(sheet.lastPathComponent) : \(error.localizedDescription)")
                    }
                    continue
                }
                let name = sheet.deletingPathExtension().lastPathComponent
                let output = root.appendingPathComponent(name + ".chd")
                let refs = DiscSheet.referencedFiles(in: sheet).map { sheet.deletingLastPathComponent().appendingPathComponent($0) }
                let before = ([sheet] + refs).reduce(Int64(0)) { $0 + ((try? fm.attributesOfItem(atPath: $1.path)[.size] as? Int64) ?? 0) }
                if let error = CHDConverter.convert(sheet, to: output, console: console, onProgress: { c, _ in report("Conversion CHD — \(name) : \(Int(c * 100)) %") }) {
                    result.errors.append("\(sheet.lastPathComponent) : \(error)")
                } else {
                    result.converted += 1
                    let after = (try? fm.attributesOfItem(atPath: output.path)[.size] as? Int64) ?? 0
                    result.savedBytes += before - after
                    ([sheet] + refs).forEach { try? fm.removeItem(at: $0) }
                }
            }
            }
            report("")
            let saved = ByteCountFormatter.string(fromByteCount: max(0, result.savedBytes), countStyle: .file)
            var message = result.converted == 0 ? "Aucun jeu à convertir." : "\(result.converted) jeu\(result.converted > 1 ? "x" : "") converti\(result.converted > 1 ? "s" : "") en CHD, \(saved) gagnés."
            if !result.errors.isEmpty { message += "\n\n" + result.errors.joined(separator: "\n") }
            await MainActor.run {
                self.isImporting = false
                UIApplication.shared.isIdleTimerDisabled = false
                self.lastImportMessage = message
                self.refresh()
            }
        }
    }

    /// Compression des jeux d'un dossier lié (iCloud…) dans le format de leur console (CHD ou RVZ), un par un
    /// et proprement : téléchargement, conversion dans un dossier de travail, vérification complète, puis le
    /// fichier compressé remplace l'original dans le dossier (l'original part dans « Supprimés récemment »).
    func compressLinked(_ selection: [Game]? = nil) {
        let candidates = (selection ?? games.filter { $0.isLinked }).filter(Self.isCompressible)
        guard !candidates.isEmpty else {
            lastImportMessage = "Aucun jeu à compresser dans tes dossiers liés."
            return
        }
        let formats = Set(candidates.compactMap { $0.console.compressedFormat?.label }).sorted().joined(separator: " / ")
        isImporting = true
        UIApplication.shared.isIdleTimerDisabled = true
        Task.detached(priority: .userInitiated) {
            let report: @Sendable (String) -> Void = { text in Task { @MainActor in self.progressText = text.isEmpty ? nil : text } }
            var converted: [(old: Game, new: URL)] = []
            var errors: [String] = []
            var saved: Int64 = 0
            for (index, game) in candidates.enumerated() {
                // Place gagnée affichée au fur et à mesure ; quitter l'app n'annule rien de déjà converti
                let gainedSoFar = saved > 0 ? " · \(ByteCountFormatter.string(fromByteCount: saved, countStyle: .file)) gagnés" : ""
                let prefix = candidates.count > 1 ? "[\(index + 1)/\(candidates.count)\(gainedSoFar)] " : ""
                let result: Swift.Result<(URL, Int64), Error>
                switch game.console.compressedFormat {
                case .rvz?: result = RVZConverter.convertInPlace(game, progress: { report(prefix + $0) })
                case .zar?: result = ZARConverter.convertInPlace(game, progress: { report(prefix + $0) })
                default: result = CHDConverter.convertInPlace(game, progress: { report(prefix + $0) })
                }
                switch result {
                case .success(let (chd, gained)):
                    converted.append((game, chd))
                    saved += gained
                case .failure(let error):
                    errors.append("\(game.fileName) : \(error.localizedDescription)")
                }
            }
            report("")
            let savedText = ByteCountFormatter.string(fromByteCount: max(0, saved), countStyle: .file)
            var message = converted.isEmpty ? "Aucun jeu converti."
                : "\(converted.count) jeu\(converted.count > 1 ? "x" : "") converti\(converted.count > 1 ? "s" : "") en \(formats) dans ton dossier, \(savedText) gagnés.\nLes originaux sont dans « Supprimés récemment » d'iCloud pendant 30 jours."
            if !errors.isEmpty { message += "\n\n" + errors.joined(separator: "\n") }
            await MainActor.run {
                for (old, chd) in converted {
                    let renamed = Game(url: chd, console: old.console, consoleRoot: old.consoleRoot)
                    GameStatsStore.shared.rename(from: old.key, to: renamed.key)
                    Storage.renameStates(from: old.fileName, to: renamed.fileName)
                }
                self.isImporting = false
                UIApplication.shared.isIdleTimerDisabled = false
                self.lastImportMessage = message
                self.refresh()
            }
        }
    }

    /// Jeu qui peut être compressé (CHD, RVZ ou ZAR selon la console) à sa place
    nonisolated static func isCompressible(_ game: Game) -> Bool {
        // Xbox 360 : aussi pour un jeu copié dans Rétrova (la conversion groupée des CHD ne le concerne pas)
        (game.isLinked || game.console.compressedFormat == .zar) && game.console.compressible.contains(game.url.pathExtension.lowercased())
    }

    /// Dossier (ou fichiers) de BIOS : chaque BIOS est reconnu et rangé pour sa console
    func importBIOS(_ urls: [URL]) {
        isImporting = true
        Task.detached(priority: .userInitiated) {
            // Le dossier est retenu : un BIOS ajouté plus tard y sera cherché sans rien redemander
            BIOSFolders.remember(urls)
            let message = BIOSScanner.run(urls) { text in
                Task { @MainActor in self.progressText = text.isEmpty ? nil : text }
            }
            await MainActor.run {
                self.isImporting = false
                self.lastImportMessage = message
                self.refresh()
            }
        }
    }

    static let copyImportsKey = "retrova.copyImports"

    /// Ajout de jeux : par défaut, Rétrova pointe vers les fichiers là où ils sont (aucune copie).
    /// Les BIOS, eux, sont rangés dans l'app (quelques centaines de Ko).
    func importFiles(_ urls: [URL], console: Console = .dreamcast) {
        if !UserDefaults.standard.bool(forKey: Self.copyImportsKey) {
            let bios = urls.filter { url in
                let started = url.startAccessingSecurityScopedResource()
                defer { if started { url.stopAccessingSecurityScopedResource() } }
                return Storage.isBIOSFile(url, console: console)
            }
            if !bios.isEmpty { importBIOS(bios) }
            let games = urls.filter { !bios.contains($0) }
            guard !games.isEmpty else { return }
            if games.count == 1 {
                link(games[0], console: console)
            } else {
                games.forEach { link($0, console: console, quiet: true) }
                lastImportMessage = "\(games.count) éléments ajoutés à \(console.name), sans copie. Ils restent où ils sont."
            }
            return
        }
        isImporting = true
        Task.detached(priority: .userInitiated) {
            let message = GameImporter.run(urls, console: console) { text in
                Task { @MainActor in self.progressText = text.isEmpty ? nil : text }
            }
            await MainActor.run {
                self.isImporting = false
                self.lastImportMessage = message
                self.refresh()
            }
        }
    }

    /// Supprime un jeu : copié dans Rétrova, son dossier ; lié (iCloud, Sur mon iPhone…), ses fichiers dans le
    /// dossier d'origine (pistes .bin d'un .cue, disques d'un .m3u). iCloud les garde 30 jours dans « Supprimés
    /// récemment ». Le jeu quitte la liste tout de suite, puis les dossiers sont relus.
    func delete(_ game: Game) {
        publish(games.filter { $0.id != game.id })
        guard !game.isLinked else {
            Task.detached(priority: .userInitiated) {
                Self.deletableFiles(for: game.url).forEach { CloudFile.coordinatedDelete($0) }
                await MainActor.run { self.refresh(full: true) }
            }
            return
        }
        let root = game.console.gamesDir.standardizedFileURL.pathComponents
        let parts = game.url.standardizedFileURL.pathComponents
        if parts.count > root.count + 1, Array(parts.prefix(root.count)) == root {
            // Jeu dans son propre dossier (zip/7z extrait, .cue + .bin) : on supprime tout le dossier de premier niveau
            let top = game.console.gamesDir.appendingPathComponent(parts[root.count], isDirectory: true)
            try? FileManager.default.removeItem(at: top)
        } else {
            try? FileManager.default.removeItem(at: game.url)
        }
        refresh()
    }

    /// Fichiers qui forment le jeu (pas le romset parent d'un clone d'arcade, partagé avec d'autres jeux)
    nonisolated static func deletableFiles(for url: URL) -> [URL] {
        var files = [url]
        let ext = url.pathExtension.lowercased()
        let dir = url.deletingLastPathComponent()
        if DiscSheet.sheetExtensions.contains(ext) {
            files += DiscSheet.referencedFiles(in: url).map { dir.appendingPathComponent($0) }
        } else if ext == "m3u", let text = try? String(contentsOf: url, encoding: .utf8) {
            for line in text.split(whereSeparator: \.isNewline) {
                let entry = line.trimmingCharacters(in: .whitespaces)
                guard !entry.isEmpty, !entry.hasPrefix("#") else { continue }
                files += deletableFiles(for: dir.appendingPathComponent(entry))
            }
        }
        return files
    }

    nonisolated static func containsGame(_ folder: URL, console: Console) -> Bool {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return false }
        for case let url as URL in e where console.extensions.contains(url.pathExtension.lowercased()) { return true }
        return false
    }
}
