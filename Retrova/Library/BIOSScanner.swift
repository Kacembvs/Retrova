import Foundation
import CryptoKit

/// Reconnaît tout seul les BIOS d'un dossier (ou de fichiers) choisi, même renommés, grâce à leur
/// empreinte MD5, puis les range sous le nom attendu par chaque console. Les BIOS pèsent quelques
/// centaines de Ko : on les copie (une copie sûre, même si iCloud renvoie le dossier dans le nuage).
enum BIOSScanner {
    struct Known {
        let console: Console
        let name: String
    }

    /// Empreintes MD5 des BIOS reconnus (dumps de référence libretro / Redump)
    static let byMD5: [String: Known] = [
        // Dreamcast
        "e10c53c2f8b90bab96ead2d368858623": Known(console: .dreamcast, name: "dc_boot.bin"),
        "0a93f7940c455905bea6e392dfde92a4": Known(console: .dreamcast, name: "dc_flash.bin"),
        "93a9766f14159b403178ac77417c6b68": Known(console: .dreamcast, name: "dc_boot.bin"),
        // PlayStation
        "8dd7d5296a650fac7319bce665a6a53c": Known(console: .ps1, name: "scph5500.bin"),
        "490f666e1afb15b7362b406ed1cea246": Known(console: .ps1, name: "scph5501.bin"),
        "32736f17079d0b2b7024407c39bd3050": Known(console: .ps1, name: "scph5502.bin"),
        "924e392ed05558ffdb115408c263dccf": Known(console: .ps1, name: "scph1001.bin"),
        "1e68c231d0896b7eadcad1d7d8e76129": Known(console: .ps1, name: "scph7001.bin"),
        "b9d9a0286c33dc6b7237bb13cd46fdee": Known(console: .ps1, name: "scph7502.bin"),
        "6e3735ff4c7dc899ee98981385f6f3d0": Known(console: .ps1, name: "scph101.bin"),
        "c53ca5908936d412331790f4426c6c33": Known(console: .ps1, name: "psxonpsp660.bin"),
        "8e4c14f567745eff2f0408c8129f72a6": Known(console: .ps1, name: "scph1000.bin"),
        // Game Boy / Game Boy Advance
        "a860e8c0b6d573d191e4ec7db1b1e4f6": Known(console: .gba, name: "gba_bios.bin"),
        "32fbbd84168d3482956eb3c5051637f5": Known(console: .gba, name: "gb_bios.bin"),
        "dbfce9db9deaa2567f6a84fde55f9680": Known(console: .gba, name: "gbc_bios.bin"),
        "2efd74e3232ff260e371b99f84024f7f": Known(console: .segacd, name: "bios_CD_U.bin"),
        "e66fa1dc5820d254611fdcdba0662372": Known(console: .segacd, name: "bios_CD_E.bin"),
        "278a9397d192149e84e820ac621a8edd": Known(console: .segacd, name: "bios_CD_J.bin"),
        "38179df8f4ac870017db21ebcbf53114": Known(console: .pcenginecd, name: "syscard3.pce"),
        "ca30b50f880eb660a320674ed365ef7a": Known(console: .fds, name: "disksys.rom"),
        "df692a80a5b1bc90728bc3dfc76cd948": Known(console: .nds, name: "bios7.bin"),
        "a392174eb3e572fed6447e956bde4b25": Known(console: .nds, name: "bios9.bin"),
    ]

    /// BIOS reconnus à leur nom exact (archives d'arcade, fichiers aux noms standard)
    static func byName(_ lower: String) -> Known? {
        if lower == "neogeo.zip" { return Known(console: .neogeo, name: lower) }
        if lower == "awbios.zip" { return Known(console: .atomiswave, name: lower) }
        if Storage.naomiBIOSNames.contains(lower) { return Known(console: .naomi, name: lower) }
        if lower == "disksys.rom" { return Known(console: .fds, name: lower) }
        if lower == "dc_boot.bin" || lower == "dc_flash.bin" { return Known(console: .dreamcast, name: lower) }
        if ["gba_bios.bin", "gb_bios.bin", "gbc_bios.bin", "sgb_bios.bin"].contains(lower) { return Known(console: .gba, name: lower) }
        if Storage.ps1BIOSNames.contains(lower) { return Known(console: .ps1, name: lower) }
        if Storage.isGameCubeIPLName(lower) { return Known(console: .gamecube, name: lower) }
        if let cd = Storage.segaCDBIOSNames.first(where: { $0.lowercased() == lower }) { return Known(console: .segacd, name: cd) }
        if lower == "syscard3.pce" { return Known(console: .pcenginecd, name: lower) }
        if ["bios7.bin", "bios9.bin", "firmware.bin"].contains(lower) { return Known(console: .nds, name: lower) }
        return nil
    }

