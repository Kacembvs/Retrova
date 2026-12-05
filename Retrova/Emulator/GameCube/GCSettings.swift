import Foundation

/// Réglages de Dolphin intégré proposés dans Réglages › GameCube et › Wii (valeurs d'origine de Dolphin
/// par défaut). Mêmes réglages que la PS2 quand Dolphin les a ; Dolphin garde ses valeurs en texte.
enum GCSettings {
    /// Fichiers de configuration de Dolphin (voir retrova_gc_set_setting)
    private static let main: Int32 = 0, gfx: Int32 = 1
    private static let on = "True", off = "False"
    /// Rendu CRT : shader de Rétrova livré dans Sys/Shaders (gckit/retrova_crt.glsl)
    private static let crtShader = "retrova_crt"
    /// OutputResampling de Dolphin : 0 = lissé (par défaut), 5 = bilinéaire net (pixels francs)
    private static let smoothResampling = "0", sharpResampling = "5"

    static let gamecube = make(.gamecube, prefix: "retrova.dolphin.gc.")
    static let wii = make(.wii, prefix: "retrova.dolphin.wii.")

    private static func make(_ console: Console, prefix: String) -> EngineSettings {
        EngineSettings(console: console, engineName: "Dolphin", prefix: prefix, all: [
            EngineSetting(id: "speed", group: .speed, title: "Vitesse du jeu", icon: "metronome", file: main, section: "Core",
                          key: "EmulationSpeed", kind: .float, options: [
                            SettingOption(value: "1", label: "Vraie vitesse de la console (conseillé)"),
                            SettingOption(value: "0", label: "Sans limite")
                          ], defaultValue: "1", prefix: prefix),
            EngineSetting(id: "upscale", title: "Définition", icon: "square.resize", file: gfx, section: "Settings",
                          key: "InternalResolution", kind: .int, options: [
                            SettingOption(value: "1", label: "Native (comme la console)"),
                            SettingOption(value: "2", label: "×2 (≈ 720p)"),
                            SettingOption(value: "3", label: "×3 (≈ 1080p)"),
                            SettingOption(value: "4", label: "×4 (≈ 1440p)")
                          ], defaultValue: "1", prefix: prefix),
            EngineSetting(id: "aspect", title: "Format d'image", icon: "aspectratio", file: gfx, section: "Settings",
                          key: "AspectRatio", kind: .int, options: [
                            SettingOption(value: "0", label: "Automatique"),
                            SettingOption(value: "2", label: "4:3"),
                            SettingOption(value: "1", label: "16:9"),
                            SettingOption(value: "3", label: "Plein écran (étiré)")
                          ], defaultValue: "0", prefix: prefix),
            EngineSetting(id: "widescreen", title: "Correctifs écran large", icon: "rectangle.expand.vertical", file: gfx,
                          section: "Settings", key: "wideScreenHack", kind: .bool, defaultValue: off,
                          onValue: on, offValue: off, prefix: prefix),
            EngineSetting(id: "filter", title: "Filtrage des textures", icon: "camera.filters", file: gfx, section: "Enhancements",
                          key: "ForceTextureFiltering", kind: .int, options: [
                            SettingOption(value: "1", label: "Aucun (pixels nets)"),
                            SettingOption(value: "0", label: "Comme la console"),
                            SettingOption(value: "2", label: "Lissé partout")
                          ], defaultValue: "0", prefix: prefix),
        ] + (console == .gamecube ? [
            // Intro de la GameCube : seulement avec le BIOS (IPL) de la région du jeu ; sinon Dolphin la saute
            EngineSetting(id: "skipIntro", group: .messages, title: "Passer l'intro de la GameCube", icon: "forward.end", file: main,
                          section: "Core", key: "SkipIPL", kind: .bool, defaultValue: on, onValue: on, offValue: off, prefix: prefix)
        ] : []) + [
            EngineSetting(id: "osdMessages", group: .messages, title: "Messages de Dolphin en jeu", icon: "text.bubble", file: main,
                          section: "Interface", key: "OnScreenDisplayMessages", kind: .bool, defaultValue: on,
                          onValue: on, offValue: off, prefix: prefix)
        ], footers: [
            .image: "Rendu CRT : télé cathodique d'époque (masque de phosphores, lignes de balayage, légère courbure). Valeurs d'origine de Dolphin tant que tu n'y touches pas. Appliquées tout de suite, même en jeu. Définition : « Native » garde l'image de la console (640 × 480 environ) ; ×2 (≈ 720p), ×3 (≈ 1080p) et ×4 la multiplient, plus belle mais plus lourde. Correctifs écran large : force le 16:9 dans les jeux en 4:3 (à combiner avec le format 16:9), au prix de défauts sur les bords dans certains jeux. Filtrage : « Comme la console » est le plus fidèle.",
            .speed: "Vraie vitesse : 50 ou 60 images/s selon le jeu (PAL ou NTSC), comme sur la console. Pour vérifier : Réglages › Affichage en jeu › Afficher les statistiques, puis regarde « vitesse … % » en jeu (100 % = vitesse réelle).",
            .messages: (console == .gamecube ? "Intro de la GameCube : le cube et le logo au lancement ; il faut le BIOS (iplusa.bin, iplpal.bin ou ipl.bin) de la région du jeu, ajouté avec Réglages › BIOS. Sans BIOS, Dolphin démarre le jeu directement. " : "") + "Messages de Dolphin : courtes infos en anglais en haut à gauche (état sauvegardé, carte mémoire…)."
        ], render: { filter in
            [EngineValue(file: gfx, section: "Enhancements", key: "PostProcessingShader", kind: .string,
                         value: filter == "crt" ? crtShader : ""),
             EngineValue(file: gfx, section: "Enhancements", key: "OutputResampling", kind: .int,
                         value: filter == "sharp" ? sharpResampling : smoothResampling)]
        }, iniSources: [
            // Configuration de Dolphin (Documents › GameCube › Config), créée au premier lancement d'un jeu
            EngineINISource(file: main, url: GCKit.userDirectory.appendingPathComponent("Config/Dolphin.ini"),
                            includes: { ["Core", "DSP"].contains($0) }),
            EngineINISource(file: gfx, url: GCKit.userDirectory.appendingPathComponent("Config/GFX.ini"),
                            includes: { $0 != "Stereoscopy" })
        ], catalog: catalog)
    }

