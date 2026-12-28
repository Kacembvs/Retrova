import SwiftUI

/// Réglages d'une console : moteur, image, contrôles tactiles, options du moteur, puis réglages
/// propres à la machine (rendu 3D, BIOS, région…).
struct ConsoleSettingsPage: View {
    let console: Console
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var navigator: SettingsNavigator
    @AppStorage private var filter: String
    @AppStorage private var touchStick: Bool
    @AppStorage private var coreRaw: String
    @AppStorage(SettingKey.resolution) private var dcResolution = "1280x960"
    @AppStorage(SettingKey.naomiRegion) private var naomiRegion = "Japan"
    @AppStorage(SettingKey.dcPacing) private var dcPacing = "accurate"
    @AppStorage(SettingKey.widescreen) private var widescreen = false
    @AppStorage(SettingKey.language) private var language = "French"
    @AppStorage(SettingKey.useBIOS) private var useBIOS = true
    @AppStorage(SettingKey.textureFiltering) private var textureFiltering = "0"
    @AppStorage(SettingKey.ps1BootLogo) private var ps1BootLogo = true
    @AppStorage(SettingKey.ps1HD) private var ps1HD = true
    @AppStorage(SettingKey.ps2Resolution) private var ps2Resolution = "1x"
    @AppStorage(SettingKey.beetleResolution) private var beetleResolution = "2x"
    @AppStorage(SettingKey.pgxp) private var pgxp = true
    @AppStorage(SettingKey.armsx2Host) private var armsx2Host = EmulatorCore.armsx2Host?.rawValue ?? ""
    @AppStorage(SettingKey.ps2BIOS) private var ps2BIOS = ""
    @AppStorage private var bootSequence: Bool
    @AppStorage private var launchMode: String
    @AppStorage private var gunTouch: Bool
    /// Les réglages des moteurs intégrés sont lus dans UserDefaults : ce compteur redessine la page quand l'un change
    @State private var engineRevision = 0

    init(console: Console) {
        self.console = console
        _filter = AppStorage(wrappedValue: Self.defaultFilter(console), SettingKey.filter(console))
        _touchStick = AppStorage(wrappedValue: TouchLayout.defaultStick(console), SettingKey.touchStick(console))
        _coreRaw = AppStorage(wrappedValue: console.core?.rawValue ?? "", Console.coreKey(console))
        _bootSequence = AppStorage(wrappedValue: true, BootRig.settingKey(console))
        _gunTouch = AppStorage(wrappedValue: true, ArcadeCabinet.gunKey(console))
        _launchMode = AppStorage(wrappedValue: "follow", LaunchSettings.consoleKey(console))
    }

    static func defaultFilter(_ console: Console) -> String {
        [.dreamcast, .naomi, .ps1, .ps2, .ps3, .gamecube, .wii, .n64, .psp, .psvita, .xbox, .xbox360].contains(console.hardware) ? "smooth" : "sharp"
    }

    static func summary(_ console: Console) -> String {
        let value = UserDefaults.standard.string(forKey: SettingKey.filter(console)) ?? defaultFilter(console)
        let image = ["smooth": "Lissé", "sharp": "Net", "crt": "CRT"][value] ?? ""
        return [console.core?.displayName, image].compactMap { $0 }.joined(separator: " · ")
    }

    /// Définition d'origine de chaque console (ce que « native » veut dire pour elle)
    private var nativeText: String {
        switch console.hardware {
        case .dreamcast, .naomi: return "640 × 480"
        case .ps1: return "320 × 240 (jusqu'à 640 × 480)"
        case .ps2: return "640 × 448"
        case .xbox: return "640 × 480"
        case .ps3, .xbox360: return "1280 × 720"
        case .psvita: return "960 × 544"
        case .snes: return "256 × 224"
        case .megadrive: return "320 × 224"
        case .gba: return "240 × 160"
        case .neogeo, .cps1, .cps2: return "320 × 224"
        case .cps3: return "384 × 224"
        case .arcade: return "selon la borne"
        case .mastersystem: return "256 × 192"
        case .gamegear, .gbc, .gb: return "160 × 144"
        case .ngp, .ngpc: return "160 × 152"
        case .n64: return "320 × 240"
        case .gamecube, .wii: return "640 × 480 (environ)"
        case .psp: return "480 × 272"
        case .nds: return "256 × 192, deux écrans"
        case .nes: return "256 × 240"
        case .segacd: return "320 × 224"
        case .sega32x: return "320 × 224"
        case .pcengine, .pcenginecd: return "256 × 224 (jusqu'à 512)"
        default: return ""   // consoles sœurs : définition de leur machine (voir hardware)
        }
    }

