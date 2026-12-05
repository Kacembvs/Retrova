import Foundation

// MARK: - Conversion CHD

enum CHDConverter {
    static let autoConvertKey = "retrova.autoCHD"
    /// Place libre exigée en plus de la taille du jeu avant une conversion (fichiers temporaires, marge iOS)
    static let spaceMargin: Int64 = 200_000_000
    static var autoConvert: Bool { UserDefaults.standard.object(forKey: autoConvertKey) as? Bool ?? true }

    private final class ProgressBox {
        let handler: (Double, Double) -> Void
        init(_ handler: @escaping (Double, Double) -> Void) { self.handler = handler }
    }

    /// Image de DVD (.iso de PS2) ou d'UMD (.iso / .cso de PSP) : convertie en CHD « DVD » (secteurs de 2048 octets),
    /// que lisent ARMSX2 et PPSSPP. Les autres (.cue, .gdi, .cdi, .iso de CD) deviennent des CHD « CD ».
    static func isDVD(_ file: URL, console: Console) -> Bool {
        let ext = file.pathExtension.lowercased()
        switch console {
        case .ps2: return ext == "iso"
        case .psp: return ext == "iso" || ext == "cso"
        default: return false
        }
    }

    /// Place de travail en plus du jeu : un .cso est d'abord remis en ISO (fichier temporaire)
    static func extraWorkSpace(for file: URL) -> Int64 {
        file.pathExtension.lowercased() == "cso" ? (CSODecoder.uncompressedSize(of: file) ?? 0) : 0
    }

    /// Convertit une image de disque en .chd. Renvoie nil si tout va bien, sinon le message d'erreur.
    static func convert(_ sheet: URL, to output: URL, console: Console,
                        onProgress: @escaping (Double, Double) -> Void) -> String? {
        var err = [CChar](repeating: 0, count: 512)
        try? FileManager.default.removeItem(at: output)

        // CSO (PSP) : décompressé en ISO temporaire à côté du .chd, puis compressé en CHD « DVD »
        var source = sheet
        var temporary: URL?
        defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
        if sheet.pathExtension.lowercased() == "cso" {
            let iso = output.deletingLastPathComponent()
                .appendingPathComponent(".\(output.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).iso")
            temporary = iso
            do {
                // La décompression compte pour le premier quart de l'avancement
                try CSODecoder.decode(sheet, to: iso) { onProgress($0 * 0.25, 0) }
            } catch {
                return "CSO : \(error.localizedDescription)"
            }
            source = iso
        }
        let fromCSO = temporary != nil
        let box = ProgressBox { complete, ratio in onProgress(fromCSO ? 0.25 + complete * 0.75 : complete, ratio) }
        let context = Unmanaged.passRetained(box).toOpaque()
        defer { Unmanaged<ProgressBox>.fromOpaque(context).release() }

        let create = isDVD(sheet, console: console) ? retrova_chd_create_dvd : retrova_chd_create_cd
        let rc = create(source.path, output.path, { ctx, complete, ratio in
            guard let ctx else { return 1 }
            Unmanaged<ProgressBox>.fromOpaque(ctx).takeUnretainedValue().handler(complete, ratio)
            return 1
        }, context, &err, err.count)
        return rc == 0 ? nil : String(cString: err)
    }

    struct Result { var converted = 0; var savedBytes: Int64 = 0; var errors: [String] = [] }

    /// Convertit chaque .cue/.gdi/.iso complet du dossier en « Dreamcast/<nom>.chd ».
    /// Si tout le dossier a été converti, il est supprimé (pistes .bin comprises).
    static func convertFolder(_ folder: URL, console: Console, progress: @escaping (String) -> Void) -> Result {
        let fm = FileManager.default
        var result = Result()
        guard let e = fm.enumerator(at: folder, includingPropertiesForKeys: nil) else { return result }
        var sheets: [URL] = []
        var otherGames = false
        for case let url as URL in e {
            let ext = url.pathExtension.lowercased()
            if console.chdConvertible.contains(ext) { sheets.append(url) }
            else if console.extensions.contains(ext) && ext != "m3u" { otherGames = true }
        }
        // Un .iso cité par un .cue est une piste, pas un jeu à part
        let referenced = Set(sheets.flatMap { DiscSheet.referencedFiles(in: $0).map { $0.lowercased() } })
        sheets = sheets.filter { !($0.pathExtension.lowercased() == "iso" && referenced.contains($0.lastPathComponent.lowercased())) }

        var allOK = !sheets.isEmpty
        let before = folderSize(folder)
        for sheet in sheets {
            if !DiscSheet.missingFiles(for: sheet).isEmpty { allOK = false; continue }
            let name = sheet.deletingPathExtension().lastPathComponent
            let output = console.gamesDir.appendingPathComponent(name + ".chd")
            if let error = convert(sheet, to: output, console: console, onProgress: { complete, _ in
                progress("Conversion CHD — \(name) : \(Int(complete * 100)) %")
            }) {
                allOK = false
                result.errors.append("\(sheet.lastPathComponent) : conversion CHD impossible (\(error)). Le jeu reste dans son format d'origine.")
            } else {
                result.converted += 1
            }
        }
        if allOK && !otherGames {
            let after = sheets.reduce(Int64(0)) { sum, sheet in
                let chd = console.gamesDir.appendingPathComponent(sheet.deletingPathExtension().lastPathComponent + ".chd")
                return sum + ((try? fm.attributesOfItem(atPath: chd.path)[.size] as? Int64) ?? 0)
            }
            result.savedBytes = before - after
            try? fm.removeItem(at: folder)
        }
        progress("")
        return result
    }

