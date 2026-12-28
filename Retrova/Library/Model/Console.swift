import Foundation

/// Consoles prises en charge et moteurs (cœurs libretro) qui les font tourner.
/// Une console est décrite ici une seule fois ; son identité visuelle est dans DesignSystem/ConsoleTheme.swift.
enum Console: String, CaseIterable, Identifiable, Codable {
    // Ordre d'affichage dans le sélecteur
    case dreamcast, ps1, ps2, ps3, psp, psvita, xbox, xbox360, gamecube, wii, n64, nds, snes, sfc, nes, famicom, fds
    case megadrive, genesis, segacd, megacd, sega32x, mastersystem, gamegear
    case pcengine, tg16, supergrafx, pcenginecd, tgcd, gba, gbc, gb, ngp, ngpc
    case neogeo, cps1, cps2, cps3, naomi, atomiswave, arcade

    var id: String { rawValue }

    /// Machine émulée : les consoles sœurs (Famicom et NES, Genesis et Mega Drive, TurboGrafx et PC Engine…)
    /// sont des systèmes séparés dans la bibliothèque, comme dans ES-DE, mais tournent sur le même matériel :
    /// moteurs, contrôles, formats et réglages techniques suivent celui-ci.
    var hardware: Console {
        switch self {
        case .famicom, .fds: return .nes
        case .sfc: return .snes
        case .genesis: return .megadrive
        case .megacd: return .segacd
        case .tg16, .supergrafx: return .pcengine
        case .tgcd: return .pcenginecd
        case .atomiswave: return .naomi
        default: return self
        }
    }

    var name: String {
        switch self {
        case .dreamcast: return "Dreamcast"
        case .ps1: return "PlayStation"
        case .ps2: return "PlayStation 2"
        case .ps3: return "PlayStation 3"
        case .psvita: return "PlayStation Vita"
        case .xbox: return "Xbox"
        case .xbox360: return "Xbox 360"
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
        case .ngp: return "Neo Geo Pocket"
        case .ngpc: return "Neo Geo Pocket Color"
        case .cps1: return "CPS-1"
        case .cps2: return "CPS-2"
        case .cps3: return "CPS-3"
        case .naomi: return "Naomi"
        case .atomiswave: return "Atomiswave"
        case .arcade: return "Arcade"
        case .n64: return "Nintendo 64"
        case .psp: return "PSP"
        case .nds: return "Nintendo DS"
        case .nes: return "NES"
        case .segacd: return "Sega CD"
        case .megacd: return "Mega-CD"
        case .sega32x: return "32X"
        case .pcengine: return "PC Engine"
        case .pcenginecd: return "PC Engine CD"
        case .famicom: return "Famicom"
        case .fds: return "Famicom Disk System"
        case .sfc: return "Super Famicom"
        case .genesis: return "Genesis"
        case .tg16: return "TurboGrafx-16"
        case .supergrafx: return "SuperGrafx"
        case .tgcd: return "TurboGrafx-CD"
        }
    }

    /// Console jouable : au moins un de ses moteurs est intégré à cette version de l'app
    var available: Bool { !installedCores.isEmpty }

    /// Consoles qui ont besoin du JIT (StikDebug) sur iOS
    /// (Avec l'app ARMSX2 à côté, c'est elle qui demande le JIT, pas Rétrova.)
    var needsJIT: Bool {
        [.dreamcast, .naomi, .gamecube, .wii, .ps3, .psvita, .xbox, .xbox360].contains(hardware) || (self == .ps2 && core?.isExternal != true)
    }

    /// Moteurs capables de faire tourner la console, le conseillé en premier
    var cores: [EmulatorCore] {
        switch hardware {
        case .dreamcast, .naomi: return [.flycast]
        case .ps1: return [.beetlePSX, .pcsxRearmed]
        case .ps2: return [.armsx2, .play]
        case .ps3: return [.armsx3]
        case .psvita: return [.vita3k]
        case .xbox: return [.xemu]
        case .xbox360: return [.xenios]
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
        case .ngp, .ngpc: return [.race, .beetleNGP]
        default: return []   // consoles sœurs : moteurs de leur machine (voir hardware)
        }
    }

    var installedCores: [EmulatorCore] { cores.filter(\.isInstalled) }