    /// Réglages de Dolphin connus : libellés en français et choix (les autres gardent leur nom d'origine)
    static let catalog: [String: EngineOptionInfo] = [
        "Core|CPUThread": EngineOptionInfo(title: "Double cœur (processeur graphique sur un fil à part)"),
        "Core|SyncOnSkipIdle": EngineOptionInfo(title: "Synchroniser en sautant les boucles d'attente"),
        "Core|MMU": EngineOptionInfo(title: "Émulation de la MMU"),
        "Core|FastDiscSpeed": EngineOptionInfo(title: "Lecture rapide du disque"),
        "Core|DSPHLE": EngineOptionInfo(title: "Son rapide (DSP HLE)"),
        "Core|OverclockEnable": EngineOptionInfo(title: "Surcadençage du processeur"),
        "Core|Overclock": EngineOptionInfo(title: "Taux de surcadençage", options: [SettingOption(value: "0.5", label: "50 %"), SettingOption(value: "1", label: "100 %"), SettingOption(value: "1.5", label: "150 %"), SettingOption(value: "2", label: "200 %"), SettingOption(value: "3", label: "300 %")]),
        "Core|EnableCheats": EngineOptionInfo(title: "Codes de triche"),
        "Core|Fastmem": EngineOptionInfo(title: "Mémoire rapide"),
        "Core|AccurateNaNs": EngineOptionInfo(title: "NaN exacts"),
        "Core|FPRF": EngineOptionInfo(title: "Émulation du FPRF"),
        "Core|AudioStretch": EngineOptionInfo(title: "Étirement du son"),
        "Settings|ShowFPS": EngineOptionInfo(title: "Afficher les images/s"),
        "Settings|SSAA": EngineOptionInfo(title: "Suréchantillonnage (SSAA)"),
        "Settings|Crop": EngineOptionInfo(title: "Recadrer l'image"),
        "Settings|EnableGPUTextureDecoding": EngineOptionInfo(title: "Décodage des textures par le GPU"),
        "Settings|WaitForShadersBeforeStarting": EngineOptionInfo(title: "Compiler les shaders avant de démarrer"),
        "Settings|BackendMultithreading": EngineOptionInfo(title: "Rendu sur plusieurs fils"),
        "Settings|ShaderCompilationMode": EngineOptionInfo(title: "Compilation des shaders", options: [SettingOption(value: "0", label: "Synchrone"), SettingOption(value: "1", label: "Synchrone (ubershaders)"), SettingOption(value: "2", label: "Asynchrone (ubershaders)"), SettingOption(value: "3", label: "Asynchrone (sauter le rendu)")]),
        "Enhancements|MaxAnisotropy": EngineOptionInfo(title: "Filtrage anisotrope", options: [SettingOption(value: "0", label: "1×"), SettingOption(value: "1", label: "2×"), SettingOption(value: "2", label: "4×"), SettingOption(value: "3", label: "8×"), SettingOption(value: "4", label: "16×")]),
        "Enhancements|ArbitraryMipmapDetection": EngineOptionInfo(title: "Détection des mipmaps arbitraires"),
        "Enhancements|DisableCopyFilter": EngineOptionInfo(title: "Désactiver le filtre de copie"),
        "Enhancements|ForceTrueColor": EngineOptionInfo(title: "Couleurs 24 bits forcées"),
        "Hacks|EFBAccessEnable": EngineOptionInfo(title: "Accès du processeur au tampon d'image"),
        "Hacks|EFBToTextureEnable": EngineOptionInfo(title: "Copies EFB en texture seulement"),
        "Hacks|XFBToTextureEnable": EngineOptionInfo(title: "Copies XFB en texture seulement"),
        "Hacks|ImmediateXFBEnable": EngineOptionInfo(title: "XFB immédiat"),
        "Hacks|SkipDuplicateXFBs": EngineOptionInfo(title: "Sauter les images en double"),
        "Hacks|DeferEFBCopies": EngineOptionInfo(title: "Copies EFB différées"),
        "Hacks|BBoxEnable": EngineOptionInfo(title: "Boîte englobante"),
        "Hacks|EFBEmulateFormatChanges": EngineOptionInfo(title: "Changements de format EFB"),
        "Hacks|VertexRounding": EngineOptionInfo(title: "Arrondi des sommets"),
        "Hacks|FastDepthCalc": EngineOptionInfo(title: "Calcul de profondeur rapide"),
        "Hardware|VSync": EngineOptionInfo(title: "Synchro verticale"),
    ]
}
