import Foundation

/// Consoles prises en charge et moteurs (cœurs libretro) qui les font tourner.
/// Une console est décrite ici une seule fois ; son identité visuelle est dans DesignSystem/ConsoleTheme.swift.
enum Console: String, CaseIterable, Identifiable, Codable {
    // Ordre d'affichage dans le sélecteur
    case dreamcast, ps1, ps2, psp, gamecube, wii, n64, nds, snes, nes, megadrive, segacd, sega32x, mastersystem, gamegear
    case pcengine, pcenginecd, gba, gbc, gb
    case neogeo, cps1, cps2, cps3, naomi, arcade

    var id: String { rawValue }

    var name: String {
        switch self {
        case .dreamcast: return "Dreamcast"
        case .ps1: return "PlayStation"
        case .ps2: return "PlayStation 2"
        case .gamecube: return "GameCube"
        case .wii: return "Wii"
        case .snes: return "Super Nintendo"
        case .megadrive: return "Mega Drive"
        case .mastersystem: return "Master System"
        case .gamegear: return "Game Gear"
        case .gba: return "Game Boy Advance"
        case .gbc: return "Game Boy Color"
        case .gb: return "Game Boy"
        case .neogeo: return "Neo Geo"
        case .cps1: return "CPS-1"
        case .cps2: return "CPS-2"
        case .cps3: return "CPS-3"
        case .naomi: return "Naomi / Atomiswave"
        case .arcade: return "Arcade"
        case .n64: return "Nintendo 64"
        case .psp: return "PSP"
        case .nds: return "Nintendo DS"
        case .nes: return "NES"
        case .segacd: return "Mega-CD"
        case .sega32x: return "32X"
        case .pcengine: return "PC Engine"
        case .pcenginecd: return "PC Engine CD"
        }
    }

    /// Console jouable : au moins un de ses moteurs est intégré à cette version de l'app
    var available: Bool { !installedCores.isEmpty }

    /// Consoles qui ont besoin du JIT (StikDebug) sur iOS
    /// (Avec l'app ARMSX2 à côté, c'est elle qui demande le JIT, pas Rétrova.)
    var needsJIT: Bool {
        [.dreamcast, .naomi, .gamecube, .wii].contains(self) || (self == .ps2 && core?.isExternal != true)
    }

    /// Moteurs capables de faire tourner la console, le conseillé en premier
    var cores: [EmulatorCore] {
        switch self {
        case .dreamcast, .naomi: return [.flycast]
        case .ps1: return [.beetlePSX, .pcsxRearmed]
        case .ps2: return [.armsx2, .play]
        case .gamecube, .wii: return [.dolphin]
        case .snes: return [.snes9x]
        case .megadrive, .mastersystem, .gamegear: return [.genesisPlusGX]
        case .gba, .gbc, .gb: return [.mgba]
        case .neogeo, .cps1, .cps2, .cps3, .arcade: return [.fbneo]
        case .n64: return [.mupen64]
        case .psp: return [.ppsspp]
        case .nds: return [.melonds]
        case .nes: return [.fceumm]
        case .segacd: return [.genesisPlusGX, .picodrive]
        case .sega32x: return [.picodrive]
        case .pcengine, .pcenginecd: return [.beetlePCE]
        }
    }

    var installedCores: [EmulatorCore] { cores.filter(\.isInstalled) }

    static func coreKey(_ console: Console) -> String { "retrova.core.\(console.rawValue)" }

    /// Moteur choisi (Réglages › console › Moteur), sinon le conseillé
    var core: EmulatorCore? {
        let installed = installedCores
        if let raw = UserDefaults.standard.string(forKey: Self.coreKey(self)),
           let chosen = installed.first(where: { $0.rawValue == raw }) { return chosen }
        return installed.first
    }

    /// Framework du moteur choisi (chargé à la demande)
    var coreName: String { core?.framework ?? "" }

    /// Dossier des jeux : noms courts standard (ES-DE / RetroArch), dans Fichiers › Rétrova › ROMs
    var folderName: String {
        switch self {
        case .ps1: return "psx"
        case .gamecube: return "gc"
        default: return rawValue
        }
    }