    static func coreKey(_ console: Console) -> String { "retrova.core.\(console.rawValue)" }

    /// Moteur imposé par ES-DE (« émulateurs alternatifs », par console ou par jeu) pour la partie en cours.
    /// Posé au lancement depuis ES-DE, retiré à la fin de la partie ; les réglages de Rétrova ne changent pas.
    static var launchOverride: (hardware: Console, core: EmulatorCore)?

    /// Moteur choisi (Réglages › console › Moteur), sinon le conseillé
    var core: EmulatorCore? {
        let installed = installedCores
        if let override = Self.launchOverride, override.hardware == hardware, installed.contains(override.core) {
            return override.core
        }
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
        case .tgcd: return "tg-cd"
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
        case .naomi: return ["naomi", "naomi2", "naomigd", "seganaomi"]
        case .atomiswave: return ["atomiswave", "awave", "sammyatomiswave"]
        case .ps1: return ["psx", "ps1", "playstation", "playstation1", "sonyplaystation"]
        case .ps2: return ["ps2", "playstation2", "sonyplaystation2"]
        case .ps3: return ["ps3", "playstation3", "sonyplaystation3"]
        case .psvita: return ["psvita", "vita", "playstationvita", "sonyplaystationvita", "psv"]
        case .xbox: return ["xbox", "xbox1", "xboxog", "xboxoriginal", "originalxbox", "microsoftxbox"]
        case .xbox360: return ["xbox360", "x360", "microsoftxbox360"]
        case .gamecube: return ["gc", "gamecube", "ngc", "nintendogamecube", "gcn"]
        case .wii: return ["wii", "nintendowii"]
        case .snes: return ["snes", "supernintendo", "snesna"]
        case .sfc: return ["sfc", "superfamicom", "superfami", "nintendosuperfamicom"]
        case .megadrive: return ["megadrive", "md", "segamegadrive"]
        case .genesis: return ["genesis", "segagenesis"]
        case .mastersystem: return ["mastersystem", "sms", "segamastersystem", "markiii"]
        case .gamegear: return ["gamegear", "gg", "segagamegear"]
        case .gba: return ["gba", "gameboyadvance", "nintendogameboyadvance"]
        case .gbc: return ["gbc", "gameboycolor", "nintendogameboycolor"]
        case .gb: return ["gb", "gameboy", "nintendogameboy"]
        case .ngp: return ["ngp", "neogeopocket", "snkneogeopocket"]
        case .ngpc: return ["ngpc", "neogeopocketcolor", "snkneogeopocketcolor"]
        case .neogeo: return ["neogeo", "snkneogeo", "mvs", "aes"]
        case .cps1: return ["cps1", "cps"]
        case .cps2: return ["cps2"]
        case .cps3: return ["cps3"]
        case .arcade: return ["arcade", "fbneo", "fba", "fbalpha", "finalburnneo"]
        case .n64: return ["n64", "nintendo64"]
        case .psp: return ["psp", "playstationportable", "sonypsp", "sonyplaystationportable"]
        case .nds: return ["nds", "ds", "nintendods"]
        case .nes: return ["nes", "nintendoentertainmentsystem"]
        case .famicom: return ["famicom", "fc", "nintendofamicom", "familycomputer"]
        case .fds: return ["fds", "famicomdisksystem", "familycomputerdisksystem"]
        case .segacd: return ["segacd", "scd"]
        case .megacd: return ["megacd", "segamegacd", "mcd", "megacdjp"]
        case .sega32x: return ["sega32x", "32x", "megadrive32x", "genesis32x"]
        case .pcengine: return ["pcengine", "pce", "necpcengine"]
        case .tg16: return ["tg16", "turbografx16", "turbografx"]
        case .supergrafx: return ["supergrafx", "sgx", "necsupergrafx"]
        case .pcenginecd: return ["pcenginecd", "pcecd", "necpcenginecd"]
        case .tgcd: return ["tgcd", "turbografxcd", "turbografx16cd"]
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
        // PS3 : ISO déchiffrée (ou son CHD), jeu PSN (.pkg, avec son .rap à côté) ; un dossier contenant PS3_GAME compte aussi
        // comme un jeu (voir isGameFolder)
        case .ps3: return ["chd", "iso", "pkg"]
        // PS Vita : jeu déchiffré en archive (.vpk, .zip) ou jeu PSN (.pkg, avec sa licence .zrif à côté)
        case .psvita: return ["vpk", "zip", "pkg"]
        // Première Xbox : image de disque, complète ou « XISO » (le moteur trouve lui-même la partie jeu)
        case .xbox: return ["iso", "xiso"]
        // Xbox 360 : image de disque, sa version compressée, ou programme seul ; un dossier compte aussi (voir isGameFolder)
        case .xbox360: return ["iso", "zar", "xex"]
        case .gamecube: return ["rvz", "iso", "gcm", "gcz", "ciso", "wia", "dol", "elf"]
        case .wii: return ["rvz", "iso", "wbfs", "gcz", "ciso", "wia", "wad", "dol", "elf"]
        case .snes, .sfc: return ["sfc", "smc", "fig", "swc", "bs"]
        case .megadrive, .genesis: return ["md", "gen", "smd", "bin", "68k"]
        case .mastersystem: return ["sms", "sg"]
        case .gamegear: return ["gg"]
        case .gba: return ["gba"]
        case .gbc: return ["gbc"]
        case .gb: return ["gb", "sgb"]
        case .ngp, .ngpc: return ["ngp", "ngc", "ngpc", "npc"]
        case .neogeo, .cps1, .cps2, .cps3, .arcade: return ["zip", "7z"]
        case .naomi, .atomiswave: return ["zip", "7z", "lst", "dat"]
        case .n64: return ["n64", "z64", "v64"]
        case .psp: return ["iso", "cso", "pbp", "chd", "elf"]
        case .nds: return ["nds", "dsi"]
        case .nes, .famicom: return ["nes", "fds", "unf", "unif"]
        case .fds: return ["fds"]
        case .segacd, .megacd: return ["chd", "cue", "iso", "m3u"]
        case .sega32x: return ["32x"]
        case .pcengine, .tg16: return ["pce", "sgx"]
        case .supergrafx: return ["sgx", "pce"]
        case .pcenginecd, .tgcd: return ["chd", "cue", "ccd", "m3u"]
        }
    }

    /// Dossier qui est un jeu à lui seul : disque PS3 copié tel quel (il contient PS3_GAME), jeu PS Vita déchiffré
    /// (sce_sys/param.sfo), jeu Xbox 360 extrait (default.xex) ou paquet GOD / Arcade
    func isGameFolder(_ url: URL) -> Bool {
        let fm = FileManager.default
        func has(_ path: String) -> Bool { fm.fileExists(atPath: url.appendingPathComponent(path).path) }
        switch self {
        case .ps3: return has("PS3_GAME")
        case .psvita: return has("sce_sys/param.sfo")
        case .xbox360:
            let children = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
            if children.contains(where: { $0.lowercased() == "default.xex" }) { return true }
            // GOD / Arcade : « 4D5307E6/00007000/… » (numéro du jeu, puis type de contenu)
            func isTitle(_ names: [String]) -> Bool { names.contains { Self.xbox360GameKinds.contains($0.uppercased()) } }
            if isTitle(children) { return true }
            return children.contains { name in
                name.count == 8 && name.allSatisfy(\.isHexDigit)
                    && isTitle((try? fm.contentsOfDirectory(atPath: url.appendingPathComponent(name).path)) ?? [])
            }
        default: return false
        }
    }
    /// Types de contenu Xbox 360 qui sont des jeux : disque installé (GOD) et Xbox Live Arcade
    private static let xbox360GameKinds: Set<String> = ["00007000", "000D0000"]

    /// Un jeu de cette console peut être un dossier entier
    var hasFolderGames: Bool { [.ps3, .psvita, .xbox360].contains(self) }

    /// Jeux sur cartouche : un fichier ROM, pas de .cue/.bin ni de conversion CHD
    var isCartridge: Bool {
        [.snes, .nes, .megadrive, .sega32x, .mastersystem, .gamegear, .pcengine, .gba, .gbc, .gb, .ngp, .ngpc, .n64, .nds].contains(hardware)
    }

    /// Jeux d'arcade (FBNeo) : l'archive EST le jeu, on la garde telle quelle
    var isArcade: Bool { [.neogeo, .cps1, .cps2, .cps3, .arcade].contains(self) }
    /// Archive = jeu d'arcade, au nom de « romset » : FBNeo et Naomi/Atomiswave (Flycast)
    var usesRomsets: Bool { isArcade || hardware == .naomi }
    /// Archive que le moteur lit telle quelle : jamais extraite (romsets, jeux PS Vita en .zip)
    var keepsArchives: Bool { usesRomsets || self == .psvita }

    /// Images de disque convertibles en .chd par le moteur de MAME
    var chdConvertible: Set<String> {
        switch hardware {
        case .dreamcast: return ["cue", "gdi", "iso", "cdi"]
        case .ps1: return ["cue", "iso"]
        // PS2 : .iso de DVD → CHD « DVD », .cue de CD → CHD « CD » (lus par ARMSX2)
        case .ps2: return ["iso", "cue"]
        // Mega-CD, PC Engine CD : .cue/.bin de CD → CHD « CD », lus par Genesis Plus GX et Beetle PCE
        case .segacd, .pcenginecd: return ["cue"]
        // PSP : ISO brut et CSO (déjà compressé, mais en Deflate bloc par bloc) → CHD « DVD », lu par PPSSPP
        case .psp: return ["iso", "cso"]
        // PS3 : ISO → CHD « DVD », lu par ARMSX3. Un dossier PS3_GAME ne se convertit pas
        case .ps3: return ["iso"]
        default: return []
        }
    }

    /// Format compressé sans perte proposé pour gagner de la place : CHD (moteur de MAME) pour les CD et GD-ROM,
    /// RVZ (format de Dolphin) pour les disques GameCube et Wii, que Dolphin lit directement
    var compressedFormat: CompressedFormat? {
        switch hardware {
        case .dreamcast, .ps1, .ps2, .psp, .segacd, .pcenginecd: return .chd
        case .ps3: return PS3Kit.isEmbedded ? .chd : nil
        case .gamecube, .wii: return GCKit.isEmbedded ? .rvz : nil
        case .xbox360: return X360Kit.isEmbedded ? .zar : nil
        default: return nil
        }
    }

    /// Fichiers convertibles dans ce format compressé
    var compressible: Set<String> {
        switch compressedFormat {
        case .chd?: return chdConvertible
        case .rvz?: return self == .wii ? ["iso", "wbfs", "gcz", "ciso", "wia"] : ["iso", "gcm", "gcz", "ciso", "wia"]
        case .zar?: return ["iso"]
        case nil: return []
        }
    }

    /// Dossier « système » passé au cœur (BIOS)
    var systemDir: URL { hardware == .dreamcast || hardware == .naomi ? Storage.system : Storage.bios }

    /// Dossier de la base libretro-thumbnails
    var thumbnailSystem: String {
        switch self {
        case .dreamcast: return "Sega_-_Dreamcast"
        case .ps1: return "Sony_-_PlayStation"
        case .ps2: return "Sony_-_PlayStation_2"
        case .ps3: return "Sony_-_PlayStation_3"
        case .psvita: return "Sony_-_PlayStation_Vita"
        case .xbox: return "Microsoft_-_Xbox"
        case .xbox360: return "Microsoft_-_Xbox_360"
        case .gamecube: return "Nintendo_-_GameCube"
        case .wii: return "Nintendo_-_Wii"
        case .snes, .sfc: return "Nintendo_-_Super_Nintendo_Entertainment_System"
        case .megadrive, .genesis: return "Sega_-_Mega_Drive_-_Genesis"
        case .mastersystem: return "Sega_-_Master_System_-_Mark_III"
        case .gamegear: return "Sega_-_Game_Gear"
        case .gba: return "Nintendo_-_Game_Boy_Advance"
        case .gbc: return "Nintendo_-_Game_Boy_Color"
        case .gb: return "Nintendo_-_Game_Boy"
        case .ngp: return "SNK_-_Neo_Geo_Pocket"
        case .ngpc: return "SNK_-_Neo_Geo_Pocket_Color"
        case .neogeo, .cps1, .cps2, .cps3, .arcade: return "FBNeo_-_Arcade_Games"
        case .naomi: return "Sega_-_Naomi"
        case .atomiswave: return "Sammy_-_Atomiswave"
        case .n64: return "Nintendo_-_Nintendo_64"
        case .psp: return "Sony_-_PlayStation_Portable"
        case .nds: return "Nintendo_-_Nintendo_DS"
        case .nes, .famicom: return "Nintendo_-_Nintendo_Entertainment_System"
        case .fds: return "Nintendo_-_Family_Computer_Disk_System"
        case .segacd, .megacd: return "Sega_-_Mega-CD_-_Sega_CD"
        case .sega32x: return "Sega_-_32X"
        case .pcengine, .tg16: return "NEC_-_PC_Engine_-_TurboGrafx_16"
        case .supergrafx: return "NEC_-_PC_Engine_SuperGrafx"
        case .pcenginecd, .tgcd: return "NEC_-_PC_Engine_CD_-_TurboGrafx-CD"
        }
    }

    /// BIOS attendus par la console (texte du panneau BIOS)
    var biosHint: String {
        switch self {
        case .dreamcast: return "dc_boot.bin (facultatif)"
        case .ps1: return core == .beetlePSX ? "scph5501.bin… (obligatoire avec Beetle)" : "scph5501.bin… (facultatif)"
        case .gba: return "gba_bios.bin (facultatif)"
        case .ngp, .ngpc: return "aucun (les deux moteurs ont un BIOS de remplacement intégré, pas de vrai BIOS ni de logo de démarrage)"
        case .neogeo: return "neogeo.zip (obligatoire)"
        case .naomi: return "naomi.zip (naomi2.zip, naomigd.zip selon les jeux) (obligatoire)"
        case .atomiswave: return "awbios.zip (obligatoire)"
        case .fds: return "disksys.rom (obligatoire)"
        case .segacd, .megacd: return core == .picodrive ? "bios_CD_U.bin, bios_CD_E.bin, bios_CD_J.bin (un au moins, obligatoire)"
                                                : "bios_CD_U.bin, bios_CD_E.bin, bios_CD_J.bin (selon la région du jeu, obligatoire)"
        case .pcenginecd, .tgcd: return "syscard3.pce (obligatoire)"
        case .nds: return "bios7.bin, bios9.bin, firmware.bin (conseillés)"
        case .psp: return "aucun (polices et ressources de PPSSPP intégrées)"
        case .gamecube: return "iplusa.bin, iplpal.bin, ipl.bin (facultatif : intro et logo GameCube)"
        case .ps2:
            guard core == .armsx2 else { return "aucun (BIOS intégré de Play!)" }
            return core?.isExternal == true ? "BIOS PS2 à ajouter dans l'app ARMSX2" : "scph….bin de ta PS2 (obligatoire)"
        case .ps3: return "PS3UPDAT.PUP, le logiciel système gratuit de Sony (obligatoire)"
        case .xbox: return "mcpx_1.0.bin (512 octets) et un BIOS Xbox modifié (256 Ko à 1 Mo), tous deux obligatoires"
        case .psvita: return "PSVUPDAT.PUP, le logiciel système gratuit de Sony (obligatoire), et PSP2UPDAT.PUP, ses polices (conseillé)"
        default: return "aucun"
        }
    }

    /// Moteur intégré hors libretro (ARMSX2 intégré, ARMSX3, Dolphin) : écran de jeu EmbeddedEmulatorViewController
    var embeddedEngine: EmbeddedEngine? {
        switch core {
        case .armsx2? where core?.runsInPS2Kit == true: return PS2Engine.shared
        case .armsx3?: return PS3Engine.shared
        case .vita3k?: return VitaEngine.shared
        case .xemu?: return XboxEngine.shared
        case .xenios?: return X360Engine.shared
        case .dolphin?: return GCEngine.forConsole(self)
        default: return nil
        }
    }

    /// Stick gauche de la manette recopié sur la croix (consoles sans stick analogique utile)
    var stickDrivesDpad: Bool { ![.dreamcast, .ps2, .ps3, .n64, .gamecube, .wii, .psp, .psvita, .xbox, .xbox360].contains(hardware) }

    /// Sauvegardes d'état : le moteur Xbox 360 n'en a pas (le jeu garde ses propres sauvegardes)
    var supportsStates: Bool { self != .xbox360 }
    /// États assez sûrs pour leur confier la partie quand on relance un jeu
    var statesAreReliable: Bool { supportsStates && self != .ps3 }
    /// Avance rapide : ni la PS3 ni les Xbox n'en ont
    var supportsFastForward: Bool { ![.ps3, .xbox, .xbox360].contains(self) }
    /// Écran tactile de la console sur l'image du jeu (moteurs intégrés ; la DS a sa propre gestion)
    var hasFrontTouchscreen: Bool { self == .psvita }
}