    /// Parcourt les fichiers / dossiers choisis et range les BIOS trouvés ; renvoie le compte rendu.
    /// Une grosse archive « tous les BIOS » (zip / 7z) est ouverte et fouillée elle aussi.
    static func run(_ selection: [URL], progress: @escaping (String) -> Void) -> String {
        let fm = FileManager.default
        var accessed: [URL] = []
        for url in selection where url.startAccessingSecurityScopedResource() { accessed.append(url) }
        defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }
        try? fm.createDirectory(at: Storage.bios, withIntermediateDirectories: true)

        var found: [Console: Set<String>] = [:]
        var ignored = 0
        let cancellation = CloudFile.Cancellation()
        let work = fm.temporaryDirectory.appendingPathComponent("BIOS-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: work) }

        func list(_ urls: [URL]) -> [URL] {
            var files: [URL] = []
            for url in urls {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
                   let e = fm.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: []) {
                    for case let raw as URL in e {
                        if raw.lastPathComponent.hasPrefix(".") && !CloudFile.isPlaceholder(raw) { continue }
                        if (try? raw.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
                        files.append(CloudFile.realURL(raw))
                    }
                } else {
                    files.append(CloudFile.realURL(url))
                }
            }
            return files
        }

        func store(_ file: URL, as target: Known) {
            // PS2 : rangé là où le moteur ARMSX2 intégré le cherche (Documents/PS2/bios)
            // GameCube : GC/<région>/IPL.bin dans les données de Dolphin
            // (région lue dans le nom, le dossier qui le contient — EUR/USA/JAP — ou son en-tête)
            if target.console == .gamecube {
                if let region = Storage.installGameCubeIPL(file) { found[.gamecube, default: []].insert("IPL \(region)") }
                return
            }
            let folder = target.console == .ps2 ? PS2Kit.biosDirectory : Storage.bios
            let destination = folder.appendingPathComponent(target.name)
            try? fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: destination)
            if (try? fm.copyItem(at: file, to: destination)) != nil {
                found[target.console, default: []].insert(target.name)
            }
        }