    /// Ancien nom du dossier (builds ≤ 31), déplacé automatiquement. Seules les consoles de ces versions en ont un :
    /// « GameCube », « PSP »… à la racine de Documents sont les dossiers de travail des moteurs, pas des jeux.
    var legacyFolderName: String? {
        switch self {
        case .dreamcast: return "Dreamcast"
        case .ps1: return "PlayStation"
        case .ps2: return "PlayStation 2"
        case .snes: return "Super Nintendo"
        case .megadrive: return "Mega Drive"
        case .gba: return "Game Boy Advance"
        case .neogeo: return "Neo Geo"
        case .n64: return "Nintendo 64"
        default: return nil
        }
    }

    /// Noms de dossiers reconnus dans une source liée (minuscules, sans espaces ni tirets)
    var folderAliases: Set<String> {
        switch self {
        case .dreamcast: return ["dreamcast", "dc", "segadreamcast"]
        case .naomi: return ["naomi", "naomi2", "naomigd", "seganaomi", "atomiswave", "awave", "sammyatomiswave"]
        case .ps1: return ["psx", "ps1", "playstation", "playstation1", "sonyplaystation"]
        case .ps2: return ["ps2", "playstation2", "sonyplaystation2"]
        case .gamecube: return ["gc", "gamecube", "ngc", "nintendogamecube", "gcn"]
        case .wii: return ["wii", "nintendowii"]
        case .snes: return ["snes", "sfc", "supernintendo", "superfamicom", "snesna", "superfami"]
        case .megadrive: return ["megadrive", "genesis", "md", "segamegadrive", "segagenesis"]
        case .mastersystem: return ["mastersystem", "sms", "segamastersystem", "markiii"]
        case .gamegear: return ["gamegear", "gg", "segagamegear"]
        case .gba: return ["gba", "gameboyadvance", "nintendogameboyadvance"]
        case .gbc: return ["gbc", "gameboycolor", "nintendogameboycolor"]
        case .gb: return ["gb", "gameboy", "nintendogameboy"]
        case .neogeo: return ["neogeo", "snkneogeo", "mvs", "aes"]
        case .cps1: return ["cps1", "cps"]
        case .cps2: return ["cps2"]
        case .cps3: return ["cps3"]
        case .arcade: return ["arcade", "fbneo", "fba", "fbalpha", "finalburnneo"]
        case .n64: return ["n64", "nintendo64"]
        case .psp: return ["psp", "playstationportable", "sonypsp", "sonyplaystationportable"]
        case .nds: return ["nds", "ds", "nintendods"]
        case .nes: return ["nes", "famicom", "fc", "nintendoentertainmentsystem", "fds", "famicomdisksystem"]
        case .segacd: return ["segacd", "megacd", "segamegacd", "mcd", "scd"]
        case .sega32x: return ["sega32x", "32x", "megadrive32x", "genesis32x"]
        case .pcengine: return ["pcengine", "pce", "tg16", "turbografx16", "turbografx", "supergrafx", "sgx", "necpcengine"]
        case .pcenginecd: return ["pcenginecd", "pcecd", "tgcd", "turbografxcd", "turbografx16cd", "necpcenginecd"]
        }
    }

    /// Console correspondant à un nom de dossier (« PSX », « Mega Drive », « gba »…)
    static func forFolder(named name: String) -> Console? {
        let key = name.lowercased().filter { $0.isLetter || $0.isNumber }
        return allCases.first { $0.folderAliases.contains(key) }
    }

    var gamesDir: URL { Storage.roms.appendingPathComponent(folderName, isDirectory: true) }

