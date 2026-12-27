import Foundation

/// Réglages d'ARMSX3 (RPCS3) proposés dans Réglages › PlayStation 3, valeurs d'origine du moteur par défaut.
/// Section et clé : noms du moteur dans sa configuration (Documents › rpcs3 › config.yml).
enum PS3Settings {
    static let prefix = "retrova.armsx3."

    static let settings = EngineSettings(console: .ps3, engineName: "ARMSX3", prefix: prefix, all: [
        EngineSetting(id: "scale", title: "Définition", icon: "square.resize", section: "Video", key: "Resolution Scale",
                      kind: .int, options: [
                        SettingOption(value: "50", label: "Réduite (360p) — la plus rapide"),
                        SettingOption(value: "75", label: "Moyenne (540p)"),
                        SettingOption(value: "100", label: "Native (720p)"),
                        SettingOption(value: "150", label: "×1,5 (1080p)")
                      ], defaultValue: "100", prefix: prefix),
        EngineSetting(id: "shaders", title: "Compilation des effets", icon: "wand.and.stars", section: "Video", key: "Shader Mode",
                      kind: .string, options: [
                        SettingOption(value: "Async Recompiler (multi-threaded)", label: "En arrière-plan (fluide)"),
                        SettingOption(value: "Legacy Recompiler (single-threaded)", label: "Au fur et à mesure (fidèle, saccades)")
                      ], defaultValue: "Async Recompiler (multi-threaded)", prefix: prefix, needsRelaunch: true),
        EngineSetting(id: "aniso", title: "Filtrage des textures", icon: "camera.filters", section: "Video",
                      key: "Anisotropic Filter Override", kind: .int, options: [
                        SettingOption(value: "0", label: "Comme le jeu"),
                        SettingOption(value: "4", label: "4×"),
                        SettingOption(value: "16", label: "16×")
                      ], defaultValue: "0", prefix: prefix),
        EngineSetting(id: "wcb", title: "Effets de couleur exacts", icon: "paintpalette", section: "Video", key: "Write Color Buffers",
                      kind: .bool, defaultValue: "false", prefix: prefix, needsRelaunch: true),
        // Réglage de Rétrova : correctifs livrés avec le moteur, pour le jeu lancé (apply_game_patches dans l'hôte)
        EngineSetting(id: "gameFixes", title: "Correctifs de jeux", icon: "bandage", section: "Retrova", key: "Game Fixes",
                      kind: .bool, defaultValue: "true", prefix: prefix, needsRelaunch: true),
        // Réglage de Rétrova, pas du moteur : lu par l'hôte (apply_title_fixes) au lancement de Call of Duty 3
        EngineSetting(id: "cod3Flicker", title: "Call of Duty 3 : éclairs rouges", icon: "bolt.trianglebadge.exclamationmark",
                      section: "Retrova", key: "Call of Duty 3 Flicker Fix", kind: .int, options: [
                        SettingOption(value: "0", label: "Aucune correction"),
                        SettingOption(value: "1", label: "Niveau 1 : réveils immédiats"),
                        SettingOption(value: "2", label: "Niveau 2 : attente éveillée (chauffe plus)"),
                        SettingOption(value: "3", label: "Niveau 3 : mémoire stricte (le plus lent)")
                      ], defaultValue: "1", prefix: prefix, needsRelaunch: true),
        EngineSetting(id: "limit", group: .speed, title: "Limite d'images", icon: "metronome", section: "Video", key: "Frame limit",
                      kind: .string, options: [
                        SettingOption(value: "Auto", label: "Automatique (comme la console)"),
                        SettingOption(value: "30", label: "30 i/s"),
                        SettingOption(value: "60", label: "60 i/s")
                      ], defaultValue: "Auto", prefix: prefix),
        EngineSetting(id: "spu", group: .speed, title: "Blocs du processeur Cell", icon: "cpu", section: "Core", key: "SPU Block Size",
                      kind: .string, options: [
                        SettingOption(value: "Safe", label: "Sûrs (conseillé)"),
                        SettingOption(value: "Mega", label: "Grands (plus rapide, moins sûr)")
                      ], defaultValue: "Safe", prefix: prefix, needsRelaunch: true),
        EngineSetting(id: "compatibleStates", group: .messages, title: "Favoriser les sauvegardes d'état", icon: "square.and.arrow.down",
                      section: "Savestate", key: "Compatible Savestate Mode", kind: .bool, defaultValue: "false", prefix: prefix, needsRelaunch: true)
    ], footers: [
        .image: "Si un jeu rame, baisse d'abord la définition. « Effets de couleur exacts » corrige des images noires ou incomplètes dans certains jeux, mais coûte cher. « Correctifs de jeux » corrige des blocages connus dans certains jeux : à couper seulement si un jeu marche moins bien avec. « Call of Duty 3 : éclairs rouges » ne concerne que ce jeu. Le rendu CRT n'existe pas encore pour la PS3 : il donne le même résultat que « Lissé ».",
        .speed: "Pour vérifier la vitesse : Réglages › Affichage en jeu › Afficher les statistiques. Il n'y a pas d'avance rapide sur PS3. « Blocs du processeur Cell » : ce réglage prend effet au prochain lancement et fait recompiler le jeu.",
        .messages: "Sauvegardes d'état PS3 : encore expérimentales, garde aussi celles du jeu. Si le moteur refuse d'en créer une, active « Favoriser les sauvegardes d'état », puis relance le jeu (un peu plus lent)."
    ], render: { filter in
        [EngineValue(file: 0, section: "Video", key: "Output Scaling Mode", kind: .string, value: filter == "sharp" ? "Nearest" : "Bilinear")]
    }, iniSources: [
        EngineINISource(file: 0, url: PS3Kit.home.appendingPathComponent("config.yml"),
                        includes: { $0 == "Core" || $0.hasPrefix("Video") || $0 == "Audio" || $0 == "Savestate" })
    ], catalog: [:])
}
