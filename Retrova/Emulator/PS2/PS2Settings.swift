import Foundation

/// Réglages d'ARMSX2 intégré proposés dans Réglages › PlayStation 2.
///
/// Transparence : chaque valeur par défaut est celle d'ARMSX2 lui-même ; Rétrova n'écrit dans la
/// configuration d'ARMSX2 que ce qui est listé ici, et l'affiche. Appliqués au lancement et en direct.
struct PS2Setting: Identifiable {
    /// Type de la valeur dans PCSX2-iOS.ini (même ordre que `retrova_ps2_set_setting`)
    enum Kind: Int32 { case int = 0, bool = 1, float = 2, string = 3 }
    /// Section de Réglages › PlayStation 2
    enum Group { case image, speed, messages }

    let id: String
    var group: Group = .image
    let title: String
    let icon: String
    /// Section et clé de la configuration de PCSX2
    let section: String
    let key: String
    let kind: Kind
    /// Choix proposés (vide pour un interrupteur)
    let options: [SettingOption]
    /// Valeur d'origine d'ARMSX2
    let defaultValue: String

    var storageKey: String { PS2Settings.prefix + id }

    var value: String {
        get { UserDefaults.standard.string(forKey: storageKey) ?? defaultValue }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: storageKey) }
    }
}

enum PS2Settings {
    /// Préfixe des préférences : réglages appliqués en direct, sans relancer le jeu
    static let prefix = "retrova.armsx2."
    static let trueValue = "true"
    static let falseValue = "false"

    static let all: [PS2Setting] = [
        // Vitesse : écrits explicitement (l'app ARMSX2 les écrit depuis son interface, absente ici).
        // Limiteur : 1 = vitesse de la vraie console (50 Hz PAL, 60 Hz NTSC), 10 = sans limite (valeur d'ARMSX2).
        PS2Setting(id: "limiter", group: .speed, title: "Vitesse du jeu", icon: "metronome", section: "Framerate", key: "NominalScalar",
                   kind: .float, options: [
                    SettingOption(value: "1", label: "Vraie vitesse de la console (conseillé)"),
                    SettingOption(value: "10", label: "Sans limite")
                   ], defaultValue: "1"),
        PS2Setting(id: "syncHost", group: .speed, title: "Caler sur l'écran de l'iPhone", icon: "display", section: "EmuCore/GS",
                   key: "SyncToHostRefreshRate", kind: .bool, options: [], defaultValue: falseValue),
        PS2Setting(id: "upscale", title: "Définition", icon: "square.resize", section: "EmuCore/GS", key: "upscale_multiplier",
                   kind: .float, options: [
                    SettingOption(value: "1", label: "Native (640 × 448)"),
                    SettingOption(value: "2", label: "×2 (1280 × 896)"),
                    SettingOption(value: "3", label: "×3 (1920 × 1344)"),
                    SettingOption(value: "4", label: "×4 (2560 × 1792)")
                   ], defaultValue: "1"),
        PS2Setting(id: "aspect", title: "Format d'image", icon: "aspectratio", section: "EmuCore/GS", key: "AspectRatio",
                   kind: .string, options: [
                    SettingOption(value: "Auto 4:3/3:2", label: "Automatique"),
                    SettingOption(value: "4:3", label: "4:3"),
                    SettingOption(value: "16:9", label: "16:9"),
                    SettingOption(value: "Stretch", label: "Plein écran (étiré)")
                   ], defaultValue: "Auto 4:3/3:2"),
        PS2Setting(id: "widescreen", title: "Correctifs écran large", icon: "rectangle.expand.vertical", section: "EmuCore",
                   key: "EnableWideScreenPatches", kind: .bool, options: [], defaultValue: falseValue),
        PS2Setting(id: "blending", title: "Précision des effets", icon: "wand.and.stars", section: "EmuCore/GS",
                   key: "accurate_blending_unit", kind: .int, options: [
                    SettingOption(value: "0", label: "Minimale"),
                    SettingOption(value: "1", label: "Basique"),
                    SettingOption(value: "2", label: "Moyenne"),
                    SettingOption(value: "3", label: "Haute"),
                    SettingOption(value: "4", label: "Complète"),
                    SettingOption(value: "5", label: "Maximale")
                   ], defaultValue: "1"),
        PS2Setting(id: "filter", title: "Filtrage des textures", icon: "camera.filters", section: "EmuCore/GS", key: "filter",
                   kind: .int, options: [
                    SettingOption(value: "0", label: "Aucun (pixels nets)"),
                    SettingOption(value: "2", label: "Comme la PS2"),
                    SettingOption(value: "1", label: "Lissé partout")
                   ], defaultValue: "2"),
        // Démarrage et messages d'ARMSX2 (en anglais, affichés par le moteur en haut à gauche)
        PS2Setting(id: "fastBoot", group: .messages, title: "Passer l'intro de la PS2", icon: "forward.end", section: "EmuCore",
                   key: "EnableFastBoot", kind: .bool, options: [], defaultValue: falseValue),
        PS2Setting(id: "osdMessages", group: .messages, title: "Messages d'ARMSX2 en jeu", icon: "text.bubble", section: "EmuCore/GS",
                   key: "OsdMessagesPos", kind: .int, options: [
                    SettingOption(value: "1", label: "Affichés"),
                    SettingOption(value: "0", label: "Masqués")
                   ], defaultValue: "1"),
        PS2Setting(id: "warnings", group: .messages, title: "Conseils sur les réglages", icon: "exclamationmark.bubble", section: "EmuCore",
                   key: "WarnAboutUnsafeSettings", kind: .bool, options: [], defaultValue: trueValue)
    ]

    /// Rendu choisi pour la PS2 (même réglage « Rendu » que les autres consoles : lissé, net ou CRT),
    /// traduit en réglages d'ARMSX2 : filtre d'affichage TV (TVShader) et lissage final (linear_present_mode)
    static let crtShader = "5"        // PresentShader::LOTTES_FILTER : télé cathodique (masque, balayage, courbure)
    static let noShader = "0"
    static let smoothPresent = "1"    // GSPostBilinearMode::BilinearSmooth
    static let sharpPresent = "0"     // GSPostBilinearMode::Off

    static func renderValues(filter: String) -> [(section: String, key: String, kind: PS2Setting.Kind, value: String)] {
        let shader = filter == "crt" ? crtShader : noShader
        let present = filter == "sharp" ? sharpPresent : smoothPresent
        return [("EmuCore/GS", "TVShader", .int, shader), ("EmuCore/GS", "linear_present_mode", .int, present)]
    }

    static var renderFilter: String {
        UserDefaults.standard.string(forKey: SettingKey.filter(.ps2)) ?? ConsoleSettingsPage.defaultFilter(.ps2)
    }

    /// Oublie les choix du joueur : chaque réglage reprend la valeur d'origine d'ARMSX2
    static func resetToDefaults() {
        all.forEach { UserDefaults.standard.removeObject(forKey: $0.storageKey) }
        UserDefaults.standard.removeObject(forKey: SettingKey.filter(.ps2))
    }

    /// Envoie tous les réglages au moteur puis les applique (au jeu en cours s'il y en a un)
    static func apply(_ api: PS2Kit.API) {
        let values = all.map { ($0.section, $0.key, $0.kind, $0.value) } + renderValues(filter: renderFilter)
        for (section, key, kind, value) in values {
            section.withCString { s in
                key.withCString { k in
                    value.withCString { v in api.setSetting(s, k, kind.rawValue, v) }
                }
            }
        }
        api.applySettings()
    }
}