    /// Fichiers reconnus comme jeux
    var extensions: Set<String> {
        switch self {
        case .dreamcast: return ["chd", "cdi", "gdi", "cue", "m3u", "iso"]
        case .ps1: return ["chd", "cue", "pbp", "m3u", "iso", "img", "ccd", "mds", "ecm"]
        case .ps2: return ["chd", "iso", "cso", "isz", "cue", "elf"]
        case .gamecube: return ["rvz", "iso", "gcm", "gcz", "ciso", "wia", "dol", "elf"]
        case .wii: return ["rvz", "iso", "wbfs", "gcz", "ciso", "wia", "wad", "dol", "elf"]
        case .snes: return ["sfc", "smc", "fig", "swc", "bs"]
        case .megadrive: return ["md", "gen", "smd", "bin", "68k"]
        case .mastersystem: return ["sms", "sg"]
        case .gamegear: return ["gg"]
        case .gba: return ["gba"]
        case .gbc: return ["gbc"]
        case .gb: return ["gb", "sgb"]
        case .neogeo, .cps1, .cps2, .cps3, .arcade: return ["zip", "7z"]
        case .naomi: return ["zip", "7z", "lst"]
        case .n64: return ["n64", "z64", "v64"]
        case .psp: return ["iso", "cso", "pbp", "chd", "elf"]
        case .nds: return ["nds", "dsi"]
        case .nes: return ["nes", "fds", "unf", "unif"]
        case .segacd: return ["chd", "cue", "iso", "m3u"]
        case .sega32x: return ["32x"]
        case .pcengine: return ["pce", "sgx"]
        case .pcenginecd: return ["chd", "cue", "ccd", "m3u"]
        }
    }

    /// Jeux sur cartouche : un fichier ROM, pas de .cue/.bin ni de conversion CHD
    var isCartridge: Bool {
        [.snes, .nes, .megadrive, .sega32x, .mastersystem, .gamegear, .pcengine, .gba, .gbc, .gb, .n64, .nds].contains(self)
    }

    /// Jeux d'arcade (FBNeo) : l'archive EST le jeu, on la garde telle quelle
    var isArcade: Bool { [.neogeo, .cps1, .cps2, .cps3, .arcade].contains(self) }
    /// Archive = jeu (romset) : FBNeo et Naomi/Atomiswave (Flycast) la lisent telle quelle
    var keepsArchives: Bool { isArcade || self == .naomi }

    /// Images de disque convertibles en .chd par le moteur de MAME
    var chdConvertible: Set<String> {
        switch self {
        case .dreamcast: return ["cue", "gdi", "iso", "cdi"]
        case .ps1: return ["cue", "iso"]
        // PS2 : .iso de DVD → CHD « DVD », .cue de CD → CHD « CD » (lus par ARMSX2)
        case .ps2: return ["iso", "cue"]
        // Mega-CD, PC Engine CD : .cue/.bin de CD → CHD « CD », lus par Genesis Plus GX et Beetle PCE
        case .segacd, .pcenginecd: return ["cue"]
        // PSP : ISO brut et CSO (déjà compressé, mais en Deflate bloc par bloc) → CHD « DVD », lu par PPSSPP
        case .psp: return ["iso", "cso"]
        default: return []
        }
    }

    /// Format compressé sans perte proposé pour gagner de la place : CHD (moteur de MAME) pour les CD et GD-ROM,
    /// RVZ (format de Dolphin) pour les disques GameCube et Wii, que Dolphin lit directement
    var compressedFormat: CompressedFormat? {
        switch self {
        case .dreamcast, .ps1, .ps2, .psp, .segacd, .pcenginecd: return .chd
        case .gamecube, .wii: return GCKit.isEmbedded ? .rvz : nil
        default: return nil
        }
    }

    /// Fichiers convertibles dans ce format compressé
    var compressible: Set<String> {
        switch compressedFormat {
        case .chd?: return chdConvertible
        case .rvz?: return self == .wii ? ["iso", "wbfs", "gcz", "ciso", "wia"] : ["iso", "gcm", "gcz", "ciso", "wia"]
        case nil: return []
        }
    }

    /// Dossier « système » passé au cœur (BIOS)
    var systemDir: URL { self == .dreamcast || self == .naomi ? Storage.system : Storage.bios }