    var body: some View {
        SettingsPage(title: console.name, sections: sections)
    }

    private var sections: [SettingSection] {
        var list: [SettingSection] = []
        let cores = console.installedCores
        if cores.count > 1 {
            list.append(SettingSection(id: "core", title: "Moteur d'émulation", footer: EmulatorCore(rawValue: coreRaw)?.summary, items: [
                SettingItem(id: "core", title: "Moteur", icon: "cpu",
                            kind: .choice(cores.map { SettingOption(value: $0.rawValue, label: $0.displayName) }, $coreRaw))
            ]))
        }
        // PS2 avec ARMSX2 : intégré à Rétrova ou confié à l'app ARMSX2 (ses réglages se font alors dans ARMSX2)
        if console.core == .armsx2 {
            if let host = armsx2HostSection { list.append(host) }
            if console.core?.isExternal == true { return list + [armsx2Section] }
        }
        // Moteur intégré (ARMSX2, Dolphin) : mêmes sections pour toutes les consoles qu'il fait tourner
        if let engine = EngineSettings.forConsole(console) {
            list += engineSections(engine)
            if console == .ps2 { list.append(armsx2IntegratedSection) }
            if console == .ps3 { list.insert(ps3Section, at: 0) }
            if console == .psvita { list.insert(vitaSection, at: 0) }
            if console == .xbox { list.insert(xboxSection, at: 0) }
            if console == .xbox360 { list.insert(x360Section, at: 0) }
            return list
        }
        list.append(SettingSection(id: "image", title: "Image",
                                   footer: "CRT : lignes de balayage, masque de phosphores et légère courbure, comme sur une télé d'époque. Définition d'origine de la \(console.name) : \(nativeText).",
                                   items: [
            renderItem
        ]))
        list.append(SettingSection(id: "launch", title: "Écran de lancement",
                                   footer: "Carte qui s'affiche pendant le chargement d'un jeu de la \(console.name). « Réglage général » suit Réglages › Écran de lancement.",
                                   items: [
            SettingItem(id: "launchMode", title: "Écran de lancement", icon: "play.rectangle",
                        kind: .choice([SettingOption(value: "follow", label: "Réglage général"),
                                       SettingOption(value: "on", label: "Toujours"),
                                       SettingOption(value: "off", label: "Jamais")], $launchMode))
        ]))
        list.append(SettingSection(id: "touch", title: "Contrôles tactiles", items: [
            SettingItem(id: "stick", title: "Joystick à la place de la croix",
                        subtitle: "Sur l'écran tactile, déplace-toi avec un joystick", icon: "gamecontroller", kind: .toggle($touchStick))
        ] + (ArcadeCabinet.canHaveGun(console) ? [
            SettingItem(id: "gun", title: "Pistolet au doigt",
                        subtitle: "Jeux de tir : touche l'image pour viser et tirer", icon: "scope", kind: .toggle($gunTouch))
        ] : [])))
        list += machineSections
        if let core = console.core {
            list.append(SettingSection(id: "options", footer: "Tout ce que Rétrova règle pour toi y est indiqué, et tu peux le changer.", items: [
                SettingItem(id: "coreOptions", title: "Toutes les options de \(core.displayName)", icon: "slider.horizontal.3",
                            kind: .link(.coreOptions(core)))
            ]))
        }
        list.append(resetSection)
        return list
    }

    // MARK: Retour aux réglages d'origine

    /// Consoles qui partagent le moteur (et donc son rendu et ses options) avec celle-ci
    private var sharingConsoles: [Console] {
        Console.allCases.filter { $0 != console && $0.available && $0.coreName == console.coreName }
    }