/// Formats compressés sans perte que Rétrova sait produire
enum CompressedFormat: String {
    case chd, rvz, zar

    var label: String { rawValue.uppercased() }
    var fileExtension: String { rawValue }
}

/// Moteurs d'émulation (cœurs libretro) intégrés à Rétrova
enum EmulatorCore: String, CaseIterable, Identifiable {
    case flycast, beetlePSX, pcsxRearmed, play, armsx2, armsx3, vita3k, xemu, xenios, dolphin, snes9x, genesisPlusGX, mgba, fbneo
    case fceumm, beetlePCE, picodrive, mupen64, ppsspp, melonds, race, beetleNGP

    var id: String { rawValue }

    var framework: String {
        switch self {
        case .flycast: return "Flycast"
        case .beetlePSX: return "BeetlePSXHW"
        case .pcsxRearmed: return "PCSXReARMed"
        case .play: return "Play"
        case .armsx2: return "ARMSX2"
        case .armsx3: return PS3Kit.frameworkName
        case .vita3k: return VitaKit.frameworkName
        case .xemu: return XboxKit.frameworkName
        case .xenios: return X360Kit.frameworkName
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
        case .race: return "RACE"
        case .beetleNGP: return "BeetleNGP"
        }
    }

    var displayName: String {
        switch self {
        case .flycast: return "Flycast"
        case .beetlePSX: return "Beetle PSX HW"
        case .pcsxRearmed: return "PCSX ReARMed"
        case .play: return "Play!"
        case .armsx2: return "ARMSX2"
        case .armsx3: return "ARMSX3"
        case .vita3k: return "Vita3K"
        case .xemu: return "xemu"
        case .xenios: return "XeniOS"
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
        case .race: return "RACE"
        case .beetleNGP: return "Beetle NeoPop"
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
        case .armsx3: return "RPCS3 pour iPhone (ARMSX3), intégré à Rétrova. Encore jeune : certains jeux tournent bien, beaucoup non. Demande le logiciel système PS3 et le JIT."
        case .vita3k: return "Vita3K pour iPhone (Hinoki), intégré à Rétrova. Beaucoup de jeux tournent, pas tous. Demande le logiciel système PS Vita et le JIT."
        case .xemu: return "xemu pour iPhone (DukeX, adapté par Xenith), intégré à Rétrova. Exigeant : les jeux lourds peuvent ramer. Demande le programme de démarrage et le BIOS de la Xbox, et le JIT."
        case .xenios: return "Xenia pour iPhone (XeniOS), intégré à Rétrova. Très jeune et très exigeant : certains jeux tournent, beaucoup non. Demande le JIT, aucun BIOS."
        case .play: return "Intégré à Rétrova, sans BIOS, mais lent et peu compatible."
        case .genesisPlusGX: return "Le plus fidèle pour les consoles Sega 8 et 16 bits et le Mega-CD."
        case .picodrive: return "Rapide, seul à faire tourner le 32X ; lit aussi le Mega-CD."
        case .mupen64: return "Mupen64Plus-Next avec le rendu GLideN64 en OpenGL ES 3, définition réglable."
        case .ppsspp: return "PPSSPP, la référence PSP, rendu OpenGL ES 3 en haute définition."
        case .race: return "Léger et rapide, celui de RetroArch pour la Neo Geo Pocket et la Pocket Color. BIOS de remplacement intégré."
        case .beetleNGP: return "Beetle NeoPop (Mednafen), l'autre moteur de RetroArch pour la Neo Geo Pocket et la Pocket Color. BIOS de remplacement intégré."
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
        if self == .xenios { return X360Kit.isEmbedded }
        if self == .xemu { return XboxKit.isEmbedded }
        guard let dir = Bundle.main.privateFrameworksPath else { return true }
        return FileManager.default.fileExists(atPath: "\(dir)/\(framework).framework/\(framework)")
    }
}
