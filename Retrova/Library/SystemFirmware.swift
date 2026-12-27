import Foundation

/// Logiciels système de Sony (fichiers .PUP), les « BIOS » de la PS3 et de la PS Vita. Les trois se ressemblent
/// (même extension, même début de fichier) : ils sont reconnus à leur nom, puis à leur version de format.
enum SystemFirmware: CaseIterable {
    case ps3, vita, vitaFonts

    var console: Console { self == .ps3 ? .ps3 : .psvita }

    /// Nom officiel, celui sous lequel Rétrova range le fichier
    var fileName: String {
        switch self {
        case .ps3: return "PS3UPDAT.PUP"
        case .vita: return "PSVUPDAT.PUP"
        case .vitaFonts: return "PSP2UPDAT.PUP"
        }
    }

    /// Plus petit, c'est autre chose (ou un téléchargement incomplet) : environ 200, 130 et 55 Mo pour les vrais
    var minimumSize: Int64 {
        switch self {
        case .ps3, .vita: return 100_000_000
        case .vitaFonts: return 20_000_000
        }
    }

    /// Celui sans lequel les jeux de la console ne démarrent pas
    static func required(by console: Console) -> SystemFirmware? {
        switch console {
        case .ps3: return .ps3
        case .psvita: return .vita
        default: return nil
        }
    }

    /// Reconnaît un fichier .pup ; nil si ce n'est pas un logiciel système (ou s'il est trop petit)
    static func identify(_ file: URL) -> SystemFirmware? {
        guard file.pathExtension.lowercased() == "pup" else { return nil }
        let name = file.lastPathComponent.lowercased()
        let size = CloudFile.size(file)
        let kind: SystemFirmware
        if name.contains("psp2") { kind = .vitaFonts }
        else if name.contains("psvu") || name.contains("vita") { kind = .vita }
        else if name.contains("ps3") { kind = .ps3 }
        // Renommé : l'en-tête de la PS Vita finit par 1 (« SCEUF 0 0 1 »), celui de la PS3 par 0
        else if !CloudFile.isInCloud(file), let handle = try? FileHandle(forReadingFrom: file) {
            defer { try? handle.close() }
            let head = [UInt8]((try? handle.read(upToCount: 8)) ?? Data())
            if head.count == 8, head[7] == 1 { kind = size >= SystemFirmware.vita.minimumSize ? .vita : .vitaFonts }
            else { kind = .ps3 }
        } else { kind = .ps3 }
        return size >= kind.minimumSize ? kind : nil
    }

    /// Fichier déjà rangé avec les autres BIOS
    var storedFile: URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Storage.bios.path)) ?? []
        return names.lazy.map { Storage.bios.appendingPathComponent($0) }.first { Self.identify($0) == self }
    }
}