    /// Même bouton pour toutes les consoles : tout ce que montre cette page revient à son état de départ
    private var resetSection: SettingSection {
        let shared = sharingConsoles.map(\.name)
        let footer = shared.isEmpty ? nil
            : "Le rendu et les options de \(console.core?.displayName ?? "ce moteur") sont communs avec : \(shared.joined(separator: ", ")). Ils reviennent aussi à leur état d'origine."
        return SettingSection(id: "reset", title: "Réinitialisation", footer: footer, items: [
            SettingItem(id: "consoleReset", title: "Rétablir les réglages d'origine de la \(console.name)",
                        subtitle: "Moteur, image, contrôles tactiles, rendu 3D et toutes les options du moteur",
                        icon: "arrow.counterclockwise", kind: .destructive { resetConsoleSettings() })
        ])
    }

    private func resetConsoleSettings() {
        filter = Self.defaultFilter(console)
        touchStick = TouchLayout.defaultStick(console)
        gunTouch = true
        bootSequence = true
        launchMode = "follow"
        // Moteur conseillé, puis rendu et options de chaque moteur installé pour cette console
        if let recommended = console.installedCores.first { coreRaw = recommended.rawValue }
        for core in console.installedCores {
            UserDefaults.standard.removeObject(forKey: "retrova.filter.\(core.framework)")
            CoreOptionsStore.resetAll(core: core)
        }
        switch console {
        case .dreamcast, .naomi:
            dcResolution = "1280x960"; dcPacing = "accurate"; widescreen = false; language = "French"
            textureFiltering = "0"
            if console == .dreamcast { useBIOS = true } else { naomiRegion = "Japan" }
        case .ps1:
            ps1BootLogo = true; ps1HD = true; beetleResolution = "2x"; pgxp = true
        case .ps2:
            ps2Resolution = "1x"
        default:
            break
        }
        engineRevision += 1
    }

    // MARK: Réglages propres à la machine

