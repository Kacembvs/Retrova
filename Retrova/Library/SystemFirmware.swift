import Foundation

/// Fichiers système que Rétrova va chercher toute seule : ceux de la première Xbox (programme de démarrage, BIOS) et les
/// logiciels système de Sony (fichiers .PUP), les « BIOS » de la PS3 et de la PS Vita. Ces trois-là se ressemblent
/// (même extension, même début de fichier) : ils sont reconnus à leur nom, puis à leur version de format.
enum SystemFirmware: CaseIterable {
    case ps3, vita, vitaFonts, xboxBoot, xboxBIOS

    var console: Console {
        switch self {
        case .ps3: return .ps3
        case .vita, .vitaFonts: return .psvita
        case .xboxBoot, .xboxBIOS: return .xbox
        }
    }

    /// Nom officiel, celui sous lequel Rétrova range le fichier
    var fileName: String {
        switch self {
        case .ps3: return "PS3UPDAT.PUP"
        case .vita: return "PSVUPDAT.PUP"
        case .vitaFonts: return "PSP2UPDAT.PUP"
        case .xboxBoot: return "mcpx_1.0.bin"
        case .xboxBIOS: return "xbox_bios.bin"
        }
    }

    /// Plus petit, c'est autre chose (ou un téléchargement incomplet) : environ 200, 130 et 55 Mo pour les vrais
    var minimumSize: Int64 {
        switch self {
        case .ps3, .vita: return 100_000_000
        case .vitaFonts: return 20_000_000
        case .xboxBoot: return 512
        case .xboxBIOS: return 262_144
        }
    }

    /// Celui sans lequel les jeux de la console ne démarrent pas
    static func required(by console: Console) -> SystemFirmware? {
        switch console {
        case .ps3: return .ps3
        case .psvita: return .vita
        case .xbox: return .xboxBIOS
        default: return nil
        }
    }

    private static let xboxBIOSNames = ["xbox", "complex", "4627", "5838", "evox", "cerbios", "xecuter", "ind-bios", "indbios"]

    /// Fichiers de la première Xbox : le programme de démarrage à sa taille et à ses premiers et derniers octets (une
    /// mauvaise copie courante est décalée), le BIOS à sa taille et à son nom, ou au dossier « xbox » qui le contient
    private static func identifyXbox(_ file: URL) -> SystemFirmware? {
        let name = file.lastPathComponent.lowercased()
        switch CloudFile.size(file) {
        case 512:
            if CloudFile.isInCloud(file) { return name.contains("mcpx") ? .xboxBoot : nil }
            guard let bytes = try? [UInt8](Data(contentsOf: file)), bytes.count == 512 else { return nil }
            return bytes[0] == 0x33 && bytes[1] == 0xC0 && bytes[510] == 0x02 && bytes[511] == 0xEE ? .xboxBoot : nil
        case 262_144, 524_288, 1_048_576:
            let place = file.deletingLastPathComponent().lastPathComponent.lowercased()
            return xboxBIOSNames.contains { name.contains($0) } || (place.contains("xbox") && !place.contains("360")) ? .xboxBIOS : nil
        default: return nil
        }
    }

    /// Reconnaît un fichier ; nil si ce n'est pas un fichier système (ou s'il est trop petit)
    static func identify(_ file: URL) -> SystemFirmware? {
        let ext = file.pathExtension.lowercased()
        if ["bin", "rom"].contains(ext) { return identifyXbox(file) }
        guard ext == "pup" else { return nil }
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
