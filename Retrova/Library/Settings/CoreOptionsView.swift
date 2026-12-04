import SwiftUI

/// Options d'un moteur d'émulation, telles que le moteur les déclare, avec pour chacune :
/// sa valeur active, la valeur conseillée par Rétrova (s'il y en a une) et le choix du joueur.
/// Rien n'est réglé en cachette : tout ce que Rétrova applique est visible et modifiable ici.
struct CoreOption: Identifiable, Decodable {
    let key: String
    let label: String
    let values: [String]
    let current: String?
    let recommended: String?
    var id: String { key }
}

/// Lecture du catalogue écrit par RetrovaCore.m et choix du joueur (UserDefaults « retrova.coreopt.<moteur> »)
enum CoreOptionsStore {
    static func catalogURL(for core: EmulatorCore) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OptionsMoteurs", isDirectory: true)
            .appendingPathComponent(core.framework + ".json")
    }

    static func defaultsKey(for core: EmulatorCore) -> String { "retrova.coreopt." + core.framework }

    static func catalog(for core: EmulatorCore) -> [CoreOption] {
        guard let data = try? Data(contentsOf: catalogURL(for: core)) else { return [] }
        return (try? JSONDecoder().decode([CoreOption].self, from: data)) ?? []
    }

    static func userChoices(for core: EmulatorCore) -> [String: String] {
        UserDefaults.standard.dictionary(forKey: defaultsKey(for: core)) as? [String: String] ?? [:]
    }

    static func setChoice(_ value: String?, key: String, core: EmulatorCore) {
        var choices = userChoices(for: core)
        choices[key] = value
        UserDefaults.standard.set(choices, forKey: defaultsKey(for: core))
    }

    static func resetAll(core: EmulatorCore) {
        UserDefaults.standard.removeObject(forKey: defaultsKey(for: core))
    }
}

/// Écran « Toutes les options du moteur », pilotable à la manette (gauche / droite changent la valeur)
struct CoreOptionsPage: View {
    let core: EmulatorCore
    @State private var options: [CoreOption] = []
    @State private var choices: [String: String] = [:]

    var body: some View {
        SettingsPage(title: "Options de \(core.displayName)", sections: sections)
            .onAppear(perform: reload)
    }

    private var sections: [SettingSection] {
        guard !options.isEmpty else {
            return [SettingSection(id: "empty", footer: "Lance un jeu une première fois avec \(core.displayName) : ses options apparaîtront ici.", items: [])]
        }
        var list = [
            SettingSection(id: "legend",
                           footer: "« Réglé par Rétrova » : valeur conseillée. « Ton choix » : passe toujours avant. Les changements s'appliquent en relançant le jeu.",
                           items: options.map(item))
        ]
        if !choices.isEmpty {
            list.append(SettingSection(id: "reset", items: [
                SettingItem(id: "reset", title: "Revenir aux réglages conseillés", icon: "arrow.uturn.backward",
                            kind: .destructive { CoreOptionsStore.resetAll(core: core); reload() })
            ]))
        }
        return list
    }

    private func item(_ option: CoreOption) -> SettingItem {
        let userValue = choices[option.key]
        let binding = Binding<String>(
            get: { userValue ?? option.recommended ?? option.current ?? option.values.first ?? "" },
            set: { value in
                // Revenir à la valeur conseillée (ou d'origine) efface le choix du joueur
                let baseline = option.recommended ?? option.values.first
                CoreOptionsStore.setChoice(value == baseline ? nil : value, key: option.key, core: core)
                reload()
            })
        let subtitle: String?
        if userValue != nil {
            subtitle = "Ton choix"
        } else if let recommended = option.recommended {
            subtitle = "Réglé par Rétrova : \(recommended)"
        } else {
            subtitle = nil
        }
        return SettingItem(id: option.key, title: option.label, subtitle: subtitle,
                           icon: userValue != nil ? "person.fill" : (option.recommended != nil ? "wand.and.stars" : nil),
                           tint: userValue != nil ? DS.Palette.success : DS.Palette.accent,
                           kind: .choice(option.values.map { SettingOption(value: $0, label: $0) }, binding))
    }

    private func reload() {
        options = CoreOptionsStore.catalog(for: core)
        choices = CoreOptionsStore.userChoices(for: core)
    }
}
