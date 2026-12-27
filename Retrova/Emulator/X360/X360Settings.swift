import Foundation

/// Réglages de XeniOS (Xenia) proposés dans Réglages › Xbox 360. Section et clé : noms du moteur dans sa configuration
/// (Documents › xenia › xenia-edge.config.toml). `needsRelaunch` : lu au lancement du jeu, Rétrova propose de relancer.
enum X360Settings {
    static let prefix = "retrova.xenios."

    private static func toggle(_ id: String, _ group: EngineSetting.Group, _ title: String, _ icon: String,
                               _ section: String, _ key: String, on: Bool, relaunch: Bool = false) -> EngineSetting {
        EngineSetting(id: id, group: group, title: title, icon: icon, section: section, key: key, kind: .bool,
                      defaultValue: on ? "true" : "false", prefix: prefix, needsRelaunch: relaunch)
    }

    private static func choice(_ id: String, _ group: EngineSetting.Group, _ title: String, _ icon: String, _ section: String,
                               _ key: String, _ options: [(String, String)], fallback: String, relaunch: Bool = false) -> EngineSetting {
        EngineSetting(id: id, group: group, title: title, icon: icon, section: section, key: key, kind: .string,
                      options: options.map { SettingOption(value: $0.0, label: $0.1) },
                      defaultValue: fallback, prefix: prefix, needsRelaunch: relaunch)
    }

    static let settings = EngineSettings(console: .xbox360, engineName: "XeniOS", prefix: prefix, all: [
        toggle("metalfx", .image, "Agrandissement MetalFX", "wand.and.stars", "Display", "metal_presenter_use_metalfx", on: false),
        choice("antialiasing", .image, "Lissage des contours", "circle.lefthalf.filled", "Display", "postprocess_antialiasing", [
            ("", "Comme le jeu"), ("fxaa", "FXAA"), ("fxaa_extreme", "FXAA renforcé")
        ], fallback: ""),
        choice("aniso", .image, "Filtrage des textures", "camera.filters", "GPU", "anisotropic_override", [
            ("-1", "Comme le jeu"), ("0", "Aucun (plus rapide)"), ("2", "2×"), ("3", "4×"), ("4", "8×"), ("5", "16×")
        ], fallback: "-1"),
        toggle("letterbox", .image, "Garder les proportions", "rectangle.ratio.16.to.9", "Display", "present_letterbox", on: true),
        toggle("asyncShaders", .image, "Effets préparés en arrière-plan", "square.stack.3d.up", "GPU", "async_shader_compilation", on: true, relaunch: true),
        toggle("storeShaders", .image, "Garder les effets préparés", "internaldrive", "GPU.Debug", "store_shaders", on: true, relaunch: true),
        toggle("readback", .image, "Effets d'écran exacts", "paintpalette", "GPU", "readback_resolve", on: true, relaunch: true),
        toggle("memoryState", .image, "Correction des images abîmées", "bandage", "GPU", "clear_memory_page_state", on: false, relaunch: true),
        toggle("halfPixel", .image, "Alignement des pixels d'origine", "scope", "GPU.Debug", "half_pixel_offset", on: true, relaunch: true),
        choice("limit", .speed, "Limite d'images", "metronome", "GPU", "framerate_limit", [
            ("0", "Comme le jeu"), ("30", "30 i/s"), ("60", "60 i/s")
        ], fallback: "0"),
        choice("occlusion", .speed, "Objets cachés", "eye.slash", "GPU", "occlusion_query", [
            ("fake", "Ignorés (le plus rapide)"), ("fast", "Rapide (conseillé)"), ("fast-alt", "Rapide, autre méthode"), ("strict", "Exact (le plus lent)")
        ], fallback: "fast", relaunch: true),
        toggle("pal50", .speed, "Mode 50 Hz (jeux européens)", "globe.europe.africa", "Console", "use_50Hz_mode", on: false, relaunch: true),
        choice("language", .messages, "Langue de la console", "character.bubble", "Console", "user_language", [
            ("4", "Français"), ("1", "Anglais"), ("5", "Espagnol"), ("3", "Allemand"), ("6", "Italien"), ("2", "Japonais")
        ], fallback: "4", relaunch: true),
        choice("sound", .messages, "Sortie du son", "speaker.wave.2", "APU", "apu", [
            ("phase", "Spatial (conseillé)"), ("sdl", "Stéréo simple")
        ], fallback: "phase", relaunch: true),
        choice("soundDecoder", .messages, "Décodeur du son", "waveform", "APU", "xma_decoder", [
            ("new", "Nouveau (conseillé)"), ("old", "Ancien"), ("master", "Celui de Xenia"), ("fake", "Aucun son décodé (dépannage)")
        ], fallback: "new", relaunch: true),
        choice("soundBuffer", .messages, "Réserve de son", "hourglass", "APU", "apu_max_queued_frames", [
            ("8", "Courte (moins de retard)"), ("16", "Moyenne"), ("32", "Longue"), ("64", "Très longue (moins de coupures)")
        ], fallback: "8", relaunch: true)
    ], footers: [
        .image: "Le moteur dessine en 720p, comme la console : il n'a pas de définition supérieure sur iPhone. « Agrandissement MetalFX » affine l'image sur ton écran. Si un jeu rame, coupe « Effets d'écran exacts » (certains reflets ou ombres peuvent manquer). Il n'y a pas de choix de rendu (net, CRT) sur Xbox 360 pour l'instant.",
        .speed: "Il n'y a pas d'avance rapide sur Xbox 360. Pour vérifier la vitesse : Réglages › Affichage en jeu › Afficher les statistiques.",
        .messages: "Son haché : allonge « Réserve de son ». Quand un réglage n'est lu qu'au lancement, Rétrova propose de relancer : la partie reprend à la dernière sauvegarde du jeu."
    ], render: { _ in [] }, iniSources: [
        EngineINISource(file: 0, url: X360Kit.home.appendingPathComponent("xenia-edge.config.toml"),
                        includes: { ["APU", "CPU", "Console", "Display", "GPU", "GPU.Debug", "Kernel", "General", "Metal"].contains($0) })
    ], rawNeedsRelaunch: true)
}