    private var machineSections: [SettingSection] {
        // Famicom Disk System et Atomiswave : leur propre BIOS ; sinon, réglages de la machine
        if console == .fds {
            return [SettingSection(id: "bios", title: "BIOS", footer: "disksys.rom, le BIOS du lecteur de disquettes, est nécessaire pour lancer les jeux.",
                                   items: [biosItem(found: Storage.biosFiles(for: .fds), required: true)])]
        }
        switch console.hardware {
        case .dreamcast:
            return [flycastSection, SettingSection(id: "bios", title: "BIOS", items: [
                biosItem(found: library.hasBIOS ? ["dc_boot.bin"] : []),
                SettingItem(id: "useBIOS", title: "Démarrer avec mon BIOS", subtitle: "Animation et logo Dreamcast au lancement",
                            icon: "play.rectangle", enabled: library.hasBIOS, kind: .toggle($useBIOS))
            ])]
        case .naomi:
            return [flycastSection, SettingSection(id: "bios", title: "BIOS",
                                                   footer: "« ERROR 01 – This game is not acceptable by main board » : la région de la borne ne convient pas au jeu. Le Japon accepte presque tous les jeux Naomi et Atomiswave.",
                                                   items: [
                biosItem(found: Storage.biosFiles(for: console), required: true),
                SettingItem(id: "region", title: "Région de la borne", icon: "globe", kind: .choice([
                    SettingOption(value: "Japan", label: "Japon (conseillé)"),
                    SettingOption(value: "USA", label: "USA"),
                    SettingOption(value: "Europe", label: "Export")
                ], $naomiRegion))
            ])]
        case .ps1:
            let render: SettingSection
            if coreRaw == EmulatorCore.beetlePSX.rawValue || (coreRaw.isEmpty && console.core == .beetlePSX) {
                render = SettingSection(id: "render", title: "Rendu 3D (Beetle)", items: [
                    SettingItem(id: "beetleRes", title: "Définition", icon: "square.resize", kind: .choice([
                        SettingOption(value: "1x(native)", label: "Native (320 × 240)"),
                        SettingOption(value: "2x", label: "×2 — conseillé"),
                        SettingOption(value: "4x", label: "×4"),
                        SettingOption(value: "8x", label: "×8")
                    ], $beetleResolution)),
                    SettingItem(id: "pgxp", title: "3D stable (PGXP)", subtitle: "Supprime les tremblements des polygones typiques de la PS1",
                                icon: "cube", kind: .toggle($pgxp))
                ])
            } else {
                render = SettingSection(id: "render", title: "Rendu 3D", items: [
                    SettingItem(id: "ps1HD", title: "Haute définition (×2)", subtitle: "La 3D passe en 640 × 480 et plus",
                                icon: "square.resize", kind: .toggle($ps1HD))
                ])
            }
            return [render, SettingSection(id: "bios", title: "BIOS", items: [
                biosItem(found: library.ps1BIOS),
                SettingItem(id: "bootLogo", title: "Logo PlayStation au démarrage", subtitle: "Écran Sony puis logo PlayStation",
                            icon: "play.rectangle", enabled: !library.ps1BIOS.isEmpty, kind: .toggle($ps1BootLogo))
            ])]
        case .ps2:
            return [SettingSection(id: "render", title: "Rendu 3D",
                                   footer: "La PS2 est très exigeante : garde la définition native tant que les jeux ne tournent pas à pleine vitesse. Aucun BIOS n'est nécessaire.",
                                   items: [
                SettingItem(id: "ps2Res", title: "Définition", icon: "square.resize", kind: .choice([
                    SettingOption(value: "1x", label: "Native (640 × 448) — conseillé"),
                    SettingOption(value: "2x", label: "×2 (1280 × 896)"),
                    SettingOption(value: "4x", label: "×4 (2560 × 1792)")
                ], $ps2Resolution))
            ])]
        case .n64:
            return [SettingSection(id: "render", title: "Rendu 3D (GLideN64)",
                                   footer: "La définition multiplie celle de la N64 (320 × 240).",
                                   items: [
                coreChoice(id: "n64Res", title: "Définition", core: .mupen64, key: "mupen64plus-43screensize", fallback: "640x480", options: [
                    ("320x240", "Native (320 × 240)"), ("640x480", "×2 (640 × 480) — d'origine du moteur"),
                    ("960x720", "×3 (960 × 720)"), ("1280x960", "×4 (1280 × 960)")
                ])
            ])]
        case .psp:
            return [SettingSection(id: "render", title: "Rendu 3D",
                                   footer: "La définition multiplie celle de la PSP (480 × 272).",
                                   items: [
                coreChoice(id: "pspRes", title: "Définition", core: .ppsspp, key: "ppsspp_internal_resolution", fallback: "960x544", options: [
                    ("480x272", "Native (480 × 272)"), ("960x544", "×2 (960 × 544) — conseillé"),
                    ("1440x816", "×3 (1440 × 816)"), ("1920x1088", "×4 (1920 × 1088)")
                ])
            ])]
        case .segacd:
            return [SettingSection(id: "bios", title: "BIOS", footer: "Un BIOS par région : bios_CD_U.bin (USA), bios_CD_E.bin (Europe), bios_CD_J.bin (Japon).",
                                   items: [biosItem(found: Storage.biosFiles(for: .segacd), required: true)])]
        case .pcenginecd:
            return [SettingSection(id: "bios", title: "BIOS", footer: "syscard3.pce (System Card 3.0) fait tourner les CD-ROM² et Super CD-ROM².",
                                   items: [biosItem(found: Storage.biosFiles(for: .pcenginecd), required: true)])]
        case .nds:
            return [SettingSection(id: "bios", title: "BIOS", footer: "Sans BIOS, melonDS utilise des BIOS libres et démarre le jeu directement. Avec bios7.bin, bios9.bin et firmware.bin, la compatibilité est meilleure.",
                                   items: [biosItem(found: Storage.biosFiles(for: .nds))])]
        default:
            return []
        }
    }

    /// Option d'un moteur libretro présentée comme un réglage de Rétrova (même valeur que dans « Options du moteur »)
    private func coreChoice(id: String, title: String, core: EmulatorCore, key: String, fallback: String,
                            options: [(String, String)]) -> SettingItem {
        let binding = Binding<String>(
            get: { CoreOptionsStore.userChoices(for: core)[key] ?? fallback },
            set: { CoreOptionsStore.setChoice($0 == fallback ? nil : $0, key: key, core: core) })
        return SettingItem(id: id, title: title, icon: "square.resize",
                           kind: .choice(options.map { SettingOption(value: $0.0, label: $0.1) }, binding))
    }

