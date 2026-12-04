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
    /// Les réglages d'ARMSX2 sont lus dans UserDefaults : ce compteur redessine la page quand l'un change
    @State private var ps2Revision = 0

    init(console: Console) {
        self.console = console
        _filter = AppStorage(wrappedValue: Self.defaultFilter(console), SettingKey.filter(console))
        _touchStick = AppStorage(wrappedValue: TouchLayout.defaultStick(console), SettingKey.touchStick(console))
        _coreRaw = AppStorage(wrappedValue: console.core?.rawValue ?? "", Console.coreKey(console))
    }

    static func defaultFilter(_ console: Console) -> String {
        [.dreamcast, .naomi, .ps1, .ps2].contains(console) ? "smooth" : "sharp"
    }

    static func summary(_ console: Console) -> String {
        let value = UserDefaults.standard.string(forKey: SettingKey.filter(console)) ?? defaultFilter(console)
        let image = ["smooth": "Lissé", "sharp": "Net", "crt": "CRT"][value] ?? ""
        return [console.core?.displayName, image].compactMap { $0 }.joined(separator: " · ")
    }

    /// Définition d'origine de chaque console (ce que « native » veut dire pour elle)
    private var nativeText: String {
        switch console {
        case .dreamcast, .naomi: return "640 × 480"
        case .ps1: return "320 × 240 (jusqu'à 640 × 480)"
        case .ps2: return "640 × 448"
        case .snes: return "256 × 224"
        case .megadrive: return "320 × 224"
        case .gba: return "240 × 160"
        case .neogeo, .cps1, .cps2: return "320 × 224"
        case .cps3: return "384 × 224"
        case .arcade: return "selon la borne"
        case .mastersystem: return "256 × 192"
        case .gamegear, .gbc, .gb: return "160 × 144"
        case .n64: return "320 × 240"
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
            return list + [armsx2GraphicsSection, armsx2SpeedSection, armsx2MessagesSection, armsx2IntegratedSection]
        }
        list.append(SettingSection(id: "image", title: "Image",
                                   footer: "CRT : lignes de balayage, masque de phosphores et légère courbure, comme sur une télé d'époque. Définition d'origine de la \(console.name) : \(nativeText).",
                                   items: [
            renderItem
        ]))
        list.append(SettingSection(id: "touch", title: "Contrôles tactiles", items: [
            SettingItem(id: "stick", title: "Joystick à la place de la croix",
                        subtitle: "Sur l'écran tactile, déplace-toi avec un joystick", icon: "gamecontroller", kind: .toggle($touchStick))
        ]))
        list += machineSections
        if let core = console.core {
            list.append(SettingSection(id: "options", footer: "Tout ce que Rétrova règle pour toi y est indiqué, et tu peux le changer.", items: [
                SettingItem(id: "coreOptions", title: "Toutes les options de \(core.displayName)", icon: "slider.horizontal.3",
                            kind: .link(.coreOptions(core)))
            ]))
        }
        return list
    }

    // MARK: Réglages propres à la machine

    private var machineSections: [SettingSection] {
        switch console {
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
                biosItem(found: Storage.biosFiles(for: .naomi)),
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
        default:
            return []
        }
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

    /// Image d'ARMSX2 intégré : valeurs d'origine d'ARMSX2 tant que le joueur n'y touche pas
    private var armsx2GraphicsSection: SettingSection {
        SettingSection(id: "armsx2Graphics", title: "Image",
                       footer: "Rendu CRT : télé cathodique d'époque (masque de phosphores, lignes de balayage, légère courbure). Valeurs d'origine d'ARMSX2 tant que tu n'y touches pas. Appliquées tout de suite, même en jeu. Une définition élevée est plus belle mais plus lourde : ×2 convient à la plupart des jeux sur un iPhone récent. Correctifs écran large : vrai 16:9 pour les jeux qui en ont un (à combiner avec le format 16:9). Précision des effets : plus haute, les effets (ombres, transparences) sont plus justes mais plus lourds ; ARMSX2 indique au lancement celle qu'il conseille pour le jeu. Filtrage : « Comme la PS2 » est le plus fidèle.",
                       items: [renderItem] + armsx2Items(.image))
    }

    private var armsx2SpeedSection: SettingSection {
        SettingSection(id: "armsx2Speed", title: "Vitesse",
                       footer: "Vraie vitesse : 50 images/s pour un jeu PAL (européen), 60 pour un jeu NTSC, comme sur la console. « Caler sur l'écran » accélère les jeux PAL d'environ 20 % pour suivre l'écran : laisse-le désactivé pour la vitesse d'origine. Pour vérifier : Réglages › Affichage en jeu › Afficher les statistiques, puis regarde « vitesse … % » en jeu (100 % = vitesse réelle).",
                       items: armsx2Items(.speed))
    }

    /// Rendu à l'écran : le même choix pour toutes les consoles (ARMSX2 compris)
    private var renderItem: SettingItem {
        SettingItem(id: "render", title: "Rendu", icon: "tv", kind: .choice([
            SettingOption(value: "smooth", label: "Lissé"),
            SettingOption(value: "sharp", label: "Net (pixels francs)"),
            SettingOption(value: "crt", label: "CRT (télé cathodique)")
        ], $filter))
    }

    private var armsx2MessagesSection: SettingSection {
        SettingSection(id: "armsx2Messages", title: "Démarrage et messages",
                       footer: "Intro de la PS2 : le logo et les tours de la console au lancement (réglage d'origine : affichée). Messages d'ARMSX2 : courtes infos en anglais en haut à gauche (correctifs actifs, état sauvegardé…). Conseils sur les réglages : ARMSX2 prévient quand un réglage diffère de ce qu'il recommande pour le jeu (filtrage des textures, précision des effets).",
                       items: armsx2Items(.messages) + [
            SettingItem(id: "armsx2Reset", title: "Rétablir les réglages d'origine d'ARMSX2",
                        subtitle: "Image, vitesse et messages, comme au premier lancement", icon: "arrow.counterclockwise",
                        kind: .destructive {
                            PS2Settings.resetToDefaults()
                            filter = ConsoleSettingsPage.defaultFilter(.ps2)
                            ps2Revision += 1
                        })
        ])
    }

    private func armsx2Items(_ group: PS2Setting.Group) -> [SettingItem] {
        _ = ps2Revision
        return PS2Settings.all.filter { $0.group == group }.map { setting -> SettingItem in
            if setting.kind == .bool {
                let binding = Binding(get: { setting.value == PS2Settings.trueValue },
                                      set: { setting.value = $0 ? PS2Settings.trueValue : PS2Settings.falseValue; ps2Revision += 1 })
                return SettingItem(id: "armsx2.\(setting.id)", title: setting.title, icon: setting.icon, kind: .toggle(binding))
            }
            let binding = Binding(get: { setting.value }, set: { setting.value = $0; ps2Revision += 1 })
            return SettingItem(id: "armsx2.\(setting.id)", title: setting.title, icon: setting.icon, kind: .choice(setting.options, binding))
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

    private func biosItem(found: [String]) -> SettingItem {
        SettingItem(id: "biosStatus",
                    title: found.isEmpty ? "Aucun BIOS : remplacement intégré" : "BIOS installé",
                    subtitle: found.isEmpty ? "Choisir mon dossier BIOS (tri automatique)" : found.joined(separator: ", "),
                    icon: found.isEmpty ? "exclamationmark.triangle.fill" : "checkmark.seal.fill",
                    tint: found.isEmpty ? DS.Palette.warning : DS.Palette.success,
                    kind: .run { navigator.showBIOSImporter = true })
    }
}
