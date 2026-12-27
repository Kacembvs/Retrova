import Foundation
import UIKit

/// Dossiers de Rétrova, visibles dans l'app Fichiers (Sur mon iPhone › Rétrova).
enum Storage {
    static let fm = FileManager.default

    static var documents: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Jeux copiés dans l'app, un sous-dossier par console aux noms standard : ROMs/psx, ROMs/snes…
    static var roms: URL { documents.appendingPathComponent("ROMs", isDirectory: true) }
    /// BIOS Dreamcast : dc_boot.bin et dc_flash.bin (facultatifs)
    static var bios: URL { documents.appendingPathComponent("BIOS", isDirectory: true) }
    static var saves: URL { documents.appendingPathComponent("Sauvegardes", isDirectory: true) }
    static var states: URL { documents.appendingPathComponent("Etats", isDirectory: true) }
    static var logs: URL { documents.appendingPathComponent("Journaux", isDirectory: true) }
    /// Tes logos de consoles : Thèmes/logos/psx.png, snes.png… (remplacent les emblèmes de Rétrova)
    static var logos: URL { documents.appendingPathComponent("Thèmes/logos", isDirectory: true) }
    /// Images des manettes et bornes de l'accueil Linear déposées par l'utilisateur (Fichiers › Rétrova ›
    /// Thèmes › manettes › dreamcast.png…) : elles remplacent celles livrées avec l'app
    static var systemArt: URL { documents.appendingPathComponent("Thèmes/manettes", isDirectory: true) }

    private static var logoCache: [Console: UIImage?] = [:]
    static func customLogo(for console: Console) -> UIImage? {
        if let cached = logoCache[console] { return cached }
        var image: UIImage?
        for ext in ["png", "jpg", "jpeg", "webp"] {
            let url = logos.appendingPathComponent("\(console.folderName).\(ext)")
            if let data = try? Data(contentsOf: url), let loaded = UIImage(data: data) { image = loaded; break }
        }
        logoCache[console] = image
        return image
    }