    /// Intégré ou app à côté : le choix n'apparaît que si les deux sont possibles
    private var armsx2HostSection: SettingSection? {
        let hosts = EmulatorCore.armsx2Hosts
        guard hosts.count > 1 else { return nil }
        return SettingSection(id: "armsx2Host", title: "ARMSX2",
                              footer: "Intégré : le jeu tourne dans Rétrova, avec son menu pause, ses états et ses contrôles. App ARMSX2 : le jeu s'ouvre dans l'app ARMSX2 installée à côté.",
                              items: [
            SettingItem(id: "armsx2Host", title: "Ouvrir les jeux", icon: "rectangle.on.rectangle", kind: .choice(hosts.map {
                SettingOption(value: $0.rawValue, label: $0 == .integrated ? "Dans Rétrova (conseillé)" : "Dans l'app ARMSX2")
            }, $armsx2Host))
        ])
    }

    /// Réglages d'un moteur intégré : image (avec le rendu commun à toutes les consoles), vitesse, messages,
    /// et le retour aux réglages d'origine du moteur
    private func engineSections(_ engine: EngineSettings) -> [SettingSection] {
        _ = engineRevision
        func section(_ group: EngineSetting.Group, id: String, title: String, extra: [SettingItem] = []) -> SettingSection? {
            let items = engineItems(engine, group) + extra
            return items.isEmpty ? nil : SettingSection(id: id, title: title, footer: engine.footers[group], items: items)
        }
        let reset = SettingItem(id: "engineReset", title: "Rétablir les réglages d'origine de \(engine.engineName)",
                                subtitle: "Image, vitesse et messages, comme au premier lancement", icon: "arrow.counterclockwise",
                                kind: .destructive {
                                    engine.resetToDefaults()
                                    engine.resetRaw()
                                    filter = ConsoleSettingsPage.defaultFilter(console)
                                    touchStick = TouchLayout.defaultStick(console)
                                    bootSequence = true
                                    engineRevision += 1
                                })
        // Comme les moteurs libretro : tous les réglages fournis par le moteur, quand il les garde dans un fichier lisible
        let everything = engine.iniSources.isEmpty ? nil
            : SettingSection(id: "engineAll", footer: "Tout ce que \(engine.engineName) sait régler, tel qu'il le garde dans sa configuration.", items: [
                SettingItem(id: "engineOptions", title: "Toutes les options de \(engine.engineName)", icon: "slider.horizontal.3",
                            kind: .link(.engineOptions(console)))
            ])
        return [
            SettingSection(id: "engineImage", title: "Image", footer: engine.footers[.image],
                           items: (engine.hasRender ? [renderItem] : []) + engineItems(engine, .image)),
            section(.speed, id: "engineSpeed", title: "Vitesse"),
            section(.messages, id: "engineMessages", title: "Démarrage et messages", extra: bootItems + [reset]),
            everything
        ].compactMap { $0 }
    }

    /// Séquence de démarrage de la console réelle (consoles qui en ont une)
    private var bootItems: [SettingItem] {
        guard BootRig.supports(console) else { return [] }
        return [SettingItem(id: "bootSequence", title: "Séquence de démarrage",
                            subtitle: "Le disque du jeu entre dans la console, puis Power et le vrai BIOS",
                            icon: "opticaldisc", kind: .toggle($bootSequence))]
    }

    /// Rendu à l'écran : le même choix pour toutes les consoles (moteurs intégrés compris)
    private var renderItem: SettingItem {
        SettingItem(id: "render", title: "Rendu", icon: "tv", kind: .choice([
            SettingOption(value: "smooth", label: "Lissé"),
            SettingOption(value: "sharp", label: "Net (pixels francs)"),
            SettingOption(value: "crt", label: "CRT (télé cathodique)")
        ], $filter))
    }

    private func engineItems(_ engine: EngineSettings, _ group: EngineSetting.Group) -> [SettingItem] {
        engine.items(group).map { setting -> SettingItem in
            let id = "engine.\(setting.id)"
            if setting.kind == .bool {
                let binding = Binding(get: { setting.isOn }, set: { setting.isOn = $0; engineRevision += 1 })
                return SettingItem(id: id, title: setting.title, icon: setting.icon, kind: .toggle(binding))
            }
            let binding = Binding(get: { setting.value }, set: { setting.value = $0; engineRevision += 1 })
            return SettingItem(id: id, title: setting.title, icon: setting.icon, kind: .choice(setting.options, binding))
        }
    }