    /// Dossier de la base libretro-thumbnails
    var thumbnailSystem: String {
        switch self {
        case .dreamcast: return "Sega_-_Dreamcast"
        case .ps1: return "Sony_-_PlayStation"
        case .ps2: return "Sony_-_PlayStation_2"
        case .gamecube: return "Nintendo_-_GameCube"
        case .wii: return "Nintendo_-_Wii"
        case .snes: return "Nintendo_-_Super_Nintendo_Entertainment_System"
        case .megadrive: return "Sega_-_Mega_Drive_-_Genesis"
        case .mastersystem: return "Sega_-_Master_System_-_Mark_III"
        case .gamegear: return "Sega_-_Game_Gear"
        case .gba: return "Nintendo_-_Game_Boy_Advance"
        case .gbc: return "Nintendo_-_Game_Boy_Color"
        case .gb: return "Nintendo_-_Game_Boy"
        case .neogeo, .cps1, .cps2, .cps3, .arcade: return "FBNeo_-_Arcade_Games"
        case .naomi: return "Sega_-_Naomi"
        case .n64: return "Nintendo_-_Nintendo_64"
        case .psp: return "Sony_-_PlayStation_Portable"
        case .nds: return "Nintendo_-_Nintendo_DS"
        case .nes: return "Nintendo_-_Nintendo_Entertainment_System"
        case .segacd: return "Sega_-_Mega-CD_-_Sega_CD"
        case .sega32x: return "Sega_-_32X"
        case .pcengine: return "NEC_-_PC_Engine_-_TurboGrafx_16"
        case .pcenginecd: return "NEC_-_PC_Engine_CD_-_TurboGrafx-CD"
        }
    }

    /// BIOS attendus par la console (texte du panneau BIOS)
    var biosHint: String {
        switch self {
        case .dreamcast: return "dc_boot.bin (facultatif)"
        case .ps1: return core == .beetlePSX ? "scph5501.bin… (obligatoire avec Beetle)" : "scph5501.bin… (facultatif)"
        case .gba: return "gba_bios.bin (facultatif)"
        case .neogeo: return "neogeo.zip (obligatoire)"
        case .naomi: return "naomi.zip, awbios.zip (obligatoires)"
        case .segacd: return core == .picodrive ? "bios_CD_U.bin, bios_CD_E.bin, bios_CD_J.bin (un au moins, obligatoire)"
                                                : "bios_CD_U.bin, bios_CD_E.bin, bios_CD_J.bin (selon la région du jeu, obligatoire)"
        case .pcenginecd: return "syscard3.pce (obligatoire)"
        case .nds: return "bios7.bin, bios9.bin, firmware.bin (conseillés)"
        case .psp: return "aucun (polices et ressources de PPSSPP intégrées)"
        case .gamecube: return "iplusa.bin, iplpal.bin, ipl.bin (facultatif : intro et logo GameCube)"
        case .ps2:
            guard core == .armsx2 else { return "aucun (BIOS intégré de Play!)" }
            return core?.isExternal == true ? "BIOS PS2 à ajouter dans l'app ARMSX2" : "scph….bin de ta PS2 (obligatoire)"
        default: return "aucun"
        }
    }

    /// Moteur intégré hors libretro (ARMSX2 intégré, Dolphin) : écran de jeu EmbeddedEmulatorViewController
    var embeddedEngine: EmbeddedEngine? {
        switch core {
        case .armsx2? where core?.runsInPS2Kit == true: return PS2Engine.shared
        case .dolphin?: return GCEngine.forConsole(self)
        default: return nil
        }
    }

    /// Stick gauche de la manette recopié sur la croix (consoles sans stick analogique utile)
    var stickDrivesDpad: Bool { ![.dreamcast, .ps2, .n64, .gamecube, .wii, .psp].contains(self) }
}

/// Formats compressés sans perte que Rétrova sait produire
enum CompressedFormat: String {
    case chd, rvz

    var label: String { rawValue.uppercased() }
    var fileExtension: String { rawValue }
}

/// Moteurs d'émulation (cœurs libretro) intégrés à Rétrova
enum EmulatorCore: String, CaseIterable, Identifiable {
    case flycast, beetlePSX, pcsxRearmed, play, armsx2, dolphin, snes9x, genesisPlusGX, mgba, fbneo
    case fceumm, beetlePCE, picodrive, mupen64, ppsspp, melonds

    var id: String { rawValue }

    var framework: String {
        switch self {
        case .flycast: return "Flycast"
        case .beetlePSX: return "BeetlePSXHW"
        case .pcsxRearmed: return "PCSXReARMed"
        case .play: return "Play"
        case .armsx2: return "ARMSX2"
        case .dolphin: return GCKit.frameworkName
        case .snes9x: return "Snes9x"
        case .genesisPlusGX: return "GenesisPlusGX"
        case .mgba: return "mGBA"
        case .fbneo: return "FBNeo"
        case .fceumm: return "FCEUmm"
        case .beetlePCE: return "BeetlePCEFast"
        case .picodrive: return "PicoDrive"
        case .mupen64: return "Mupen64Plus"
        case .ppsspp: return "PPSSPP"
        case .melonds: return "melonDS"
        }
    }