    /// Dossier « système » donné au cœur. Flycast y cherche « dc/dc_boot.bin » :
    /// « dc » est un lien vers Documents/BIOS.
    static var system: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("System", isDirectory: true)
    }

    static func prepare() {
        migrateLegacyFolders()
        if GCKit.isEmbedded { syncGameCubeIPLs() }
        for dir in Console.allCases.filter(\.available).map(\.gamesDir) + [bios, saves, states, logs, system, logos, systemArt] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        // Lien RELATIF : le chemin absolu du conteneur change à chaque mise à jour de l'app,
        // un lien absolu se retrouve cassé (impossible d'écrire dc_nvmem.bin).
        let link = system.appendingPathComponent("dc")
        let relativeTarget = "../../../Documents/BIOS"
        if (try? fm.destinationOfSymbolicLink(atPath: link.path)) != relativeTarget {
            try? fm.removeItem(at: link)
            try? fm.createSymbolicLink(atPath: link.path, withDestinationPath: relativeTarget)
        }
        let readme = bios.appendingPathComponent("A LIRE.txt")
        if !fm.fileExists(atPath: readme.path) {
            let text = """
            Place ici les BIOS de TES consoles (facultatifs, mais recommandés) :
              Dreamcast : dc_boot.bin, dc_flash.bin
              PlayStation : scph5501.bin (USA), scph5502.bin (Europe), scph5500.bin (Japon)…
              Game Boy Advance : gba_bios.bin
              Neo Geo : neogeo.zip (obligatoire pour les jeux Neo Geo)
            Sans BIOS, Rétrova utilise un BIOS de remplacement intégré (pas d'animation de démarrage).
            """
            try? text.write(to: readme, atomically: true, encoding: .utf8)
        }
        ScraperKeysFile.writeTemplateIfMissing()
    }

    /// Builds ≤ 31 : « Dreamcast », « PlayStation »… à la racine. On les déplace dans ROMs/<nom court>
    /// (les jeux, leurs sauvegardes et leurs statistiques suivent : la clé d'un jeu est relative à son dossier).
    private static func migrateLegacyFolders() {
        try? fm.createDirectory(at: roms, withIntermediateDirectories: true)
        for console in Console.allCases {
            guard let legacy = console.legacyFolderName else { continue }
            let old = documents.appendingPathComponent(legacy, isDirectory: true)
            guard fm.fileExists(atPath: old.path) else { continue }
            let new = console.gamesDir
            if !fm.fileExists(atPath: new.path) {
                try? fm.moveItem(at: old, to: new)
                continue
            }
            // Les deux existent : on fusionne le contenu
            for item in (try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil)) ?? [] {
                let target = new.appendingPathComponent(item.lastPathComponent)
                if !fm.fileExists(atPath: target.path) { try? fm.moveItem(at: item, to: target) }
            }
            if ((try? fm.contentsOfDirectory(atPath: old.path)) ?? []).isEmpty { try? fm.removeItem(at: old) }
        }
    }

    /// BIOS PS1 connus (noms habituels)
    /// BIOS des bornes Sega lues par Flycast (rangés dans BIOS, vus par Flycast dans system/dc)
    static let naomiBIOSNames: Set<String> = ["naomi.zip", "naomi2.zip", "naomigd.zip", "awbios.zip", "hod2bios.zip",
                                              "f355bios.zip", "f355dlx.zip", "airlbios.zip"]

    static let ps1BIOSNames: Set<String> = ["scph5500.bin", "scph5501.bin", "scph5502.bin", "scph1001.bin",
                                            "scph7001.bin", "scph7502.bin", "scph101.bin", "psxonpsp660.bin", "scph1000.bin", "scph7003.bin"]

    static func fileSize(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            ?? ((try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)
    }

    /// BIOS reconnus : Dreamcast (dc_boot/dc_flash) ; PlayStation = tout fichier de 512 Ko
    /// (scph5501.bin, SCPH-5502.BIN, psxonpsp660.bin…), quel que soit son nom.
    static func isBIOSFile(_ url: URL, console: Console? = nil) -> Bool {
        let lower = url.lastPathComponent.lowercased()
        if lower == "dc_boot.bin" || lower == "dc_flash.bin" { return true }
        // Game Boy (Advance) pour mGBA, Neo Geo pour FBNeo
        if ["gba_bios.bin", "gb_bios.bin", "gbc_bios.bin", "sgb_bios.bin", "neogeo.zip"].contains(lower) { return true }
        if naomiBIOSNames.contains(lower) { return true }
        if ps1BIOSNames.contains(lower) { return true }
        let ext = url.pathExtension.lowercased()
        // « bios.bin », « saturn_bios.bin », « uni-bioscd.rom » font aussi 512 Ko : seul un nom PlayStation compte
        let looksLikePS1BIOS = lower.contains("scph") || lower.contains("psx") || lower.contains("ps1") || console == .ps1
        if looksLikePS1BIOS && (ext == "bin" || ext == "rom" || ext == "bios") {
            return fileSize(url) == 524_288
        }
        return false
    }

    /// BIOS de la GameCube (IPL, 2 Mio) : logo et intro de la console. Dolphin le cherche dans
    /// Documents/GameCube/GC/<région>/IPL.bin, une copie par région (USA, EUR, JAP).
    static let gameCubeIPLs = ["iplusa.bin": "USA", "iplpal.bin": "EUR", "ipljap.bin": "JAP", "ipljpn.bin": "JAP"]
    static let gameCubeIPLSize = 2_097_152
    static let gameCubeIPLRegions = ["USA", "EUR", "JAP"]

    static func gameCubeIPLURL(region: String) -> URL {
        GCKit.userDirectory.appendingPathComponent("GC/\(region)/IPL.bin")
    }

    /// Nom de fichier d'un IPL GameCube (IPL.bin, iplusa.bin, iplpal.bin, gc-ntsc-12.bin, gc-pal-12.bin…)
    static func isGameCubeIPLName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".bin") && (lower.hasPrefix("ipl") || lower.hasPrefix("gc-") || lower.hasPrefix("gc_"))
    }

    /// Région écrite dans un nom (fichier ou dossier) : iplpal, gc-ntsc-u, EUR, USA, JAP, NTSC-J…
    private static func gameCubeRegion(inName name: String) -> String? {
        let lower = name.lowercased()
        if let region = gameCubeIPLs[lower] { return region }
        let words = Set(lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        if !words.isDisjoint(with: ["eur", "pal", "europe", "eu", "uk", "fr", "fra", "ger", "de", "esp", "ita"]) { return "EUR" }
        if !words.isDisjoint(with: ["jap", "jpn", "japan", "jp", "ntscj", "j"]) || lower.contains("ntsc-j") || lower.contains("ntsc_j") { return "JAP" }
        if !words.isDisjoint(with: ["usa", "us", "ntscu", "america", "u"]) || lower.contains("ntsc-u") || lower.contains("ntsc_u") { return "USA" }
        return nil
    }

    /// Région écrite dans l'en-tête de l'IPL : ses 256 premiers octets sont en clair (« … PAL Revision 1.0 »
    /// ou « … NTSC Revision 1.0 »). PAL → EUR ; NTSC ne dit pas si c'est USA ou JAP.
    static func gameCubeIPLHeaderIsPAL(_ url: URL) -> Bool? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 256), let text = String(data: head, encoding: .isoLatin1),
              text.contains("Nintendo") else { return nil }
        if text.contains("PAL") { return true }
        if text.contains("NTSC") { return false }
        return nil
    }

    /// Région d'un IPL GameCube trouvé n'importe où : d'abord son nom (iplpal.bin…), puis les dossiers qui le
    /// contiennent (BIOS/EUR/IPL.bin, rangement habituel de Dolphin), puis son en-tête (PAL → EUR).
    /// nil quand rien ne permet de savoir : il n'est alors pas rangé au hasard.
    static func gameCubeIPLRegion(for url: URL) -> String? {
        let fromName = gameCubeRegion(inName: url.deletingPathExtension().lastPathComponent)
        var fromFolder: String?
        var folder = url.deletingLastPathComponent()
        for _ in 0..<3 where fromFolder == nil && folder.pathComponents.count > 1 {
            fromFolder = gameCubeRegion(inName: folder.lastPathComponent)
            folder = folder.deletingLastPathComponent()
        }
        let region = fromName ?? fromFolder
        switch gameCubeIPLHeaderIsPAL(url) {
        case true?: return "EUR"                              // l'en-tête l'emporte : un IPL PAL va toujours dans EUR
        case false?: return region == "EUR" ? nil : region     // NTSC rangé dans « EUR » : incohérent, on ne devine pas
        case nil: return region
        }
    }

    /// Range un IPL GameCube là où Dolphin le cherche ; renvoie sa région s'il a été rangé (ou y était déjà)
    @discardableResult
    static func installGameCubeIPL(_ file: URL) -> String? {
        guard fileSize(file) == gameCubeIPLSize, let region = gameCubeIPLRegion(for: file) else { return nil }
        let target = gameCubeIPLURL(region: region)
        if fm.contentsEqual(atPath: file.path, andPath: target.path) { return region }
        try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: target)
        return (try? fm.copyItem(at: file, to: target)) != nil ? region : nil
    }

    /// Le BIOS de la GameCube est rangé avec les autres (Rétrova › BIOS, à n'importe quelle profondeur) : on le met
    /// là où Dolphin le cherche, comme pour toutes les consoles. Appelé au démarrage et avant chaque partie.
    /// Répare aussi un IPL rangé dans la mauvaise région par une version précédente (en-tête PAL hors d'EUR).
    static func syncGameCubeIPLs() {
        for region in gameCubeIPLRegions {
            let placed = gameCubeIPLURL(region: region)
            guard fm.fileExists(atPath: placed.path), let isPAL = gameCubeIPLHeaderIsPAL(placed) else { continue }
            if isPAL != (region == "EUR") {
                let right = gameCubeIPLURL(region: isPAL ? "EUR" : "USA")
                if isPAL, !fm.fileExists(atPath: right.path) {
                    try? fm.createDirectory(at: right.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? fm.moveItem(at: placed, to: right)
                } else {
                    try? fm.removeItem(at: placed)
                }
            }
        }
        guard let walker = fm.enumerator(at: bios, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]) else { return }
        for case let file as URL in walker {
            guard fileSize(file) == gameCubeIPLSize,
                  isGameCubeIPLName(file.lastPathComponent) || gameCubeIPLHeaderIsPAL(file) != nil else { continue }
            installGameCubeIPL(file)
        }
    }

    /// Taille d'un BIOS PS2 (ROM de 4 Mio)
    static let ps2BIOSSize = 4_194_304
    /// En-tête du répertoire interne d'une ROM PS2 (ROMDIR), dont la première entrée s'appelle « RESET »
    private static let ps2ROMDirMarker = Data("RESET".utf8) + Data(count: 5)
    private static let ps2ROMDirSearchLength = 65_536

    /// Vrai BIOS PS2 : 4 Mio et une entrée « RESET » dans son répertoire interne (comme PCSX2 le vérifie)
    static func isPS2BIOS(_ url: URL) -> Bool {
        guard fileSize(url) == ps2BIOSSize, let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: ps2ROMDirSearchLength) else { return false }
        return head.range(of: ps2ROMDirMarker) != nil
    }

    /// BIOS du Mega-CD aux noms attendus par Genesis Plus GX et PicoDrive
    static let segaCDBIOSNames = ["bios_CD_U.bin", "bios_CD_E.bin", "bios_CD_J.bin"]

    static var ps1BIOSFiles: [String] {
        ((try? fm.contentsOfDirectory(atPath: bios.path)) ?? [])
            .filter { name in
                let lower = name.lowercased()
                let playstation = ps1BIOSNames.contains(lower) || lower.contains("scph") || lower.contains("psx") || lower.contains("ps1")
                return playstation && fileSize(bios.appendingPathComponent(name)) == 524_288
            }
            .sorted()
    }

    /// BIOS présents pour une console (noms de fichiers)
    static func biosFiles(for console: Console) -> [String] {
        func has(_ name: String) -> Bool { fm.fileExists(atPath: bios.appendingPathComponent(name).path) }
        // Consoles sœurs : BIOS de leur machine, sauf le Famicom Disk System et l'Atomiswave qui ont le leur
        switch console {
        case .fds: return has("disksys.rom") ? ["disksys.rom"] : []
        case .atomiswave: return has("awbios.zip") ? ["awbios.zip"] : []
        case .naomi: return ["naomi.zip", "naomi2.zip", "naomigd.zip"].filter(has)
        default: break
        }
        switch console.hardware {
        case .dreamcast: return has("dc_boot.bin") ? ["dc_boot.bin"] : []
        case .ps1: return ps1BIOSFiles
        case .gba: return ["gba_bios.bin", "gb_bios.bin", "gbc_bios.bin"].filter(has)
        case .neogeo: return has("neogeo.zip") ? ["neogeo.zip"] : []
        case .segacd: return segaCDBIOSNames.filter(has)
        case .pcenginecd: return has("syscard3.pce") ? ["syscard3.pce"] : []
        case .nds: return ["bios7.bin", "bios9.bin", "firmware.bin"].filter(has)
        case .gamecube:
            return ["USA", "EUR", "JAP"].filter { fm.fileExists(atPath: gameCubeIPLURL(region: $0).path) }.map { "IPL \($0)" }
        case .ps2:
            let folder = PS2Kit.biosDirectory
            return ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { isPS2BIOS(folder.appendingPathComponent($0)) }
                .sorted()
        case .ps3:
            if let version = PS3Kit.firmwareVersion { return ["Logiciel système \(version)"] }
            return PS3Kit.firmwareFile.map { [$0.lastPathComponent] } ?? []
        case .xbox:
            // Les deux fichiers sont indispensables : un seul ne compte pas
            return XboxKit.missingFiles.isEmpty ? XboxKit.requiredFiles.map(\.fileName) : []
        case .psvita:
            if VitaKit.firmwareInstalled { return ["Logiciel système installé"] }
            // Les polices seules (PSP2UPDAT.PUP) ne suffisent pas à démarrer un jeu
            return VitaKit.firmwareFile(.vita) == nil ? [] : [SystemFirmware.vita, .vitaFonts].filter { VitaKit.firmwareFile($0) != nil }.map(\.fileName)
        default: return []
        }
    }

    /// Consoles qui démarrent sans BIOS mais en profitent (intro et logo de la console, meilleure compatibilité) :
    /// la page de la console dit toujours si le BIOS est là, pour que le joueur puisse l'ajouter
    static func hasOptionalBIOS(_ console: Console) -> Bool {
        [.gamecube, .nds, .dreamcast, .gba].contains(console)
    }

    /// Consoles qui n'ont besoin d'aucun BIOS dans Rétrova (PS2 : seul ARMSX2 intégré en demande un)
    static func needsNoBIOS(_ console: Console) -> Bool {
        if console == .ps2 { return console.core?.runsInPS2Kit != true }
        // GameCube / Wii : Dolphin démarre les jeux sans BIOS (celui de la GameCube ne sert qu'à son intro)
        if console == .gamecube || console == .wii { return true }
        // DS : melonDS démarre aussi sans BIOS (BIOS libres intégrés), mais les vrais sont conseillés
        // Famicom Disk System : FCEUmm a besoin de disksys.rom, contrairement aux cartouches Famicom / NES
        if console == .fds { return false }
        return [.snes, .nes, .megadrive, .sega32x, .mastersystem, .gamegear, .pcengine, .gb, .gbc, .ngp, .ngpc, .n64, .psp, .xbox360,
                .cps1, .cps2, .cps3, .arcade].contains(console.hardware)
    }

    static var hasBIOS: Bool {
        fm.fileExists(atPath: bios.appendingPathComponent("dc_boot.bin").path)
    }

    /// Le jeu a changé de nom de fichier (conversion .chd) : ses états de sauvegarde le suivent
    static func renameStates(from oldName: String, to newName: String) {
        for item in (try? fm.contentsOfDirectory(atPath: states.path)) ?? [] where item.hasPrefix(oldName + ".slot") {
            let target = newName + item.dropFirst(oldName.count)
            try? fm.moveItem(at: states.appendingPathComponent(item), to: states.appendingPathComponent(String(target)))
        }
    }

    static func stateURL(for game: Game, slot: Int) -> URL {
        states.appendingPathComponent("\(game.fileName).slot\(slot).state")
    }

    static func stateThumbnailURL(for game: Game, slot: Int) -> URL {
        states.appendingPathComponent("\(game.fileName).slot\(slot).png")
    }
}