        func scan(_ files: [URL], depth: Int) {
            for (index, file) in files.enumerated() {
                let lower = file.lastPathComponent.lowercased()
                let ext = file.pathExtension.lowercased()
                guard ["bin", "rom", "bios", "zip", "7z", "img", "gb", "gba", "gbc", "pce", "md", "pup"].contains(ext) || lower.contains("bios") else { continue }
                let size = CloudFile.size(file)
                guard size > 0 else { continue }
                progress("Recherche des BIOS… \(index + 1)/\(files.count)")

                // Logiciels système PS3 et PS Vita, fichiers de la première Xbox
                let firmware = SystemFirmware.identify(file)
                if ext == "pup", firmware == nil { continue }
                if let firmware {
                    if CloudFile.isInCloud(file) { try? CloudFile.download(file, cancellation: cancellation) }
                    // Choisi depuis le dossier BIOS lui-même : il est déjà à sa place
                    if file.standardizedFileURL == Storage.bios.appendingPathComponent(firmware.fileName).standardizedFileURL {
                        found[firmware.console, default: []].insert(firmware.fileName)
                    } else {
                        store(file, as: Known(console: firmware.console, name: firmware.fileName))
                    }
                    continue
                }

                // 1. Nom exact (naomi.zip, awbios.zip, neogeo.zip, dc_boot.bin, scph5501.bin…)
                if let target = byName(lower), size <= 64_000_000,
                   target.console != .gamecube || size == Storage.gameCubeIPLSize {
                    if CloudFile.isInCloud(file) { try? CloudFile.download(file, cancellation: cancellation) }
                    store(file, as: target)
                    continue
                }
                // 2. Grosse archive (pack de BIOS) : on l'ouvre et on fouille dedans
                if ["zip", "7z"].contains(ext), size > 4_000_000, depth == 0 {
                    progress("Ouverture de \(file.lastPathComponent)…")
                    if CloudFile.isInCloud(file) { try? CloudFile.download(file, cancellation: cancellation) }
                    let folder = work.appendingPathComponent("\(index)", isDirectory: true)
                    try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    let ok: Bool
                    if ext == "zip" {
                        ok = RetrovaUnzip(file.path, folder.path, nil) >= 0
                    } else {
                        var buffer = [CChar](repeating: 0, count: 256)
                        ok = Retrova7zExtract(file.path, folder.path, &buffer, buffer.count) >= 0
                    }
                    if ok { scan(list([folder]), depth: depth + 1) }
                    try? fm.removeItem(at: folder)
                    continue
                }
                // 3. BIOS PS2 (4 Mo, quel que soit son nom ou sa région) : reconnu à son contenu
                if size == Storage.ps2BIOSSize {
                    if CloudFile.isInCloud(file) { try? CloudFile.download(file, cancellation: cancellation) }
                    if Storage.isPS2BIOS(file) { store(file, as: Known(console: .ps2, name: lower)) }
                    continue
                }
                // 4. Empreinte MD5 (BIOS renommé)
                guard size <= 4_000_000 else { continue }
                if CloudFile.isInCloud(file) { try? CloudFile.download(file, cancellation: cancellation) }
                if let data = try? Data(contentsOf: file) {
                    let md5 = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    if let target = byMD5[md5] { store(file, as: target); continue }
                }
                // 5. Nom PlayStation reconnaissable (dump différent mais valide)
                if Storage.isBIOSFile(file), !lower.hasPrefix("dc_") {
                    store(file, as: Known(console: .ps1, name: lower))
                    continue
                }
                if lower.contains("bios") { ignored += 1 }
            }
        }

        scan(list(selection), depth: 0)
        progress("")

        guard !found.isEmpty else {
            return "Aucun BIOS reconnu dans ta sélection.\n\nRecherchés : dc_boot.bin / dc_flash.bin (Dreamcast), IPL.bin dans EUR / USA / JAP ou iplpal / iplusa (GameCube), naomi.zip (Naomi), awbios.zip (Atomiswave), disksys.rom (Famicom Disk System), scph5500/5501/5502… (PlayStation), BIOS PS2 de 4 Mo (PlayStation 2), PS3UPDAT.PUP (PlayStation 3), PSVUPDAT.PUP et PSP2UPDAT.PUP (PlayStation Vita), mcpx_1.0.bin et un BIOS nommé « xbox », « complex » ou « 4627 » (Xbox), gba_bios.bin (GBA), neogeo.zip (Neo Geo), bios_CD_U/E/J.bin (Mega-CD), syscard3.pce (PC Engine CD), bios7.bin / bios9.bin / firmware.bin (DS)."
        }
        var lines = Console.allCases.compactMap { console -> String? in
            guard let names = found[console] else { return nil }
            return "✓ \(console.name) : \(names.sorted().joined(separator: ", "))"
        }
        let consoles = [Console.dreamcast, .naomi, .atomiswave, .ps1] + (PS2Kit.isEmbedded ? [.ps2] : [])
            + (GCKit.isEmbedded ? [.gamecube] : []) + (PS3Kit.isEmbedded ? [.ps3] : []) + (VitaKit.isEmbedded ? [.psvita] : []) + (XboxKit.isEmbedded ? [.xbox] : []) + [.gba, .neogeo]
            + [Console.segacd, .pcenginecd, .fds].filter(\.available)
        let missing = consoles.filter { found[$0] == nil && Storage.biosFiles(for: $0).isEmpty }
        if !missing.isEmpty { lines.append("\nToujours sans BIOS : " + missing.map(\.name).joined(separator: ", ")) }
        if ignored > 0 { lines.append("\n\(ignored) autre(s) BIOS ignoré(s) : consoles pas encore prises en charge (Saturn, Neo Geo CD…).") }
        return "BIOS rangés automatiquement :\n\n" + lines.joined(separator: "\n")
    }
}
