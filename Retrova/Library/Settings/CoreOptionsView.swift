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

struct CoreOptionsView: View {
    let core: EmulatorCore
    @State private var options: [CoreOption] = []
    @State private var choices: [String: String] = [:]
    @State private var search = ""

    private var visible: [CoreOption] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return options }
        return options.filter { $0.label.localizedCaseInsensitiveContains(query) || $0.key.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        Form {
            if options.isEmpty {
                Section {
                    Text("Lance un jeu une première fois avec \(core.displayName) : ses options apparaîtront ici.")
                        .foregroundStyle(DS.Palette.textSecondary)
                }
            } else {
                Section {
                    Label("Réglé par Rétrova", systemImage: "wand.and.stars").foregroundStyle(DS.Palette.accent)
                    Label("Ton choix", systemImage: "person.fill").foregroundStyle(DS.Palette.success)
                } footer: {
                    Text("Chaque option montre la valeur utilisée au dernier lancement. Ton choix passe toujours avant le conseil de Rétrova ; il s'applique en relançant le jeu.")
                }
                Section {
                    ForEach(visible) { option in
                        row(option)
                    }
                }
                if !choices.isEmpty {
                    Section {
                        Button("Revenir aux réglages conseillés", role: .destructive) {
                            CoreOptionsStore.resetAll(core: core)
                            reload()
                        }
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Rechercher une option")
        .navigationTitle("Options de \(core.displayName)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
    }

    private func row(_ option: CoreOption) -> some View {
        let userValue = choices[option.key]
        let selection = Binding<String>(
            get: { userValue ?? option.recommended ?? option.current ?? option.values.first ?? "" },
            set: { value in
                // Revenir à la valeur conseillée (ou d'origine) efface le choix du joueur
                let baseline = option.recommended ?? option.values.first
                CoreOptionsStore.setChoice(value == baseline ? nil : value, key: option.key, core: core)
                reload()
            })
        return Picker(selection: selection) {
            ForEach(option.values, id: \.self) { Text($0).tag($0) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(option.label)
                if userValue != nil {
                    Label("Ton choix", systemImage: "person.fill").font(.caption2).foregroundStyle(DS.Palette.success)
                } else if let recommended = option.recommended {
                    Label("Réglé par Rétrova : \(recommended)", systemImage: "wand.and.stars")
                        .font(.caption2).foregroundStyle(DS.Palette.accent)
                }
            }
        }
        .accessibilityHint(option.key)
    }

    private func reload() {
        options = CoreOptionsStore.catalog(for: core)
        choices = CoreOptionsStore.userChoices(for: core)
    }
}
