import SwiftUI
import UniformTypeIdentifiers

/// Clés des réglages (partagées avec RetrovaCore.m via NSUserDefaults).
enum SettingKey {
    static let resolution = "retrova.dc.resolution"
    static let widescreen = "retrova.dc.widescreen"
    static let language = "retrova.dc.language"
    static let useBIOS = "retrova.dc.useBIOS"
    static let textureFiltering = "retrova.dc.textureFiltering"
    static let controlsOpacity = "retrova.controls.opacity"
    static let controlsScale = "retrova.controls.scale"
    static let haptics = "retrova.controls.haptics"
    static let ps1BootLogo = "retrova.ps1.bootLogo"
    static let ps1HD = "retrova.ps1.hd"
    static let ps2Resolution = "retrova.ps2.resolution"
    static let showFPS = "retrova.showFPS"
    static let beetleResolution = "retrova.ps1.beetleResolution"
    static let pgxp = "retrova.ps1.pgxp"
    /// Région du BIOS des bornes Naomi / Atomiswave (lue par RetrovaCore.m)
    static let naomiRegion = "retrova.naomi.region"
    /// Cadence de Flycast : « accurate » (une image de la console par image affichée) ou « threaded »
    static let dcPacing = "retrova.dc.pacing"
    /// Où tourne ARMSX2 : « integrated » (dans Rétrova, si le moteur fait partie de la version) ou « app »
    /// (l'app ARMSX2 installée à côté)
    static let armsx2Host = "retrova.ps2.armsx2Host"
    /// BIOS PS2 utilisé par ARMSX2 intégré (nom de fichier dans Documents/PS2/bios ; vide = le premier valide)
    static let ps2BIOS = "retrova.ps2.bios"

    /// Contrôles tactiles : joystick à la place de la croix (la croix reste pilotée par le joystick)
    static func touchStick(_ console: Console) -> String { "retrova.touch.stick.\(console.rawValue)" }

    /// Rendu à l'écran d'une console : « smooth » (lissé), « sharp » (pixels nets) ou « crt »
    static func filter(_ console: Console) -> String { "retrova.filter.\(console.coreName)" }
}

/// Fenêtre des réglages : pile d'écrans pilotable au doigt et à la manette.
/// `start` ouvre directement un écran (les réglages de la console depuis un jeu).
struct SettingsSheet: View {
    @StateObject private var navigator: SettingsNavigator
    @EnvironmentObject private var library: GameLibrary

    init(start: SettingsDestination? = nil, close: @escaping () -> Void) {
        _navigator = StateObject(wrappedValue: SettingsNavigator(start: start, close: close))
    }

