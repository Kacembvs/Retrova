import SwiftUI

/// Réglages › Bibliothèque › Jeux mal rangés : liste les jeux qui se trouvent dans le dossier d'une autre console que la leur
/// (empreinte trouvée par « Identifier les jeux », ou en-tête du fichier pour la Neo Geo Pocket), puis déplace ceux que
/// l'utilisateur coche dans le bon dossier. À la demande seulement ; rien n'est supprimé, aucun fichier n'est écrasé.
struct MisplacedSettingsPage: View {
    @EnvironmentObject private var library: GameLibrary
    @State private var items: [MisplacedGame]?
    @State private var selected = Set<String>()
    @State private var searching = false
    @State private var moving = false
    @State private var moved = 0
    @State private var result: String?
    @State private var confirm = false
    @State private var browseConsole = "all"
    @State private var page = 0
    private static let pageSize = 40

    var body: some View {
        SettingsPage(title: "Jeux mal rangés", sections: sections)
            .confirmationDialog("Déplacer \(selected.count) jeu\(selected.count > 1 ? "x" : "") ?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Déplacer") { move() }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Chaque jeu est copié dans le dossier de sa console (dans la même source), vérifié, puis retiré de l'ancien dossier. La liste est notée dans nettoyage_rapport.txt. Ferme complètement Rétrova puis rouvre-le pour qu'ES-DE relise ses listes.")
            }
    }

    private func visible(_ list: [MisplacedGame]) -> [MisplacedGame] {
        browseConsole == "all" ? list : list.filter { $0.game.console.rawValue == browseConsole }
    }

    private var sections: [SettingSection] {
        var out: [SettingSection] = []
        var head: [SettingItem] = []
        if moving {
            head.append(SettingItem(id: "working", title: "En cours : \(moved) / \(selected.count)", icon: "hourglass",
                                    progress: selected.isEmpty ? 0 : Double(moved) / Double(selected.count), kind: .info("")))
        } else if searching {
            head.append(SettingItem(id: "searching", title: "Recherche en cours…", icon: "hourglass", kind: .info("")))
        } else {
            head.append(SettingItem(id: "search", title: items == nil ? "Chercher les jeux mal rangés" : "Chercher de nouveau",
                                    subtitle: "Ne déplace rien : tu vois la liste et tu coches", icon: "magnifyingglass", kind: .run { search() }))
        }
        if let result { head.append(SettingItem(id: "result", title: "Dernier rangement", subtitle: result, icon: "checkmark.circle", kind: .info(""))) }
        out.append(SettingSection(id: "head", title: nil,
                                  footer: "Compare le dossier de chaque jeu avec sa vraie console, trouvée par « Identifier les jeux » (lance-le d'abord sur Toutes les consoles) ou, pour la Neo Geo Pocket, par l'en-tête du fichier. C'est la console sous laquelle ES-DE les affiche.",
                                  items: head))
        guard let items, !moving, !searching else { return out }
        if items.isEmpty {
            out.append(SettingSection(id: "none", title: nil, items: [
                SettingItem(id: "ok", title: "Aucun jeu mal rangé", icon: "checkmark.seal", kind: .info(""))]))
            return out
        }
        let chosen = items.filter { selected.contains($0.id) }.count
        out.append(SettingSection(id: "summary", title: "Résultat", items: [
            SettingItem(id: "counts", title: "\(items.count) jeu\(items.count > 1 ? "x" : "") mal rangé\(items.count > 1 ? "s" : "")", icon: "doc.text.magnifyingglass", kind: .info("")),
            SettingItem(id: "move", title: "Déplacer la sélection (\(chosen))", subtitle: "Dans le dossier de leur console, même source",
                        icon: "folder.badge.gearshape", enabled: chosen > 0, kind: .run { confirm = true }),
            SettingItem(id: "none", title: "Tout décocher", icon: "square", enabled: chosen > 0, kind: .run { selected = [] }),
            SettingItem(id: "all", title: "Tout cocher", icon: "checkmark.square", kind: .run { selected = Set(items.map(\.id)) })
        ]))
        let counts = Dictionary(grouping: items, by: { $0.game.console.rawValue }).mapValues { $0.count }
        var options = [SettingOption(value: "all", label: "Toutes les consoles (\(items.count))")]
        for (raw, count) in counts.sorted(by: { $0.key < $1.key }) {
            options.append(SettingOption(value: raw, label: "\(Console(rawValue: raw)?.name ?? raw) (\(count))"))
        }
        let shown = visible(items)
        let pageCount = max(1, (shown.count + Self.pageSize - 1) / Self.pageSize)
        let current = min(page, pageCount - 1)
        var nav: [SettingItem] = [
            SettingItem(id: "console", title: "Voir les jeux de", icon: "gamecontroller",
                        kind: .choice(options, Binding(get: { browseConsole }, set: { browseConsole = $0; page = 0 })))
        ]
        if pageCount > 1 {
            nav.append(SettingItem(id: "prev", title: "Page précédente", icon: "chevron.left", enabled: current > 0, kind: .run { page = current - 1 }))
            nav.append(SettingItem(id: "next", title: "Page suivante", subtitle: "Page \(current + 1) sur \(pageCount)", icon: "chevron.right",
                                   enabled: current < pageCount - 1, kind: .run { page = current + 1 }))
        }
        out.append(SettingSection(id: "nav", title: "Jeux", footer: "\(shown.count) jeu\(shown.count > 1 ? "x" : "") à cette console. Ce que tu coches compte pour toute la sélection.", items: nav))
        let slice = shown.dropFirst(current * Self.pageSize).prefix(Self.pageSize)
        out.append(SettingSection(id: "list", title: nil, items: slice.map { item in
            SettingItem(id: item.id, title: item.game.fileName,
                        subtitle: "\(item.game.console.name) → \(item.target.name)", icon: "arrow.right.circle",
                        kind: .toggle(Binding(get: { selected.contains(item.id) },
                                              set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } })))
        }))
        return out
    }

    private func search() {
        searching = true
        result = nil
        let games = library.games
        Task.detached(priority: .userInitiated) {
            let found = LibraryMisplaced.find(games)
            await MainActor.run {
                items = found
                selected = []
                browseConsole = "all"
                page = 0
                searching = false
            }
        }
    }

    private func move() {
        let chosen = (items ?? []).filter { selected.contains($0.id) }
        guard !chosen.isEmpty else { return }
        moving = true
        moved = 0
        Task.detached(priority: .userInitiated) {
            let outcome = LibraryMisplaced.move(chosen) { done in Task { @MainActor in moved = done } }
            var message = "\(outcome.done) jeu\(outcome.done > 1 ? "x" : "") déplacé\(outcome.done > 1 ? "s" : "")."
            if !outcome.failed.isEmpty { message += " \(outcome.failed.count) échec\(outcome.failed.count > 1 ? "s" : "") laissé\(outcome.failed.count > 1 ? "s" : "") en place." }
            message += " Liste : nettoyage_rapport.txt. Ferme complètement Rétrova puis rouvre-le."
            await MainActor.run {
                moving = false
                items = nil
                selected = []
                result = message
                library.refresh(full: true)
            }
        }
    }
}