    /// PS2 intégrée : le BIOS est indispensable ; les réglages d'ARMSX2 sont dans son fichier de configuration
    private var armsx2IntegratedSection: SettingSection {
        let bios = Storage.biosFiles(for: .ps2)
        let hasBIOS = !bios.isEmpty
        var items: [SettingItem] = []
        if bios.count > 1 {
            // Plusieurs BIOS (régions) : le joueur choisit ; par défaut, le premier de la liste
            let current = Binding(get: { bios.contains(ps2BIOS) ? ps2BIOS : bios[0] }, set: { ps2BIOS = $0 })
            items.append(SettingItem(id: "ps2BIOSChoice", title: "BIOS utilisé", icon: "cpu",
                                     kind: .choice(bios.map { SettingOption(value: $0, label: $0) }, current)))
        }
        return SettingSection(id: "armsx2Integrated", title: "PlayStation 2 intégrée",
                              footer: "Le BIOS de ta PS2 (fichier scph….bin, 4 Mo) se range dans Documents › PS2 › bios : ajoute-le avec « Ajouter des BIOS » ou depuis l'app Fichiers. Le JIT (StikDebug) est demandé au lancement. Les réglages d'ARMSX2 (définition, etc.) sont ceux d'origine, dans Documents › PS2 › inis.",
                              items: [
            SettingItem(id: "ps2BIOS", title: "BIOS PS2",
                        subtitle: hasBIOS ? bios.sorted().joined(separator: ", ") : "Obligatoire pour jouer",
                        icon: hasBIOS ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                        tint: hasBIOS ? DS.Palette.success : DS.Palette.warning,
                        kind: .info(hasBIOS ? "Présent" : "Manquant"))
        ] + items)
    }

    /// PS3 : logiciel système et autorisation mémoire, les deux conditions pour qu'un jeu démarre
    private var ps3Section: SettingSection {
        let version = PS3Kit.firmwareVersion
        let waiting = version == nil && PS3Kit.firmwareFile != nil
        let memory = RetrovaHasIncreasedMemoryLimit()
        return SettingSection(id: "ps3", title: "PlayStation 3 intégrée",
                              footer: "Jeux acceptés : ISO déchiffrée, dossier de disque (avec PS3_GAME) ou jeu PSN en .pkg, avec sa licence .rap dans le même dossier. Le premier lancement d'un jeu prend plusieurs minutes (compilation) ; les suivants sont bien plus rapides. Détecteur de mouvement : bouge la manette si elle a des capteurs, sinon l'iPhone, ou appuie sur L3 et R3 en même temps. Données : Fichiers › Rétrova › rpcs3.",
                              items: [
            SettingItem(id: "ps3Firmware", title: "Logiciel système PS3",
                        subtitle: version.map { "Version \($0)" } ?? (waiting ? "S'installera au premier jeu" : "PS3UPDAT.PUP, gratuit sur playstation.com"),
                        icon: version != nil || waiting ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                        tint: version != nil || waiting ? DS.Palette.success : DS.Palette.warning,
                        kind: .info(version != nil ? "Installé" : (waiting ? "Prêt" : "Manquant"))),
            SettingItem(id: "ps3Memory", title: "Limite de mémoire augmentée", subtitle: "Autorisation d'iOS, donnée à l'installation",
                        icon: memory ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                        tint: memory ? DS.Palette.success : DS.Palette.warning,
                        kind: .info(memory ? "Accordée" : "Absente"))
        ])
    }