    enum InPlaceError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    private final class VerifyBox {
        let handler: (Double) -> Void
        init(_ handler: @escaping (Double) -> Void) { self.handler = handler }
    }

    /// Relit le .chd en entier et contrôle son empreinte. nil = intact.
    static func verify(_ chd: URL, onProgress: @escaping (Double) -> Void) -> String? {
        let box = VerifyBox(onProgress)
        let context = Unmanaged.passRetained(box).toOpaque()
        defer { Unmanaged<VerifyBox>.fromOpaque(context).release() }
        var err = [CChar](repeating: 0, count: 512)
        let rc = retrova_chd_verify(chd.path, { ctx, complete, _ in
            guard let ctx else { return 1 }
            Unmanaged<VerifyBox>.fromOpaque(ctx).takeUnretainedValue().handler(complete)
            return 1
        }, context, &err, err.count)
        return rc == 0 ? nil : String(cString: err)
    }

    /// Un jeu d'un dossier lié devient un .chd à la même place ; renvoie le .chd et les octets gagnés.
    static func convertInPlace(_ game: Game, progress: @escaping (String) -> Void) -> Swift.Result<(URL, Int64), Error> {
        let fm = FileManager.default
        let sheet = game.url
        let name = sheet.deletingPathExtension().lastPathComponent
        let destination = sheet.deletingLastPathComponent().appendingPathComponent(name + ".chd")
        if CloudFile.exists(destination) { return .failure(InPlaceError.message("un \(name).chd existe déjà à côté.")) }

        // 1. Récupérer le jeu complet (pistes comprises) depuis iCloud
        let cancellation = CloudFile.Cancellation()
        var sources: [URL] = []
        do {
            try GameLibrary.requiredFiles(for: sheet, cancellation: cancellation) { file in
                sources.append(file)
                if CloudFile.isInCloud(file) {
                    progress("Téléchargement — \(file.lastPathComponent)")
                    try CloudFile.download(file, cancellation: cancellation)
                }
            }
        } catch { return .failure(error) }
        let missing = DiscSheet.missingFiles(for: sheet)
        if !missing.isEmpty { return .failure(InPlaceError.message("pistes manquantes : \(missing.joined(separator: ", ")).")) }
        let before = sources.reduce(Int64(0)) { $0 + CloudFile.size($1) }

        // 2. Assez de place pour le .chd dans le dossier de travail ?
        let work = fm.temporaryDirectory.appendingPathComponent("Conversion-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        if let free = try? work.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free < before + extraWorkSpace(for: sheet) + spaceMargin {
            let needed = before + extraWorkSpace(for: sheet)
            return .failure(InPlaceError.message("pas assez de place sur l'iPhone (il faut environ \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) de libre)."))
        }

        // 3. Conversion puis vérification complète
        let output = work.appendingPathComponent(name + ".chd")
        if let error = convert(sheet, to: output, console: game.console, onProgress: { c, _ in progress("Conversion CHD — \(name) : \(Int(c * 100)) %") }) {
            return .failure(InPlaceError.message(error))
        }
        if let error = verify(output, onProgress: { c in progress("Vérification — \(name) : \(Int(c * 100)) %") }) {
            return .failure(InPlaceError.message("vérification échouée (\(error)), l'original est conservé."))
        }

        // 4. Le .chd rejoint le dossier lié, puis l'original est retiré
        progress("Envoi du .chd — \(name)")
        do { try CloudFile.coordinatedCopy(from: output, to: destination) } catch {
            return .failure(InPlaceError.message("écriture du .chd impossible (\(error.localizedDescription)), l'original est conservé."))
        }
        let after = CloudFile.size(output)
        guard CloudFile.size(destination) == after else {
            CloudFile.coordinatedDelete(destination)
            return .failure(InPlaceError.message("copie du .chd incomplète, l'original est conservé."))
        }
        // Les .m3u du dossier qui citaient l'ancien fichier pointent maintenant vers le .chd
        let dir = sheet.deletingLastPathComponent()
        for m3u in ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []) where m3u.pathExtension.lowercased() == "m3u" {
            guard let text = try? String(contentsOf: m3u, encoding: .utf8), text.contains(sheet.lastPathComponent) else { continue }
            try? text.replacingOccurrences(of: sheet.lastPathComponent, with: destination.lastPathComponent)
                .write(to: m3u, atomically: true, encoding: .utf8)
        }
        for file in sources { CloudFile.coordinatedDelete(file) }
        return .success((destination, before - after))
    }

    static func folderSize(_ folder: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
