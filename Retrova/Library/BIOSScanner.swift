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
    ]

    /// Parcourt les fichiers / dossiers choisis et range les BIOS trouvés ; renvoie le compte rendu
    static func run(_ selection: [URL], progress: @escaping (String) -> Void) -> String {
        let fm = FileManager.default
        var accessed: [URL] = []
        for url in selection where url.startAccessingSecurityScopedResource() { accessed.append(url) }
        defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }
        try? fm.createDirectory(at: Storage.bios, withIntermediateDirectories: true)

        var files: [URL] = []
        for url in selection {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
               let e = fm.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: []) {
                for case let raw as URL in e {
                    if raw.lastPathComponent.hasPrefix(".") && !CloudFile.isPlaceholder(raw) { continue }
                    if (try? raw.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
                    files.append(CloudFile.realURL(raw))
                }
            } else {
                files.append(url)
            }
        }

        var found: [Console: Set<String>] = [:]
        let cancellation = CloudFile.Cancellation()
        for (index, file) in files.enumerated() {
            let lower = file.lastPathComponent.lowercased()
            let ext = file.pathExtension.lowercased()
            guard ["bin", "rom", "bios", "zip", "img", "gb", "gba", "gbc"].contains(ext) || lower.contains("bios") else { continue }
            let size = CloudFile.size(file)
            guard size > 0, size <= 4_000_000 else { continue } // un BIOS fait au plus quelques Mo
            progress("Recherche des BIOS… \(index + 1)/\(files.count)")
            if CloudFile.isInCloud(file) { try? CloudFile.download(file, cancellation: cancellation) }

            var target: Known?
            if lower == "neogeo.zip" {
                target = Known(console: .neogeo, name: "neogeo.zip")
            } else if let data = try? Data(contentsOf: file) {
                let md5 = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
                target = byMD5[md5]
            }
            // Pas reconnu par empreinte : on se fie au nom habituel (dump différent mais valide)
            if target == nil, Storage.isBIOSFile(file) {
                let console: Console = lower.hasPrefix("dc_") ? .dreamcast
                    : (lower.hasPrefix("gb") || lower.hasPrefix("sgb")) ? .gba : .ps1
                target = Known(console: console, name: lower)
            }
            guard let target else { continue }
            let destination = Storage.bios.appendingPathComponent(target.name)
            try? fm.removeItem(at: destination)
            if (try? fm.copyItem(at: file, to: destination)) != nil {
                found[target.console, default: []].insert(target.name)
            }
        }
        progress("")

        guard !found.isEmpty else {
            return "Aucun BIOS reconnu dans ta sélection.\n\nRecherchés : dc_boot.bin / dc_flash.bin (Dreamcast), scph5500/5501/5502… (PlayStation), gba_bios.bin (GBA), neogeo.zip (Neo Geo)."
        }
        var lines = Console.allCases.compactMap { console -> String? in
            guard let names = found[console] else { return nil }
            return "✓ \(console.name) : \(names.sorted().joined(separator: ", "))"
        }
        let missing = [Console.dreamcast, .ps1, .gba, .neogeo].filter { found[$0] == nil && Storage.biosFiles(for: $0).isEmpty }
        if !missing.isEmpty { lines.append("\nToujours sans BIOS : " + missing.map(\.name).joined(separator: ", ")) }
        lines.append("\nPS2, Super Nintendo et Mega Drive n'en ont pas besoin.")
        return "BIOS rangés automatiquement :\n\n" + lines.joined(separator: "\n")
    }
}