    var displayName: String {
        switch self {
        case .flycast: return "Flycast"
        case .beetlePSX: return "Beetle PSX HW"
        case .pcsxRearmed: return "PCSX ReARMed"
        case .play: return "Play!"
        case .armsx2: return "ARMSX2"
        case .dolphin: return "Dolphin"
        case .snes9x: return "Snes9x"
        case .genesisPlusGX: return "Genesis Plus GX"
        case .mgba: return "mGBA"
        case .fbneo: return "FinalBurn Neo"
        case .fceumm: return "FCEUmm"
        case .beetlePCE: return "Beetle PCE Fast"
        case .picodrive: return "PicoDrive"
        case .mupen64: return "Mupen64Plus-Next"
        case .ppsspp: return "PPSSPP"
        case .melonds: return "melonDS"
        }
    }

    var summary: String {
        switch self {
        case .beetlePSX: return "Le plus fidèle (Mednafen), rendu 3D en haute définition. Demande un vrai BIOS."
        case .pcsxRearmed: return "Léger et rapide, BIOS de remplacement intégré, un peu moins fidèle."
        case .armsx2:
            return isExternal
                ? "PCSX2 pour iPhone, de loin le plus fidèle et le plus rapide. Les jeux s'ouvrent dans l'app ARMSX2, installée à côté de Rétrova, qui demande un BIOS PS2 et le JIT."
                : "PCSX2 pour iPhone, de loin le plus fidèle et le plus rapide, intégré à Rétrova. Demande un BIOS PS2 et le JIT."
        case .play: return "Intégré à Rétrova, sans BIOS, mais lent et peu compatible."
        case .genesisPlusGX: return "Le plus fidèle pour les consoles Sega 8 et 16 bits et le Mega-CD."
        case .picodrive: return "Rapide, seul à faire tourner le 32X ; lit aussi le Mega-CD."
        case .mupen64: return "Mupen64Plus-Next avec le rendu GLideN64 en OpenGL ES 3, définition réglable."
        case .ppsspp: return "PPSSPP, la référence PSP, rendu OpenGL ES 3 en haute définition."
        case .melonds: return "melonDS, émulateur DS fidèle ; l'écran tactile se pilote au doigt sur l'écran du bas."
        case .dolphin: return "Dolphin pour iPhone (DolphiniOS), la référence GameCube et Wii, intégré à Rétrova. Sans BIOS ; demande le JIT."
        default: return ""
        }
    }

    /// Où ARMSX2 peut tourner : intégré (moteur inclus dans cette version) et/ou app installée à côté
    enum ARMSX2Host: String { case integrated, app }

    static var armsx2Hosts: [ARMSX2Host] {
        (PS2Kit.isEmbedded ? [.integrated] : []) + (ExternalEmulators.armsx2Installed ? [.app] : [])
    }

    /// Choix du joueur (Réglages › PlayStation 2), sinon intégré quand c'est possible
    static var armsx2Host: ARMSX2Host? {
        let hosts = armsx2Hosts
        if let raw = UserDefaults.standard.string(forKey: SettingKey.armsx2Host),
           let chosen = ARMSX2Host(rawValue: raw), hosts.contains(chosen) { return chosen }
        return hosts.first
    }

    /// Émulateur indépendant : Rétrova lui confie le jeu (comme ES-DE avec un émulateur « standalone »)
    var isExternal: Bool { self == .armsx2 && Self.armsx2Host == .app }

    /// Tourne dans Rétrova avec le moteur PS2 intégré (ARMSX2iOS.framework), pas en cœur libretro
    var runsInPS2Kit: Bool { self == .armsx2 && Self.armsx2Host == .integrated }

    var isInstalled: Bool {
        if self == .armsx2 { return !Self.armsx2Hosts.isEmpty }
        guard let dir = Bundle.main.privateFrameworksPath else { return true }
        return FileManager.default.fileExists(atPath: "\(dir)/\(framework).framework/\(framework)")
    }
}