    var body: some View {
        NavigationStack(path: $navigator.path) {
            GeneralSettingsPage()
                .navigationDestination(for: SettingsDestination.self) { destination in
                    switch destination {
                    case .console(let console): ConsoleSettingsPage(console: console)
                    case .coreOptions(let core): CoreOptionsPage(core: core)
                    case .engineOptions(let console): EngineOptionsPage(console: console)
                    case .sources: SourcesPage()
                    case .source(let id): SourcePage(sourceID: id)
                    case .addFolderForConsole: AddFolderPage()
                    case .jit: JITSettingsPage()
                    case .launchScreen: LaunchScreenSettingsPage()
                    case .scraper: ScraperSettingsPage()
                    case .identify: IdentifySettingsPage()
                    case .cleanup: CleanupSettingsPage()
                    case .misplaced: MisplacedSettingsPage()
                    case .gameMedia: GameMediaSettingsPage()
                    case .esdeThemes: ThemesSettingsPage()
                    case .esdeTheme(let folder): ThemeDetailPage(folder: folder)
                    case .group(let id): GeneralSettingsPage(group: id)
                    }
                }
        }
        .environmentObject(navigator)
        .fileImporter(isPresented: $navigator.showBIOSImporter, allowedContentTypes: [.folder, .item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { library.importBIOS(urls) }
        }
        .background {
            Color.clear.fileImporter(isPresented: Binding(get: { navigator.folderImport != nil },
                                                          set: { if !$0 { navigator.folderImport = nil } }),
                                     allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    library.link(url, console: navigator.folderImport?.console)
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(DS.Palette.accent)
    }
}

// MARK: - Réglages généraux

struct GeneralSettingsPage: View {
    /// Sans valeur : le menu des thèmes (une ligne par thème). Avec l'identifiant d'une section : les réglages de ce thème.
    var group: String?
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var navigator: SettingsNavigator
    @AppStorage(SettingKey.controlsOpacity) private var opacity = 0.85
    @AppStorage(SettingKey.controlsScale) private var scale = 1.0
    @AppStorage(SettingKey.haptics) private var haptics = true
    @AppStorage(ConsoleBezel.modeKey) private var bezelMode = "controller"
    @AppStorage(ControlSkin.styleKey) private var controlStyle = "console"
    @AppStorage(MenuTouchSettings.modeKey) private var menuTouchMode = "overlay"
    @AppStorage(MenuTouchSettings.controllerModeKey) private var touchWithController = "touch"
    @AppStorage(MenuTouchSettings.sizeKey) private var menuTouchSize = MenuTouchSettings.defaultSize
    @AppStorage(MenuTouchSettings.opacityKey) private var menuTouchOpacity = MenuTouchSettings.defaultOpacity
    @AppStorage(MenuTouchSettings.fadeKey) private var menuTouchFade = MenuTouchSettings.defaultFade
    @AppStorage(InterfacePreference.focusFeedback) private var focusFeedback = true
    @AppStorage(CHDConverter.autoConvertKey) private var autoCHD = true
    @AppStorage(SettingKey.showFPS) private var showFPS = false
    @AppStorage(GameLibrary.copyImportsKey) private var copyImports = false
    @AppStorage(InterfacePreference.theme) private var theme = "linear"
    @AppStorage(InterfacePreference.linearScheme) private var linearScheme = "dark"
    @AppStorage(InterfacePreference.accent) private var accent = "orange"
    @AppStorage(InterfacePreference.startAnimation) private var startAnimation = true
    @AppStorage(InterfacePreference.startSound) private var startSound = true
    @AppStorage(InterfacePreference.startSoundName) private var startSoundName = "retrova"
    @AppStorage(InterfacePreference.startSoundLoud) private var startSoundLoud = false
    @AppStorage(InterfacePreference.landscapeFullWidth) private var landscapeFullWidth = true
    @AppStorage(InterfacePreference.systemArtStyle) private var systemArtStyle = "esde"
    @AppStorage(InterfacePreference.transition) private var transition = "slide"
    @AppStorage(InterfacePreference.screensaverDelay) private var screensaverDelay = "5"
    @AppStorage(InterfacePreference.screensaverType) private var screensaverType = "slideshow"
    @AppStorage(ESDEBridge.startupKey) private var esdeStartup = true
    @AppStorage(ESDEBridge.fullscreenKey) private var esdeFullscreen = false

    private static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) %" }

    @State private var confirmQuit = false

    var body: some View {
        let all = sections
        Group {
            if let group, let section = all.first(where: { $0.id == group }) {
                SettingsPage(title: section.title ?? "Réglages", sections: [section])
            } else {
                SettingsPage(title: "Réglages", sections: [Self.menu(of: all)])
            }
        }
        .confirmationDialog("Quitter Rétrova ?", isPresented: $confirmQuit, titleVisibility: .visible) {
            Button("Quitter", role: .destructive) { AppQuit.now() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les réglages sont enregistrés. Rouvre Rétrova ensuite depuis l'écran d'accueil.")
        }
    }

    /// Menu principal façon ES-DE : une ligne par thème, qui ouvre ses réglages. Un thème qui ne contient qu'une page
    /// (écran de lancement, liste des jeux, JIT) ouvre directement cette page.
    private static func menu(of sections: [SettingSection]) -> SettingSection {
        let icons = ["esde": "tv", "launch": "opticaldisc", "gameMedia": "play.rectangle", "library": "books.vertical",
                     "jit": "bolt.fill", "consoles": "gamecontroller", "chd": "arrow.down.right.and.arrow.up.left",
                     "interface": "paintbrush", "display": "speedometer", "touch": "hand.tap", "bezel": "tv.inset.filled",
                     "menuTouch": "hand.point.up.left", "navigation": "arrow.left.arrow.right", "about": "info.circle"]
        let subtitles = ["esde": "Ouvrir ES-DE, démarrer dessus", "library": "Scraper, identification, doublons, sources, BIOS",
                         "consoles": "Image, définition, BIOS et moteur de chaque console", "chd": "Conversion en CHD et RVZ",
                         "interface": "Thème, couleurs, transitions, écran de veille", "display": "Statistiques pendant le jeu",
                         "touch": "Opacité, taille, vibrations", "bezel": "Cadre autour de l'image (manette branchée)", "menuTouch": "Manette tactile des menus",
                         "navigation": "Son et vibration au déplacement", "about": "Version"]
        let items = sections.map { section -> SettingItem in
            var destination = SettingsDestination.group(section.id)
            var subtitle = subtitles[section.id]
            if section.items.count == 1, case .link(let target) = section.items[0].kind {
                destination = target
                subtitle = section.items[0].subtitle
            }
            return SettingItem(id: "group-" + section.id, title: section.title ?? "", subtitle: subtitle,
                               icon: icons[section.id] ?? "gearshape", kind: .link(destination))
        }
        return SettingSection(id: "themes", title: nil, items: items)
    }

    private var sections: [SettingSection] {
        let sourceCount = library.sources.count
        var chdItems: [SettingItem] = [
            SettingItem(id: "autoCHD", title: "Convertir en CHD (jeux copiés)",
                        subtitle: "Seulement si « Copier les jeux » est activé", icon: "wand.and.stars", kind: .toggle($autoCHD)),
            SettingItem(id: "convertCopied", title: "Convertir les jeux copiés dans Rétrova", icon: "arrow.down.right.and.arrow.up.left",
                        enabled: !library.isImporting, kind: .run { library.convertExistingToCHD(); navigator.close() })
        ]
        if sourceCount > 0 {
            chdItems.append(SettingItem(id: "convertLinked", title: "Compresser les jeux de mes sources", icon: "icloud.and.arrow.up",
                                        enabled: !library.isImporting, kind: .run { library.compressLinked(); navigator.close() }))
        }
        var esde: [SettingSection] = []
        if ESDEBridge.available {
            esde = [SettingSection(id: "esde", title: "ES-DE",
                                   footer: "ES-DE est l'interface d'origine (thèmes, menus, scraper) ; les jeux tournent dans les moteurs de Rétrova. Menu d'ES-DE › Retour à Rétrova pour revenir ici.",
                                   items: [
                SettingItem(id: "esdeOpen", title: "Ouvrir ES-DE", icon: "tv", kind: .run {
                    navigator.close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { ESDEBridge.open() }
                }),
                SettingItem(id: "esdeStartup", title: "Démarrer sur ES-DE", subtitle: "Rétrova s'ouvre directement sur ES-DE",
                            icon: "power", kind: .toggle($esdeStartup)),
                SettingItem(id: "esdeFullscreen", title: "ES-DE sur tout l'écran",
                            subtitle: "Jusqu'aux bords, sous l'île et les coins arrondis (sinon : zone sûre, rien n'est coupé)",
                            icon: "rectangle.expand.vertical", kind: .toggle($esdeFullscreen))
            ])]
        }
        return esde + [
            SettingSection(id: "launch", title: "Lancement des jeux", items: [
                SettingItem(id: "launchScreen", title: "Écran de lancement (disque, durées)", subtitle: LaunchSettings.summary,
                            icon: "opticaldisc", kind: .link(.launchScreen))
            ]),
            SettingSection(id: "gameMedia", title: "Liste des jeux", items: [
                SettingItem(id: "gameMedia", title: "Affichage des jeux (image, vidéo, logo)", subtitle: GameMediaSettings.summary,
                            icon: "play.rectangle", kind: .link(.gameMedia))
            ]),
            SettingSection(id: "library", title: "Bibliothèque", items: [
                SettingItem(id: "scraper", title: "Scraper (fiches et images des jeux)", subtitle: "ScreenScraper, IGDB, libretro",
                            icon: "square.and.arrow.down.on.square", kind: .link(.scraper)),
                SettingItem(id: "identify", title: "Identifier les jeux (noms propres)",
                            subtitle: "À la demande : retrouve le vrai nom et la bonne console de chaque jeu", icon: "checkmark.seal",
                            kind: .link(.identify)),
                SettingItem(id: "cleanup", title: "Doublons et hacks",
                            subtitle: "Repère les jeux en double et les versions modifiées, tu coches ce qu'on supprime", icon: "trash.slash",
                            kind: .link(.cleanup)),
                SettingItem(id: "misplaced", title: "Jeux mal rangés",
                            subtitle: "Repère les jeux rangés dans le mauvais dossier de console, tu coches ce qu'on déplace", icon: "arrow.left.arrow.right.square",
                            kind: .link(.misplaced)),
                SettingItem(id: "sources", title: "Mes sources de jeux",
                            subtitle: sourceCount == 0 ? "Aucune pour l'instant" : "\(sourceCount) source\(sourceCount > 1 ? "s" : "") liée\(sourceCount > 1 ? "s" : "")",
                            icon: "externaldrive.connected.to.line.below", kind: .link(.sources)),
                SettingItem(id: "bios", title: "Ajouter mon dossier BIOS", subtitle: "Tri automatique, archives comprises", icon: "cpu",
                            kind: .run { navigator.showBIOSImporter = true }),
                SettingItem(id: "copy", title: "Copier les jeux dans Rétrova",
                            subtitle: "Désactivé (conseillé) : Rétrova lit tes jeux là où ils sont", icon: "doc.on.doc", kind: .toggle($copyImports))
            ]),
            SettingSection(id: "jit", title: "JIT", items: [
                SettingItem(id: "jit", title: "JIT (Dreamcast, PS2, GameCube, Wii)", subtitle: JITSettingsPage.summary,
                            icon: "bolt.fill", kind: .link(.jit))
            ]),
            SettingSection(id: "consoles", title: "Consoles", footer: "Image (lissée, nette ou CRT), définition, BIOS, options du moteur… propres à chaque console.",
                           items: Console.allCases.filter(\.available).map { console in
                SettingItem(id: "console-" + console.rawValue, title: console.name, subtitle: ConsoleSettingsPage.summary(console),
                            icon: console.symbol, tint: console.primaryColor, art: console, kind: .link(.console(console)))
            }),
            SettingSection(id: "chd", title: "Gain de place (CHD, RVZ)",
                           footer: "CHD pour la Dreamcast, la PlayStation, la PlayStation 2, la PSP (.iso, .cso), le Mega-CD, la PC Engine CD (.cdi, .gdi, .cue, .iso) et la PlayStation 3 (.iso) ; RVZ, le format de Dolphin, pour la GameCube et la Wii (.iso, .gcm, .wbfs…). Sans perte : chaque jeu est converti, contrôlé, puis remplace l'original (gardé 30 jours dans « Supprimés récemment » d'iCloud). PlayStation 3 : garde Rétrova ouverte pendant la conversion, et autant de place libre que la taille du jeu. Pour choisir des jeux : page de la console › … › Format CHD ou RVZ.",
                           items: chdItems),
            SettingSection(id: "interface", title: "Interface",
                           footer: "Linear : l'accueil façon ES-DE (console au centre, voisines de chaque côté). Illustrations et fiches des consoles : thème Linear d'ES-DE (licence MIT). Tes propres images de manettes : dépose dreamcast.png, ps2.png… dans Fichiers › Rétrova › Thèmes › manettes.",
                           items: [
                SettingItem(id: "theme", title: "Thème", icon: "paintbrush", kind: .choice([
                    SettingOption(value: "linear", label: "Linear"),
                    SettingOption(value: "classic", label: "Rétrova classique")
                ] + ThemeEngine.shared.installed.keys.sorted().map {
                    SettingOption(value: ThemeEngine.themeValue($0), label: ThemeEngine.shared.installed[$0]?.themeName ?? $0)
                }, $theme)),
                SettingItem(id: "esdeThemes", title: "Thèmes ES-DE", subtitle: "Télécharger d'autres thèmes, comme dans ES-DE",
                            icon: "square.and.arrow.down", kind: .link(.esdeThemes)),
                SettingItem(id: "accent", title: "Couleur d'accent", subtitle: "Boutons, sélection, titres (thème Rétrova classique)",
                            icon: "paintpalette", enabled: !(theme == "linear" || theme.hasPrefix("esde:")),
                            kind: .choice(AccentChoice.allCases.map { SettingOption(value: $0.rawValue, label: $0.label) }, $accent)),
                SettingItem(id: "startAnimation", title: "Animation de démarrage", subtitle: "Le mot Rétrova s'écrit à l'ouverture de l'appli",
                            icon: "sparkles", kind: .toggle($startAnimation)),
                SettingItem(id: "startSound", title: "Son de démarrage", subtitle: "Un petit jingle quand l'animation joue (coupé par le mode silencieux)",
                            icon: "speaker.wave.2", enabled: startAnimation, kind: .toggle($startSound)),
                SettingItem(id: "startSoundName", title: "Choix du son", subtitle: "Choisir un son le joue pour l'écouter",
                            icon: "music.note", enabled: startAnimation && startSound,
                            kind: .choice(StartupSound.choices.map { SettingOption(value: $0.value, label: $0.label) },
                                          Binding(get: { startSoundName },
                                                  set: { startSoundName = $0; StartupSound.play(force: true) }))),
                SettingItem(id: "startSoundLoud", title: "Même en mode silencieux",
                            subtitle: "Joue le son même si l'interrupteur de l'iPhone est coupé (à essayer sous LiveContainer)",
                            icon: "bell.slash", enabled: startAnimation && startSound, kind: .toggle($startSoundLoud)),
                SettingItem(id: "startSoundTest", title: "Écouter le son", icon: "play.circle",
                            enabled: startAnimation, kind: .action(destructive: false) { StartupSound.play(force: true) }),
                SettingItem(id: "linearScheme", title: "Couleurs du thème", icon: "circle.lefthalf.filled",
                            enabled: theme == "linear" || theme.hasPrefix("esde:"), kind: .choice([
                    SettingOption(value: "dark", label: "Foncé"),
                    SettingOption(value: "light", label: "Clair"),
                    SettingOption(value: "oled", label: "OLED (noir)")
                ], $linearScheme)),
                SettingItem(id: "landscapeFullWidth", title: "Accueil sur tout l'écran en paysage",
                            subtitle: "Comme ES-DE sur Android : jusqu'aux bords, sous l'île", icon: "rectangle.landscape.rotate",
                            enabled: theme == "linear" || theme.hasPrefix("esde:"), kind: .toggle($landscapeFullWidth)),
                SettingItem(id: "systemArtStyle", title: "Images des consoles", icon: "gamecontroller",
                            enabled: theme == "linear" || theme.hasPrefix("esde:"), kind: .choice([
                    SettingOption(value: "esde", label: "Illustrations ES-DE"),
                    SettingOption(value: "photos", label: "Photos")
                ], $systemArtStyle)),
                SettingItem(id: "transition", title: "Transitions", subtitle: "Passage d'une console à l'autre sur l'accueil",
                            icon: "rectangle.portrait.on.rectangle.portrait", enabled: theme == "linear" || theme.hasPrefix("esde:"), kind: .choice([
                    SettingOption(value: "slide", label: "Glisser"),
                    SettingOption(value: "fade", label: "Fondu"),
                    SettingOption(value: "instant", label: "Instantané")
                ], $transition)),
                SettingItem(id: "screensaverDelay", title: "Écran de veille", subtitle: "Hors jeu, sans toucher l'écran ni la manette",
                            icon: "moon.zzz", kind: .choice([
                    SettingOption(value: "0", label: "Jamais"),
                    SettingOption(value: "1", label: "Après 1 min"),
                    SettingOption(value: "3", label: "Après 3 min"),
                    SettingOption(value: "5", label: "Après 5 min"),
                    SettingOption(value: "10", label: "Après 10 min"),
                    SettingOption(value: "20", label: "Après 20 min")
                ], $screensaverDelay)),
                SettingItem(id: "screensaverType", title: "Type d'écran de veille", icon: "photo.on.rectangle",
                            enabled: screensaverDelay != "0", kind: .choice([
                    SettingOption(value: "slideshow", label: "Diaporama des jaquettes"),
                    SettingOption(value: "dim", label: "Écran noir")
                ], $screensaverType))
            ]),
            SettingSection(id: "display", title: "Affichage en jeu", items: [

                SettingItem(id: "fps", title: "Afficher les statistiques", subtitle: "Images par seconde, temps de calcul, résolution, moteur",
                            icon: "speedometer", kind: .toggle($showFPS))
            ]),
            SettingSection(id: "touch", title: "Contrôles tactiles",
                           footer: "Tes propres logos de consoles : dépose psx.png, snes.png… dans Fichiers › Rétrova › Thèmes › logos. Boutons au style de la console : overlays de libretro/common-overlays (CC BY 4.0). Les autres consoles gardent les boutons de Rétrova.", items: [
                SettingItem(id: "controlStyle", title: "Style des boutons", icon: "gamecontroller",
                            kind: .choice([SettingOption(value: "console", label: "Style de la console (PS1, SNES, NES, GBA, GB, Mega Drive, N64)"),
                                           SettingOption(value: "classic", label: "Rétrova (boutons simples)")], $controlStyle)),
                SettingItem(id: "opacity", title: "Opacité", icon: "circle.lefthalf.filled",
                            kind: .slider($opacity, range: 0.2...1.0, step: 0.05, format: Self.percent)),
                SettingItem(id: "scale", title: "Taille", icon: "arrow.up.left.and.arrow.down.right",
                            kind: .slider($scale, range: 0.7...1.3, step: 0.05, format: Self.percent)),
                SettingItem(id: "haptics", title: "Vibrations", icon: "iphone.radiowaves.left.and.right", kind: .toggle($haptics))
            ]),
            SettingSection(id: "bezel", title: "Cadre de console",
                           footer: "Avec une manette branchée (câble ou Bluetooth), un cadre aux couleurs de la console entoure l'image, téléphone couché, et la manette tactile disparaît. Sans manette, le cadre disparaît et la manette tactile de la console revient : rien ne se chevauche. Consoles : PS1, SNES, NES, N64, Mega Drive, Game Boy, GBA, PC Engine, Neo Geo Pocket, PSP… Pas encore sur PS2, GameCube et Wii.", items: [
                SettingItem(id: "bezelMode", title: "Cadre de console", icon: "tv",
                            kind: .choice([SettingOption(value: "controller", label: "Automatique (avec une manette)"),
                                           SettingOption(value: "off", label: "Jamais")], $bezelMode))
            ]),
            SettingSection(id: "menuTouch", title: "Manette tactile et toucher",
                           footer: "Manette tactile : comme ES-DE, on se déplace uniquement avec ses boutons, le reste de l'écran ne répond plus au doigt (sauf alertes, choix de fichiers et clavier d'iOS). Elle disparaît quand une vraie manette est connectée. Secours : pose quatre doigts deux secondes pour retrouver le toucher. Graphismes d'ES-DE (licence MIT).",
                           items: [
                SettingItem(id: "menuTouchMode", title: "Sans manette", icon: "hand.tap",
                            kind: .choice([SettingOption(value: "overlay", label: "Manette tactile"),
                                           SettingOption(value: "direct", label: "Toucher l'écran")], $menuTouchMode)),
                SettingItem(id: "touchWithController", title: "Manette connectée", icon: "gamecontroller",
                            kind: .choice([SettingOption(value: "touch", label: "Toucher reste possible"),
                                           SettingOption(value: "none", label: "Manette seulement (100 % console)")], $touchWithController)),
                SettingItem(id: "menuTouchSize", title: "Taille", icon: "arrow.up.left.and.arrow.down.right", enabled: menuTouchMode == "overlay",
                            kind: .slider($menuTouchSize, range: 0.6...1.6, step: 0.1, format: Self.percent)),
                SettingItem(id: "menuTouchOpacity", title: "Opacité", icon: "circle.lefthalf.filled", enabled: menuTouchMode == "overlay",
                            kind: .slider($menuTouchOpacity, range: 0.2...1.0, step: 0.05, format: Self.percent)),
                SettingItem(id: "menuTouchFade", title: "S'efface après", subtitle: "0 s = toujours visible ; un toucher la fait revenir",
                            icon: "timer", enabled: menuTouchMode == "overlay",
                            kind: .slider($menuTouchFade, range: 0...30, step: 1, format: LaunchSettings.seconds))
            ]),
            SettingSection(id: "navigation", title: "Navigation dans l'app",
                           footer: "Manette : A valider, B retour, X favori, Y médias du jeu (thème Linear) ou liste / grille, L1 / R1 changer de console, Home (ou Select + Start) menu. Dans les réglages : gauche / droite changent la valeur.", items: [
                SettingItem(id: "feedback", title: "Son et vibration au déplacement", icon: "hand.tap", kind: .toggle($focusFeedback))
            ]),
            SettingSection(id: "about", title: "À propos", items: [
                SettingItem(id: "version", title: "Version", icon: "info.circle",
                            kind: .info("build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")),
                SettingItem(id: "quit", title: "Quitter Rétrova", subtitle: "Ferme complètement l'app (utile après un rangement ou un renommage)",
                            icon: "power", kind: .destructive { confirmQuit = true })
            ])
        ]
    }
}
