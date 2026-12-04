import Foundation

/// Réglages d'ARMSX2 intégré proposés dans Réglages › PlayStation 2 (valeurs d'origine d'ARMSX2 par défaut).
enum PS2Settings {
    static let prefix = "retrova.armsx2."
    private static let on = "true", off = "false"

    /// Rendu de Rétrova → ARMSX2 : filtre TV de PCSX2 (5 = Lottes, télé cathodique) et lissage final
    /// (linear_present_mode : 1 = lissé, 0 = aucun)
    private static let crtShader = "5", noShader = "0", smoothPresent = "1", sharpPresent = "0"

    static let settings = EngineSettings(console: .ps2, engineName: "ARMSX2", prefix: prefix, all: [
        // Vitesse : écrits explicitement (l'app ARMSX2 les écrit depuis son interface, absente ici).
        // Limiteur : 1 = vitesse de la vraie console (50 Hz PAL, 60 Hz NTSC), 10 = sans limite.
        EngineSetting(id: "limiter", group: .speed, title: "Vitesse du jeu", icon: "metronome", section: "Framerate",
                      key: "NominalScalar", kind: .float, options: [
                        SettingOption(value: "1", label: "Vraie vitesse de la console (conseillé)"),
                        SettingOption(value: "10", label: "Sans limite")
                      ], defaultValue: "1", prefix: prefix),
        EngineSetting(id: "syncHost", group: .speed, title: "Caler sur l'écran de l'iPhone", icon: "display",
                      section: "EmuCore/GS", key: "SyncToHostRefreshRate", kind: .bool, defaultValue: off, prefix: prefix),
        EngineSetting(id: "upscale", title: "Définition", icon: "square.resize", section: "EmuCore/GS", key: "upscale_multiplier",
                      kind: .float, options: [
                        SettingOption(value: "1", label: "Native (comme la PS2)"),
                        SettingOption(value: "2", label: "×2"),
                        SettingOption(value: "3", label: "×3"),
                        SettingOption(value: "4", label: "×4")
                      ], defaultValue: "1", prefix: prefix),
        EngineSetting(id: "aspect", title: "Format d'image", icon: "aspectratio", section: "EmuCore/GS", key: "AspectRatio",
                      kind: .string, options: [
                        SettingOption(value: "Auto 4:3/3:2", label: "Automatique"),
                        SettingOption(value: "4:3", label: "4:3"),
                        SettingOption(value: "16:9", label: "16:9"),
                        SettingOption(value: "Stretch", label: "Plein écran (étiré)")
                      ], defaultValue: "Auto 4:3/3:2", prefix: prefix),
        EngineSetting(id: "widescreen", title: "Correctifs écran large", icon: "rectangle.expand.vertical", section: "EmuCore",
                      key: "EnableWideScreenPatches", kind: .bool, defaultValue: off, prefix: prefix),
        EngineSetting(id: "blending", title: "Précision des effets", icon: "wand.and.stars", section: "EmuCore/GS",
                      key: "accurate_blending_unit", kind: .int, options: [
                        SettingOption(value: "0", label: "Minimale"),
                        SettingOption(value: "1", label: "Basique"),
                        SettingOption(value: "2", label: "Moyenne"),
                        SettingOption(value: "3", label: "Haute"),
                        SettingOption(value: "4", label: "Complète"),
                        SettingOption(value: "5", label: "Maximale")
                      ], defaultValue: "1", prefix: prefix),
        EngineSetting(id: "filter", title: "Filtrage des textures", icon: "camera.filters", section: "EmuCore/GS", key: "filter",
                      kind: .int, options: [
                        SettingOption(value: "0", label: "Aucun (pixels nets)"),
                        SettingOption(value: "2", label: "Comme la PS2"),
                        SettingOption(value: "1", label: "Lissé partout")
                      ], defaultValue: "2", prefix: prefix),
        // Démarrage et messages d'ARMSX2 (en anglais, affichés par le moteur en haut à gauche)
        EngineSetting(id: "fastBoot", group: .messages, title: "Passer l'intro de la PS2", icon: "forward.end", section: "EmuCore",
                      key: "EnableFastBoot", kind: .bool, defaultValue: off, prefix: prefix),
        EngineSetting(id: "osdMessages", group: .messages, title: "Messages d'ARMSX2 en jeu", icon: "text.bubble",
                      section: "EmuCore/GS", key: "OsdMessagesPos", kind: .int, options: [
                        SettingOption(value: "1", label: "Affichés"),
                        SettingOption(value: "0", label: "Masqués")
                      ], defaultValue: "1", prefix: prefix),
        EngineSetting(id: "warnings", group: .messages, title: "Conseils sur les réglages", icon: "exclamationmark.bubble",
                      section: "EmuCore", key: "WarnAboutUnsafeSettings", kind: .bool, defaultValue: on, prefix: prefix)
    ], footers: [
        .image: "Rendu CRT : télé cathodique d'époque (masque de phosphores, lignes de balayage, légère courbure). Valeurs d'origine d'ARMSX2 tant que tu n'y touches pas. Appliquées tout de suite, même en jeu. Définition : « Native » garde l'image telle que la PS2 la dessine (le plus souvent 640 × 448 en NTSC, 640 × 512 en PAL) ; ×2, ×3, ×4 la multiplient, plus belle mais plus lourde. Correctifs écran large : vrai 16:9 pour les jeux qui en ont un (à combiner avec le format 16:9). Précision des effets : plus haute, les effets (ombres, transparences) sont plus justes mais plus lourds ; ARMSX2 indique au lancement celle qu'il conseille pour le jeu. Filtrage : « Comme la PS2 » est le plus fidèle.",
        .speed: "Vraie vitesse : 50 images/s pour un jeu PAL (européen), 60 pour un jeu NTSC, comme sur la console. « Caler sur l'écran » accélère les jeux PAL d'environ 20 % pour suivre l'écran : laisse-le désactivé pour la vitesse d'origine. Pour vérifier : Réglages › Affichage en jeu › Afficher les statistiques, puis regarde « vitesse … % » en jeu (100 % = vitesse réelle).",
        .messages: "Intro de la PS2 : le logo et les tours de la console au lancement (réglage d'origine : affichée). Messages d'ARMSX2 : courtes infos en anglais en haut à gauche (correctifs actifs, état sauvegardé…). Conseils sur les réglages : ARMSX2 prévient quand un réglage diffère de ce qu'il recommande pour le jeu (filtrage des textures, précision des effets)."
    ], render: { filter in
        [EngineValue(file: 0, section: "EmuCore/GS", key: "TVShader", kind: .int, value: filter == "crt" ? crtShader : noShader),
         EngineValue(file: 0, section: "EmuCore/GS", key: "linear_present_mode", kind: .int,
                     value: filter == "sharp" ? sharpPresent : smoothPresent)]
    })
}
