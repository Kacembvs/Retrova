import SwiftUI

/// Réglages › Bibliothèque › Doublons et hacks : repère les jeux en double (même identité reconnue par « Identifier les jeux »)
/// et les versions modifiées (hacks, traductions, mauvais dumps), puis supprime ce que l'utilisateur a coché, après confirmation.
struct CleanupSettingsPage: View {
    @EnvironmentObject private var library: GameLibrary
    @State private var plan: CleanupPlan?
    @State private var selected = Set<String>()
    @State private var confirming = false
    @State private var working = false
    @State private var result: String?

    var body: some View {
        SettingsPage(title: "Doublons et hacks", sections: sections)
            .confirmationDialog("Supprimer \(selected.count) fichier\(selected.count > 1 ? "s" : "") ?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) { deleteSelection() }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("iCloud les garde 30 jours dans « Supprimés récemment » (Fichiers › iCloud Drive). La liste est notée dans nettoyage_rapport.txt.")
            }
    }

    private var everyGame: [Game] { library.games }

    private func toggle(_ game: Game, title: String, subtitle: String?) -> SettingItem {
        SettingItem(id: game.key, title: title, subtitle: subtitle, icon: "trash",
                    kind: .toggle(Binding(get: { selected.contains(game.key) },
                                          set: { if $0 { selected.insert(game.key) } else { selected.remove(game.key) } })))
    }

    private func size(_ game: Game) -> String { ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file) }

    private var selectedGames: [Game] {
        guard let plan else { return [] }
        var all: [Game] = plan.groups.flatMap { $0.removals } + plan.hacks.map { $0.game }
        all = all.filter { selected.contains($0.key) }
        return all
    }

    private var sections: [SettingSection] {
        var out: [SettingSection] = []
        var head: [SettingItem] = []
        if working {
            head.append(SettingItem(id: "working", title: "Suppression en cours…", icon: "hourglass", kind: .info("")))
        } else {
            head.append(SettingItem(id: "analyse", title: plan == nil ? "Analyser la bibliothèque" : "Analyser de nouveau",
                                    subtitle: "Ne supprime rien : tu vois la liste et tu coches", icon: "magnifyingglass",
                                    kind: .run {
                let found = LibraryCleanup.analyse(everyGame)
                plan = found
                selected = found.preselected
                result = nil
            }))
        }
        if let result { head.append(SettingItem(id: "result", title: "Dernier nettoyage", subtitle: result, icon: "checkmark.circle", kind: .info(""))) }
        out.append(SettingSection(id: "head", title: nil,
                                  footer: "Lance d'abord « Identifier les jeux » sur Toutes les consoles : seuls les jeux identifiés peuvent être repérés en double. Un doublon a la même identité qu'un autre fichier ; Rétrova garde l'exemplaire vérifié par son empreinte, au nom propre. Les hacks sont repérés par les étiquettes du nom de fichier ((Hack), [h], [T+], [b]…).",
                                  items: head))
        guard let plan, !working else { return out }
        let chosen = selectedGames
        let total = ByteCountFormatter.string(fromByteCount: chosen.reduce(0) { $0 + $1.size }, countStyle: .file)
        out.append(SettingSection(id: "summary", title: "Résultat",
                                  footer: plan.notLinked > 0 ? "\(plan.notLinked) fichier(s) hors des dossiers liés ne sont pas proposés (Rétrova ne les supprime pas d'ici)." : nil,
                                  items: [
            SettingItem(id: "counts", title: "\(plan.identified) jeux identifiés sur \(plan.examined)",
                        subtitle: "\(plan.groups.count) groupe\(plan.groups.count > 1 ? "s" : "") de doublons, \(plan.hacks.count) hack\(plan.hacks.count > 1 ? "s" : "")",
                        icon: "doc.text.magnifyingglass", kind: .info("")),
            SettingItem(id: "delete", title: "Supprimer la sélection (\(chosen.count))", subtitle: "Libère \(total)", icon: "trash",
                        enabled: !chosen.isEmpty, kind: .destructive { confirming = true })
        ]))
        for group in plan.groups {
            var items = [SettingItem(id: group.id + ".keep", title: "Garde : \(group.kept.fileName)",
                                     subtitle: group.keptVerified ? "Empreinte vérifiée" : "Reconnu par le nom seulement",
                                     icon: "checkmark.circle", kind: .info(size(group.kept)))]
            for game in group.removals {
                items.append(toggle(game, title: game.fileName, subtitle: "Doublon · \(size(game)) · \(game.console.name)"))
            }
            out.append(SettingSection(id: group.id, title: group.title,
                                      footer: group.keptVerified ? nil : "Aucun exemplaire n'est vérifié par empreinte : rien n'est coché d'avance.",
                                      items: items))
        }
        if !plan.hacks.isEmpty {
            out.append(SettingSection(id: "hacks", title: "Hacks et versions modifiées",
                                      footer: "Repérés par le nom du fichier. Un jeu inconnu sans étiquette n'est jamais proposé.",
                                      items: plan.hacks.map { toggle($0.game, title: $0.game.fileName, subtitle: "\($0.tag) · \(size($0.game)) · \($0.game.console.name)") }))
        }
        return out
    }

    private func deleteSelection() {
        let games = selectedGames
        guard !games.isEmpty else { return }
        working = true
        Task.detached(priority: .userInitiated) {
            let freed = LibraryCleanup.delete(games)
            await MainActor.run {
                working = false
                plan = nil
                selected = []
                result = "\(games.count) fichier\(games.count > 1 ? "s" : "") supprimé\(games.count > 1 ? "s" : ""), \(freed) libérés. Liste : nettoyage_rapport.txt"
                library.refresh(full: true)
            }
        }
    }
}
