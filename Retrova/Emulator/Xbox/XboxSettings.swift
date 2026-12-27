import Foundation

/// Réglages de xemu proposés dans Réglages › Xbox. Clés : celles que lit l'hôte (RetrovaXboxHost.mm).
/// `needsRelaunch` : lu au démarrage de la console ; modifié en jeu, Rétrova propose de relancer.
enum XboxSettings {
    static let prefix = "retrova.xemu."

    private static func toggle(_ id: String, _ group: EngineSetting.Group, _ title: String, _ icon: String, _ key: String,
                               on: Bool) -> EngineSetting {
        EngineSetting(id: id, group: group, title: title, icon: icon, section: "", key: key, kind: .bool,
                      defaultValue: on ? "true" : "false", prefix: prefix, needsRelaunch: true)
    }

    private static func choice(_ id: String, _ group: EngineSetting.Group, _ title: String, _ icon: String, _ key: String,
                               _ options: [(String, String)], fallback: String, relaunch: Bool = false) -> EngineSetting {
        EngineSetting(id: id, group: group, title: title, icon: icon, section: "", key: key, kind: .string,
                      options: options.map { SettingOption(value: $0.0, label: $0.1) },
                      defaultValue: fallback, prefix: prefix, needsRelaunch: relaunch)
    }

    private static let wide = toggle("widescreen", .image, "Écran large 16:9", "rectangle.ratio.16.to.9", "widescreen", on: true)
    static var widescreen: Bool { wide.isOn }

    static let settings = EngineSettings(console: .xbox, engineName: "xemu", prefix: prefix, all: [
        choice("scale", .image, "Définition", "square.resize", "scale", [
            ("1", "Native (640 × 480) — la plus rapide"), ("2", "×2"), ("3", "×3"), ("4", "×4")
        ], fallback: "1"),
        choice("picture", .image, "Place de l'image", "aspectratio", "picture", [
            ("0", "Entière"), ("1", "Étirée à tout l'écran"), ("2", "Agrandie (bords coupés)")
        ], fallback: "0"),
        wide,
        toggle("hd", .image, "Modes 480p et 720p", "sparkles.tv", "hd", on: true),
        toggle("hz60", .speed, "60 Hz dans les jeux européens", "metronome", "hz60", on: true),
        choice("language", .messages, "Langue de la console", "character.bubble", "language", [
            ("4", "Français"), ("1", "Anglais"), ("5", "Espagnol"), ("3", "Allemand"), ("6", "Italien"), ("9", "Portugais"), ("2", "Japonais")
        ], fallback: "4", relaunch: true),
        toggle("bootAnimation", .messages, "Animation de démarrage de la Xbox", "play.rectangle", "boot-animation", on: true),
        toggle("hrtf", .messages, "Son 3D au casque", "headphones", "hrtf", on: false),
        choice("memory", .messages, "Mémoire de la console", "memorychip", "memory", [
            ("64", "64 Mo (comme la console)"), ("128", "128 Mo (consoles de développement)")
        ], fallback: "64", relaunch: true)
    ], footers: [
        .image: "Définition et place de l'image changent tout de suite ; pour le reste, Rétrova propose de relancer le jeu. « Écran large » et « 480p et 720p » ne servent qu'aux jeux prévus pour. Il n'y a pas de choix de rendu (net, CRT) sur Xbox pour l'instant.",
        .speed: "Il n'y a pas d'avance rapide sur Xbox. Pour vérifier la vitesse : Réglages › Affichage en jeu › Afficher les statistiques.",
        .messages: "Un état de sauvegarde contient aussi le disque dur de la console : charger un ancien état efface ce que le jeu a sauvegardé lui-même depuis."
    ], render: { _ in [] })
}