    /// PS Vita : logiciel système, formats acceptés, place prise par les jeux installés
    private var vitaSection: SettingSection {
        let installed = VitaKit.firmwareInstalled
        let waiting = !installed && VitaKit.firmwareFile(.vita) != nil
        let fonts = VitaKit.fontsInstalled || VitaKit.firmwareFile(.vitaFonts) != nil
        return SettingSection(id: "vita", title: "PlayStation Vita intégrée",
                              footer: "Jeux acceptés : .vpk ou .zip déchiffré, dossier du jeu (avec sce_sys et eboot.bin) ou .pkg, avec sa licence .zrif du même nom à côté. Au premier lancement, le jeu s'installe dans la console : il occupe alors sa place une deuxième fois. L'écran tactile de la Vita, c'est l'image du jeu ; L2, R2, L3 et R3 touchent les quatre coins du pavé arrière. Données : Fichiers › Rétrova › vita3k.",
                              items: [
            statusItem(id: "vitaFirmware", title: "Logiciel système PS Vita",
                       subtitle: installed ? "PSVUPDAT.PUP" : (waiting ? "S'installera au premier jeu" : "PSVUPDAT.PUP, gratuit sur playstation.com"),
                       ok: installed || waiting, text: installed ? "Installé" : (waiting ? "Prêt" : "Manquant")),
            statusItem(id: "vitaFonts", title: "Polices PS Vita", subtitle: "PSP2UPDAT.PUP, conseillé : certains jeux n'affichent pas leurs textes sans lui",
                       ok: fonts, text: fonts ? "Présentes" : "Absentes"),
            memoryItem(id: "vitaMemory")
        ])
    }

    /// Première Xbox : ses deux fichiers, les formats acceptés
    private var xboxSection: SettingSection {
        let missing = XboxKit.missingFiles
        func item(_ kind: SystemFirmware, id: String, title: String, subtitle: String) -> SettingItem {
            let there = !missing.contains(kind)
            return statusItem(id: id, title: title, subtitle: subtitle, ok: there, text: there ? "Présent" : "Manquant")
        }
        return SettingSection(id: "xbox", title: "Xbox intégrée",
                              footer: "Jeux acceptés : image .iso ou .xiso de la première Xbox. Le disque dur de la console est créé tout seul, un par jeu, avec ses sauvegardes. L1 et R1 sont les boutons blanc et noir de la manette d'origine. Données : Fichiers › Rétrova › xemu.",
                              items: [
            item(.xboxBoot, id: "xboxBoot", title: "Programme de démarrage", subtitle: "mcpx_1.0.bin, 512 octets"),
            item(.xboxBIOS, id: "xboxBIOS", title: "BIOS", subtitle: "256 Ko, 512 Ko ou 1 Mo ; un BIOS d'origine non modifié ne lance pas les jeux"),
            SettingItem(id: "xboxAddBIOS", title: "Choisir mon dossier BIOS", subtitle: "Rétrova reconnaît et range les fichiers", icon: "folder",
                        kind: .run { navigator.showBIOSImporter = true }),
            memoryItem(id: "xboxMemory")
        ])
    }

    /// Xbox 360 : aucun BIOS ; ce qui est accepté et ce qu'il faut savoir
    private var x360Section: SettingSection {
        SettingSection(id: "x360", title: "Xbox 360 intégrée",
                       footer: "Aucun BIOS à fournir. Jeux acceptés : .iso, .zar (ISO compressée par Rétrova), .xex, ou dossier (default.xex, GOD, Xbox Live Arcade). Plusieurs disques : range-les ensemble, « Jeu (Disc 1).iso », « Jeu (Disc 2).iso ». Pas de sauvegarde d'état ni d'avance rapide : le moteur n'en a pas, sauvegarde dans le jeu. Le premier lancement est saccadé, le temps de préparer les effets. Données : Fichiers › Rétrova › xenia.",
                       items: [memoryItem(id: "x360Memory")])
    }

    private func statusItem(id: String, title: String, subtitle: String, ok: Bool, text: String) -> SettingItem {
        SettingItem(id: id, title: title, subtitle: subtitle, icon: ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                    tint: ok ? DS.Palette.success : DS.Palette.warning, kind: .info(text))
    }

    private func memoryItem(id: String) -> SettingItem {
        let memory = RetrovaHasIncreasedMemoryLimit()
        return statusItem(id: id, title: "Limite de mémoire augmentée", subtitle: "Autorisation d'iOS, donnée à l'installation",
                          ok: memory, text: memory ? "Accordée" : "Absente")
    }

