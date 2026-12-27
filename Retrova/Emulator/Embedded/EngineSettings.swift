import Foundation

/// Réglage d'un moteur intégré (ARMSX2, Dolphin) proposé dans Réglages › console.
///
/// Transparence : chaque valeur par défaut est celle du moteur lui-même ; Rétrova n'écrit dans la
/// configuration du moteur que ce qui est listé ici, et l'affiche. Appliqué au lancement et en direct.
struct EngineSetting: Identifiable {
    /// Type de la valeur dans la configuration du moteur (même ordre que `retrova_ps2_set_setting`)
    enum Kind: Int32 { case int = 0, bool = 1, float = 2, string = 3 }
    /// Section de Réglages › console
    enum Group { case image, speed, messages }

    let id: String
    var group: Group = .image
    let title: String
    let icon: String
    /// Fichier de configuration (Dolphin : 0 = Dolphin.ini, 1 = GFX.ini ; ARMSX2 n'en a qu'un)
    var file: Int32 = 0
    let section: String
    let key: String
    let kind: Kind
    /// Choix proposés (vide pour un interrupteur)
    var options: [SettingOption] = []
    /// Valeur d'origine du moteur
    let defaultValue: String
    /// Valeurs écrites pour un interrupteur (ARMSX2 : « true », Dolphin : « True »)
    var onValue = "true"
    var offValue = "false"
    /// Préfixe des préférences du moteur (réglages appliqués en direct, sans relancer le jeu)
    let prefix: String
    /// Lu par le moteur au lancement du jeu seulement : modifié en jeu, Rétrova propose de relancer
    var needsRelaunch = false

    var storageKey: String { prefix + id }

    var value: String {
        get { UserDefaults.standard.string(forKey: storageKey) ?? defaultValue }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: storageKey) }
    }

    var isOn: Bool {
        get { value == onValue }
        nonmutating set { value = newValue ? onValue : offValue }
    }
}

/// Une valeur à écrire dans la configuration d'un moteur
struct EngineValue {
    let file: Int32
    let section: String
    let key: String
    let kind: EngineSetting.Kind
    let value: String
}

/// Réglages d'un moteur intégré : la liste affichée, plus le « Rendu » commun à toutes les consoles
/// (lissé / net / CRT) traduit dans les réglages du moteur.
struct EngineSettings {
    let console: Console
    /// Nom du moteur dans les réglages (« ARMSX2 », « Dolphin »)
    let engineName: String
    /// Préfixe des préférences (un réglage commençant ainsi s'applique en direct)
    let prefix: String
    let all: [EngineSetting]
    /// Explications affichées sous chaque section de réglages
    let footers: [EngineSetting.Group: String]
    /// Traduction du « Rendu » de Rétrova pour ce moteur
    let render: (_ filter: String) -> [EngineValue]
    /// Fichiers de configuration du moteur, lus pour « Toutes les options »
    var iniSources: [EngineINISource] = []
    /// « Toutes les options » : lues par le moteur au lancement du jeu seulement (Rétrova propose alors de relancer)
    var rawNeedsRelaunch = false
    /// Libellés en français et choix des réglages connus du moteur (clé : section|clé)
    var catalog: [String: EngineOptionInfo] = [:]

    func items(_ group: EngineSetting.Group) -> [EngineSetting] { all.filter { $0.group == group } }

    var renderFilter: String {
        UserDefaults.standard.string(forKey: SettingKey.filter(console)) ?? ConsoleSettingsPage.defaultFilter(console)
    }

    /// Le moteur sait-il changer de rendu (lissé / net / CRT) ? Sinon le choix n'est pas proposé
    var hasRender: Bool { !render("sharp").isEmpty }

    /// Valeurs à envoyer au moteur : réglages listés + rendu
    var values: [EngineValue] {
        all.map { EngineValue(file: $0.file, section: $0.section, key: $0.key, kind: $0.kind, value: $0.value) }
            + render(renderFilter) + rawValues
    }

    /// Oublie les choix du joueur : chaque réglage reprend la valeur d'origine du moteur
    func resetToDefaults() {
        all.forEach { UserDefaults.standard.removeObject(forKey: $0.storageKey) }
        UserDefaults.standard.removeObject(forKey: SettingKey.filter(console))
    }

    /// Réglages du moteur qui fait tourner cette console dans Rétrova, s'il y en a un
    static func forConsole(_ console: Console) -> EngineSettings? { console.embeddedEngine?.settings }
}
