import SwiftUI

/// Réglages › Bibliothèque › Identifier les jeux : retrouve le vrai nom (et la vraie console, pour les consoles
/// jumelles) de chaque jeu par son empreinte, à la demande, sur toute la bibliothèque, une console ou un dossier.
/// Les fichiers ne sont ni renommés ni déplacés ; les noms trouvés servent à Rétrova, au scraper et à ES-DE.
struct IdentifySettingsPage: View {
    @EnvironmentObject private var library: GameLibrary
    @ObservedObject private var identifier = GameIdentifier.shared
    @State private var scopeConsole = "all"
    @State private var scopeFolder = ""
    @AppStorage("retrova.identify.redo") private var redo = false

    var body: some View {
        SettingsPage(title: "Identifier les jeux", sections: sections)
            .onChange(of: identifier.running) { running in
                // Les titres sont recalculés à la relecture de la bibliothèque (rapide : dossiers inchangés)
                if !running { library.refresh() }
            }
    }

    private var eligible: [Game] { GameIdentifier.eligible(library.games) }

    private func consoleGames(_ console: Console) -> [Game] { GameIdentifier.eligible(library.games(for: console)) }

    private var folders: [String] {
        guard scopeConsole != "all", let console = Console(rawValue: scopeConsole) else { return [] }
        var names = Set<String>()
        for game in consoleGames(console) {
            let relative = ESDE.relativePath(game)
            if let slash = relative.firstIndex(of: "/") { names.insert(String(relative[..<slash])) }
        }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var selection: [Game] {
        var games: [Game]
        if scopeConsole == "all" { games = eligible }
        else if let console = Console(rawValue: scopeConsole) { games = consoleGames(console) }
        else { games = [] }
        if !scopeFolder.isEmpty, scopeConsole != "all" {
            games = games.filter { ESDE.relativePath($0).hasPrefix(scopeFolder + "/") }
        }
        return games
    }

    private var sections: [SettingSection] {
        var run: [SettingItem] = []
        if identifier.running {
            run.append(SettingItem(id: "progress", title: "En cours : \(identifier.done) / \(identifier.total)",
                                   subtitle: identifier.currentTitle, icon: "arrow.triangle.2.circlepath",
                                   progress: identifier.fraction,
                                   kind: .info("\(identifier.identified) trouvé\(identifier.identified > 1 ? "s" : "")")))
            run.append(SettingItem(id: "counts", title: "\(identifier.unknown) inconnu\(identifier.unknown > 1 ? "s" : "")",
                                   subtitle: "\(identifier.skipped) ignoré\(identifier.skipped > 1 ? "s" : "") (iCloud, trop gros, illisible)",
                                   icon: "questionmark.circle", kind: .info("")))
            run.append(SettingItem(id: "stop", title: "Arrêter", icon: "stop.circle", kind: .destructive { identifier.cancel() }))
        } else {
            let games = selection
            let todo = redo ? games.count : games.filter { IdentificationStore.shared.record(forKey: $0.key) == nil }.count
            run.append(SettingItem(id: "start", title: "Identifier \(todo) jeu\(todo > 1 ? "x" : "")",
                                   subtitle: games.count == todo ? nil : "\(games.count - todo) déjà identifié\(games.count - todo > 1 ? "s" : "")",
                                   icon: "play.circle", enabled: todo > 0, kind: .run { identifier.run(games, redo: redo) }))
            if let summary = identifier.summary {
                run.append(SettingItem(id: "summary", title: "Dernier passage", subtitle: summary, icon: "checkmark.circle", kind: .info("")))
            }
        }
        var scope: [SettingItem] = []
        let consoleOptions = [SettingOption(value: "all", label: "Toutes les consoles")]
            + library.consolesWithGames.filter { !consoleGames($0).isEmpty }.map {
                SettingOption(value: $0.rawValue, label: "\($0.name) (\(consoleGames($0).count))")
            }
        scope.append(SettingItem(id: "console", title: "Console", icon: "gamecontroller",
                                 enabled: !identifier.running,
                                 kind: .choice(consoleOptions, Binding(get: { scopeConsole }, set: { scopeConsole = $0; scopeFolder = "" }))))
        if !folders.isEmpty {
            let folderOptions = [SettingOption(value: "", label: "Tous les dossiers")] + folders.map { SettingOption(value: $0, label: $0) }
            scope.append(SettingItem(id: "folder", title: "Dossier", icon: "folder", enabled: !identifier.running,
                                     kind: .choice(folderOptions, Binding(get: { scopeFolder }, set: { scopeFolder = $0 }))))
        }
        scope.append(SettingItem(id: "redo", title: "Refaire aussi les jeux déjà identifiés",
                                 subtitle: "Utile après une mise à jour de la base", icon: "arrow.clockwise",
                                 enabled: !identifier.running, kind: .toggle($redo)))
        let known = IdentificationStore.shared.count
        return [
            SettingSection(id: "run", title: nil,
                           footer: "Rétrova calcule l'empreinte (CRC32) de chaque jeu et la compare à la base de référence No-Intro pour retrouver son vrai nom, sans toucher à tes fichiers. Consoles prises en charge : NES / Famicom, SNES, Game Boy / Color, GBA, Mega Drive, Master System, Game Gear, PC Engine, Neo Geo Pocket / Color. Les jeux restés dans iCloud doivent d'abord être téléchargés. Les noms apparaissent dans ES-DE après avoir fermé complètement Rétrova, puis l'avoir rouvert.",
                           items: run),
            SettingSection(id: "scope", title: "Quoi identifier", items: scope),
            SettingSection(id: "state", title: "Base",
                           footer: "Données : libretro-database (CC BY-SA 4.0), d'après les DAT de No-Intro.",
                           items: [
                SettingItem(id: "known", title: "Jeux déjà identifiés", icon: "checkmark.seal", kind: .info("\(known)")),
                SettingItem(id: "erase", title: "Oublier les identifications", icon: "trash",
                            enabled: known > 0 && !identifier.running,
                            kind: .destructive { IdentificationStore.shared.removeAll(); library.refresh() })
            ])
        ]
    }
}