    /// PS2 dans l'app ARMSX2 : état, vérification des jeux visibles, marche à suivre
    private var armsx2Section: SettingSection {
        let known = ExternalEmulators.knownGames
        let syncText: String
        if let known, let date = ExternalEmulators.lastSync {
            syncText = "\(GameAccessibility.count(known.count)) vus le \(date.formatted(date: .abbreviated, time: .shortened))"
        } else {
            syncText = "Jamais vérifié"
        }
        return SettingSection(id: "armsx2", title: "ARMSX2",
                              footer: "Une fois pour toutes, dans l'app ARMSX2 : ajoute ton BIOS PS2, puis ton dossier de jeux PS2 (le même que dans Rétrova) dans les dossiers externes, et active le JIT avec StikDebug pour ARMSX2. Ensuite, « Jouer » dans Rétrova ouvre directement le jeu dans ARMSX2. Ses réglages (définition, etc.) se font dans ARMSX2.",
                              items: [
            SettingItem(id: "armsx2Status",
                        title: ExternalEmulators.armsx2Installed ? "App ARMSX2 installée" : "App ARMSX2 introuvable",
                        subtitle: ExternalEmulators.armsx2Installed ? nil : "Installe-la depuis armsx2.net (comme Rétrova)",
                        icon: ExternalEmulators.armsx2Installed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                        tint: ExternalEmulators.armsx2Installed ? DS.Palette.success : DS.Palette.warning,
                        kind: .run { if !ExternalEmulators.armsx2Installed { UIApplication.shared.open(ExternalEmulators.armsx2Website) } }),
            SettingItem(id: "armsx2Sync", title: "Vérifier les jeux visibles dans ARMSX2", subtitle: syncText,
                        icon: "arrow.triangle.2.circlepath", enabled: ExternalEmulators.armsx2Installed,
                        kind: .run {
                            guard let url = ExternalEmulators.libraryRequestURL else { return }
                            UIApplication.shared.open(url)
                        })
        ])
    }

    /// Rendu 3D de Flycast (Dreamcast, Naomi, Atomiswave)
    private var flycastSection: SettingSection {
        SettingSection(id: "render", title: "Rendu 3D",
                       footer: "Vitesse fidèle : chaque image affichée correspond à exactement une image de la console. « Performances » sépare le calcul et l'affichage : plus rapide sur les jeux lourds, mais la vitesse peut s'emballer.",
                       items: [
            SettingItem(id: "pacing", title: "Vitesse du jeu", icon: "metronome", kind: .choice([
                SettingOption(value: "accurate", label: "Fidèle (conseillé)"),
                SettingOption(value: "threaded", label: "Performances")
            ], $dcPacing)),
            SettingItem(id: "dcRes", title: "Définition", icon: "square.resize", kind: .choice([
                SettingOption(value: "640x480", label: "Native (640 × 480)"),
                SettingOption(value: "1280x960", label: "×2 — conseillé"),
                SettingOption(value: "1920x1440", label: "×3"),
                SettingOption(value: "2560x1920", label: "×4")
            ], $dcResolution)),
            SettingItem(id: "wide", title: "Écran large 16:9", icon: "rectangle.ratio.16.to.9", kind: .toggle($widescreen)),
            SettingItem(id: "texture", title: "Filtrage des textures", icon: "camera.filters", kind: .choice([
                SettingOption(value: "0", label: "Par défaut"),
                SettingOption(value: "1", label: "Pixels nets"),
                SettingOption(value: "2", label: "Lissé")
            ], $textureFiltering)),
            SettingItem(id: "language", title: "Langue de la console", icon: "character.bubble", kind: .choice([
                SettingOption(value: "French", label: "Français"),
                SettingOption(value: "English", label: "Anglais"),
                SettingOption(value: "Spanish", label: "Espagnol"),
                SettingOption(value: "German", label: "Allemand"),
                SettingOption(value: "Italian", label: "Italien"),
                SettingOption(value: "Japanese", label: "Japonais")
            ], $language))
        ])
    }

    private func biosItem(found: [String], required: Bool = false) -> SettingItem {
        SettingItem(id: "biosStatus",
                    title: found.isEmpty ? (required ? "BIOS manquant : les jeux ne démarreront pas" : "Aucun BIOS : remplacement intégré")
                                         : "BIOS installé",
                    subtitle: found.isEmpty ? "Choisir mon dossier BIOS (tri automatique)" : found.joined(separator: ", "),
                    icon: found.isEmpty ? "exclamationmark.triangle.fill" : "checkmark.seal.fill",
                    tint: found.isEmpty ? DS.Palette.warning : DS.Palette.success,
                    kind: .run { navigator.showBIOSImporter = true })
    }
}
