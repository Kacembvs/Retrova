import SwiftUI

// MARK: - Sources de jeux

/// Dossiers et fichiers liés (jamais copiés), ajout d'une source, dossiers masqués
struct SourcesPage: View {
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var navigator: SettingsNavigator

    var body: some View {
        SettingsPage(title: "Mes sources de jeux", sections: sections)
    }

    private var sections: [SettingSection] {
        var list: [SettingSection] = []
        list.append(SettingSection(id: "linked", title: "Sources liées",
                                   footer: library.sources.isEmpty
                                       ? "Aucune source pour l'instant. Ajoute ton dossier de jeux : Rétrova les lira là où ils sont, sans copie."
                                       : "Retirer une source ne touche pas à tes fichiers : ils disparaissent seulement de Rétrova.",
                                   items: library.sources.map { source in
            SettingItem(id: "source-" + source.id, title: source.name,
                        subtitle: "\(source.kindLabel) · \(GameAccessibility.count(SourcePage.gameCount(source, in: library)))",
                        icon: source.isFile ? "doc.fill" : (source.console == nil ? "rectangle.stack.fill" : "folder.fill"),
                        kind: .link(.source(source.id)))
        }))
        list.append(SettingSection(id: "add", title: "Ajouter", items: [
            SettingItem(id: "addCollection", title: "Lier toute ma collection", subtitle: "Les dossiers de consoles sont reconnus",
                        icon: "link.badge.plus", kind: .run { navigator.folderImport = .init(console: nil) }),
            SettingItem(id: "addConsole", title: "Ajouter un dossier pour une console…", icon: "folder.badge.plus",
                        kind: .link(.addFolderForConsole))
        ]))
        let hidden = Array(library.hiddenFolders).sorted()
        if !hidden.isEmpty {
            list.append(SettingSection(id: "hidden", title: "Dossiers masqués", footer: "Touche un dossier pour l'afficher à nouveau.",
                                       items: hidden.map { path in
                SettingItem(id: "hidden-" + path, title: FolderName.display(URL(fileURLWithPath: path).lastPathComponent),
                            icon: "eye.slash", kind: .run { library.setHidden(false, folder: URL(fileURLWithPath: path)) })
            }))
        }
        return list
    }
}

/// Une source : console attribuée, retrait
struct SourcePage: View {
    let sourceID: String
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var navigator: SettingsNavigator

    static func gameCount(_ source: LinkedSource, in library: GameLibrary) -> Int {
        let path = source.url.standardizedFileURL.path
        return library.games.filter {
            $0.isLinked && ($0.url.standardizedFileURL.path == path || $0.url.standardizedFileURL.path.hasPrefix(path + "/"))
        }.count
    }

    private var source: LinkedSource? { library.sources.first { $0.id == sourceID } }

    var body: some View {
        SettingsPage(title: source?.name ?? "Source", sections: sections)
    }

    private var sections: [SettingSection] {
        guard let source else { return [] }
        var items: [SettingItem] = [
            SettingItem(id: "kind", title: source.kindLabel, icon: "info.circle",
                        kind: .info(GameAccessibility.count(Self.gameCount(source, in: library))))
        ]
        if !source.isFile {
            let consoleBinding = Binding<String>(
                get: { source.console?.rawValue ?? "auto" },
                set: { library.setConsole(Console(rawValue: $0), for: source) })
            let options = [SettingOption(value: "auto", label: "Automatique")]
                + Console.allCases.filter(\.available).map { SettingOption(value: $0.rawValue, label: $0.name) }
            items.append(SettingItem(id: "console", title: "Console", subtitle: "Automatique : chaque dossier de console est reconnu",
                                     icon: "slider.horizontal.3", kind: .choice(options, consoleBinding)))
        }
        return [
            SettingSection(id: "info", items: items),
            SettingSection(id: "remove", footer: "Tes fichiers ne sont pas touchés : ils disparaissent seulement de Rétrova.", items: [
                SettingItem(id: "remove", title: "Retirer cette source", icon: "link.badge.minus",
                            kind: .destructive {
                                library.unlink(source.url)
                                navigator.back()
                            })
            ])
        ]
    }
}

/// Choix de la console avant d'ajouter un dossier
struct AddFolderPage: View {
    @EnvironmentObject private var navigator: SettingsNavigator

    var body: some View {
        SettingsPage(title: "Dossier pour une console", sections: [
            SettingSection(id: "consoles", footer: "Choisis la console, puis le dossier qui contient ses jeux.",
                           items: Console.allCases.filter(\.available).map { console in
                SettingItem(id: console.rawValue, title: console.name, icon: console.symbol, tint: console.primaryColor, art: console,
                            kind: .run { navigator.folderImport = .init(console: console) })
            })
        ])
    }
}
