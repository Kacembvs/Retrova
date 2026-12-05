import SwiftUI

/// Toutes les options d'un moteur intégré (ARMSX2, Dolphin), lues dans ses propres fichiers de configuration :
/// libellés en français pour les réglages connus, nom d'origine pour les autres ; rien n'est caché.
/// Les réglages déjà pilotés par Rétrova sont signalés et se règlent dans la page de la console.
struct EngineOptionsPage: View {
    let console: Console
    @State private var revision = 0

    private var engine: EngineSettings? { EngineSettings.forConsole(console) }

    var body: some View {
        SettingsPage(title: "Options de \(engine?.engineName ?? "")", sections: sections)
    }

    private var sections: [SettingSection] {
        _ = revision
        guard let engine else { return [] }
        let blocks = engine.rawSections()
        guard !blocks.isEmpty else {
            return [SettingSection(id: "empty", footer: "Lance un jeu une première fois avec \(engine.engineName) : ses réglages apparaîtront ici.", items: [])]
        }
        var list = blocks.enumerated().map { index, block in
            SettingSection(id: "s\(index)", title: Self.sectionTitle(block.section),
                           items: block.options.map { item($0, engine: engine) })
        }
        list.insert(SettingSection(id: "legend",
                                   footer: "Réglages d'origine de \(engine.engineName), tels qu'il les garde dans sa configuration. « Ton choix » passe toujours avant ; appliqué tout de suite, même en jeu. « Réglé par Rétrova » : à changer dans la page de la console.",
                                   items: []), at: 0)
        let changed = blocks.flatMap(\.options).contains { option in
            engine.rawOverrides[option.id].map { !Self.same($0, option.fileValue) } ?? false
        }
        if changed || engine.hasRawChanges && blocks.isEmpty {
            list.append(SettingSection(id: "reset", items: [
                SettingItem(id: "rawReset", title: "Revenir aux valeurs d'origine de \(engine.engineName)", icon: "arrow.uturn.backward",
                            kind: .destructive { engine.resetRaw(); revision += 1 })
            ]))
        }
        return list
    }

    private func item(_ option: EngineRawOption, engine: EngineSettings) -> SettingItem {
        let info = engine.catalog["\(option.section)|\(option.key)"]
        let title = info?.title ?? option.key
        let id = "raw.\(option.id)"
        if let managed = engine.managedTitle(option) {
            return SettingItem(id: id, title: title, subtitle: "Réglé par Rétrova (« \(managed) »)", kind: .info(engine.currentValue(option)))
        }
        let changed = engine.rawOverrides[option.id].map { !Self.same($0, option.fileValue) } ?? false
        let subtitle = changed ? "Ton choix · \(option.key)" : (info != nil ? option.key : nil)
        let value = engine.currentValue(option)
        if EngineSettings.isBool(value) {
            let binding = Binding<Bool>(
                get: { engine.currentValue(option).lowercased() == "true" },
                set: { on in engine.setRaw(option, to: EngineSettings.boolString(on, like: option.fileValue)); revision += 1 })
            return SettingItem(id: id, title: title, subtitle: subtitle, kind: .toggle(binding))
        }
        if let options = info?.options, !options.isEmpty {
            // Valeur actuelle toujours proposée, même absente de la liste connue
            let all = options.contains(where: { Self.same($0.value, value) }) ? options
                : options + [SettingOption(value: value, label: "\(value) (actuel)")]
            let binding = Binding<String>(
                get: { all.first(where: { Self.same($0.value, engine.currentValue(option)) })?.value ?? engine.currentValue(option) },
                set: { engine.setRaw(option, to: $0); revision += 1 })
            return SettingItem(id: id, title: title, subtitle: subtitle, kind: .choice(all, binding))
        }
        return SettingItem(id: id, title: title, subtitle: subtitle, kind: .info(value.isEmpty ? "—" : value))
    }

    /// « 2 » et « 2.000000 » désignent la même valeur dans les fichiers des moteurs
    private static func same(_ a: String, _ b: String) -> Bool {
        if let x = Double(a), let y = Double(b) { return x == y }
        return a == b
    }

    private static func sectionTitle(_ section: String) -> String {
        let names = [
            "EmuCore": "Système", "EmuCore/GS": "Graphismes", "EmuCore/Speedhacks": "Astuces de vitesse",
            "EmuCore/CPU": "Processeur", "EmuCore/CPU/Recompiler": "Recompilateurs", "EmuCore/Gamefixes": "Corrections de jeux",
            "EmuCore/Profiler": "Profilage", "EmuCore/Debugger": "Débogage", "EmuCore/Folders": "Dossiers",
            "Framerate": "Vitesse", "SPU2/Output": "Son", "SPU2/Mixing": "Mixage du son",
            "Core": "Système", "DSP": "Son", "Hardware": "Matériel", "Settings": "Graphismes",
            "Enhancements": "Améliorations", "Hacks": "Astuces de vitesse"
        ]
        return names[section] ?? section
    }
}
