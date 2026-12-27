import Foundation

/// Réglages de Vita3K proposés dans Réglages › PlayStation Vita. Clés : celles que lit l'hôte (RetrovaVitaHost.cpp).
/// `needsRelaunch` : lu par le moteur au lancement du jeu ; modifié en jeu, Rétrova propose de relancer.
enum VitaSettings {
    static let prefix = "retrova.vita3k."

    private static func toggle(_ id: String, _ group: EngineSetting.Group, _ title: String, _ icon: String, _ key: String,
                               on: Bool, relaunch: Bool = false) -> EngineSetting {
        EngineSetting(id: id, group: group, title: title, icon: icon, section: "", key: key, kind: .bool,
                      defaultValue: on ? "true" : "false", prefix: prefix, needsRelaunch: relaunch)
    }

    private static func choice(_ id: String, _ group: EngineSetting.Group, _ title: String, _ icon: String, _ key: String,
                               _ options: [(String, String)], fallback: String, relaunch: Bool = false) -> EngineSetting {
        EngineSetting(id: id, group: group, title: title, icon: icon, section: "", key: key, kind: .string,
                      options: options.map { SettingOption(value: $0.0, label: $0.1) },
                      defaultValue: fallback, prefix: prefix, needsRelaunch: relaunch)
    }

    static let settings = EngineSettings(console: .psvita, engineName: "Vita3K", prefix: prefix, all: [
        choice("scale", .image, "Définition", "square.resize", "resolution-multiplier", [
            ("0.5", "Réduite (480 × 272) — la plus rapide"), ("0.75", "Moyenne (720 × 408)"),
            ("1", "Native (960 × 544)"), ("1.5", "×1,5 (1440 × 816)"), ("2", "×2 (1920 × 1088)"), ("3", "×3 (2880 × 1632)")
        ], fallback: "1", relaunch: true),
        choice("enhance", .image, "Amélioration de l'image", "wand.and.stars", "enhance", [
            ("none", "Aucune (rendu ci-dessus)"), ("Bicubic", "Bicubique (plus doux)"), ("FXAA", "FXAA (contours lissés)"),
            ("SMAA", "SMAA (contours lissés, plus fin)"), ("FSR", "FSR (agrandissement net)"), ("MetalFX", "MetalFX (agrandissement Apple)")
        ], fallback: "none"),
        choice("aniso", .image, "Filtrage des textures", "camera.filters", "anisotropic-filtering", [
            ("1", "Comme le jeu"), ("4", "4×"), ("16", "16×")
        ], fallback: "1"),
        choice("backend", .image, "Moteur graphique", "cpu", "backend-renderer", [
            ("Vulkan", "Vulkan (conseillé)"), ("Metal", "Metal (expérimental)")
        ], fallback: "Vulkan", relaunch: true),
        toggle("async", .image, "Effets préparés en arrière-plan", "square.stack.3d.up", "async-pipeline-compilation", on: true),
        toggle("surfaceSync", .image, "Effets d'écran exacts", "paintpalette", "surface-sync", on: false),
        toggle("accuracy", .image, "Rendu de haute précision", "scope", "high-accuracy", on: false, relaunch: true),
        toggle("stretch", .image, "Étirer à tout l'écran", "arrow.left.and.right", "stretch-display", on: false),
        toggle("vsync", .speed, "Synchronisation verticale", "metronome", "v-sync", on: true),
        toggle("fpsHack", .speed, "60 images/s dans les jeux à 30", "hare", "fps-hack", on: false),
        toggle("cpuOpt", .speed, "Processeur optimisé", "cpu", "cpu-opt", on: true, relaunch: true),
        choice("mapping", .speed, "Partage de la mémoire graphique", "memorychip", "memory-mapping", [
            ("double-buffer", "Double tampon (conseillé)"), ("page-table", "Table de pages"), ("disabled", "Aucun (dépannage)")
        ], fallback: "double-buffer", relaunch: true),
        choice("language", .messages, "Langue de la console", "character.bubble", "sys-lang", [
            ("2", "Français"), ("1", "Anglais"), ("3", "Espagnol"), ("4", "Allemand"), ("5", "Italien"), ("0", "Japonais")
        ], fallback: "2", relaunch: true),
        choice("confirm", .messages, "Bouton pour valider", "gamecontroller", "sys-button", [
            ("1", "✕ (Europe, Amérique)"), ("0", "○ (Japon)")
        ], fallback: "1", relaunch: true),
        toggle("rear", .messages, "L2, R2, L3, R3 = pavé arrière", "hand.point.up.left", "rear-buttons", on: true),
        toggle("motion", .messages, "Détecteur de mouvement de l'iPhone", "iphone.radiowaves.left.and.right", "motion", on: true),
        toggle("pstv", .messages, "Mode PlayStation TV", "tv", "pstv-mode", on: false, relaunch: true),
        toggle("shaderCount", .messages, "Afficher la préparation des effets", "text.bubble", "show-compile-shaders", on: false),
        toggle("compress", .messages, "Compresser les jeux installés", "arrow.down.right.and.arrow.up.left", "compress-games", on: false)
    ], footers: [
        .image: "Si un jeu rame, baisse d'abord la définition. « Effets d'écran exacts » corrige des reflets ou des ombres absents dans certains jeux, mais coûte cher. Le rendu CRT n'existe pas pour la PS Vita : il donne le même résultat que « Lissé ». Quand un réglage n'est lu qu'au lancement, Rétrova propose de relancer le jeu.",
        .speed: "« 60 images/s » ne marche que dans certains jeux et peut accélérer les autres. « Processeur optimisé » et « Partage de la mémoire » : à changer seulement si un jeu plante ou reste noir.",
        .messages: "« Mode PlayStation TV » : L2, R2, L3 et R3 deviennent de vrais boutons, pour les jeux prévus pour elle. « Compresser les jeux installés » s'applique à l'installation d'un jeu et fait gagner de la place."
    ], render: { filter in
        [EngineValue(file: 0, section: "", key: "filter", kind: .string, value: filter == "sharp" ? "Nearest" : "Bilinear")]
    })
}
