import SwiftUI

/// Réglages › Bibliothèque › Doublons et hacks : repère les jeux en double (même identité reconnue par « Identifier les jeux »)
/// et les versions modifiées (hacks, traductions, mauvais dumps), puis supprime ce que l'utilisateur a coché, après confirmation.
/// La liste est affichée par console et par pages : une bibliothèque de milliers de jeux ne peut pas être dessinée d'un coup.
struct CleanupSettingsPage: View {
    @EnvironmentObject private var library: GameLibrary
    @State private var plan: CleanupPlan?
    @State private var selected = Set<String>()
    enum Action { case delete, move, copy }
    @State private var action: Action?
    @State private var analysing = false
    @State private var deleting = false
    @State private var deleted = 0
    @State private var deleteTotal = 0
    @State private var result: String?
    @State private var browseConsole = "all"
    @State private var page = 0
    private static let pageSize = 25
    private static let hackLimit = 60

    var body: some View {
        SettingsPage(title: "Doublons et hacks", sections: sections)
            .confirmationDialog(dialogTitle, isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }), titleVisibility: .visible) {
                if let chosen = action {
                    Button(chosen == .delete ? "Supprimer" : chosen == .move ? "Déplacer" : "Copier",
                           role: chosen == .delete ? .destructive : nil) { perform(chosen) }
                }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text(action == .delete
                     ? "iCloud les garde 30 jours dans « Supprimés récemment » (Fichiers › iCloud Drive). La liste est notée dans nettoyage_rapport.txt."
                     : "Rangés dans Fichiers › Rétrova › Doublons et hacks, par console puis par catégorie (Doublons, Hacks, Inconnus numérotés). La liste est notée dans nettoyage_rapport.txt.")
            }
    }

    private var dialogTitle: String {
        let n = selected.count
        let files = "\(n) fichier\(n > 1 ? "s" : "")"
        switch action {
        case .delete: return "Supprimer \(files) ?"
        case .move: return "Déplacer \(files) dans Rétrova ?"
        case .copy: return "Copier \(files) dans Rétrova ?"
        case nil: return ""
        }
    }

    private func toggle(_ game: Game, title: String, subtitle: String?) -> SettingItem {
        SettingItem(id: game.key, title: title, subtitle: subtitle, icon: "trash",
                    kind: .toggle(Binding(get: { selected.contains(game.key) },
                                          set: { if $0 { selected.insert(game.key) } else { selected.remove(game.key) } })))
    }

    private func size(_ game: Game) -> String { ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file) }

    private var selectedGames: [Game] {
        guard let plan else { return [] }
        let all: [Game] = plan.groups.flatMap { $0.removals } + plan.hacks.map { $0.game } + plan.suspects
        return all.filter { selected.contains($0.key) }
    }

    private func visible(_ group: CleanupGroup) -> Bool { browseConsole == "all" || group.kept.console.rawValue == browseConsole }

    private var sections: [SettingSection] {
        var out: [SettingSection] = []
        var head: [SettingItem] = []
        if deleting {
            head.append(SettingItem(id: "working", title: "En cours : \(deleted) / \(deleteTotal)", icon: "hourglass",
                                    progress: deleteTotal == 0 ? 0 : Double(deleted) / Double(deleteTotal), kind: .info("")))
        } else if analysing {
            head.append(SettingItem(id: "analysing", title: "Analyse en cours…", icon: "hourglass", kind: .info("")))
        } else {
            head.append(SettingItem(id: "analyse", title: plan == nil ? "Analyser la bibliothèque" : "Analyser de nouveau",
                                    subtitle: "Ne supprime rien : tu vois la liste et tu coches", icon: "magnifyingglass",
                                    kind: .run { analyse() }))
        }
        if let result { head.append(SettingItem(id: "result", title: "Dernier nettoyage", subtitle: result, icon: "checkmark.circle", kind: .info(""))) }
        out.append(SettingSection(id: "head", title: nil,
                                  footer: "Lance d'abord « Identifier les jeux » sur Toutes les consoles : seuls les jeux identifiés peuvent être repérés en double. Un doublon a la même identité qu'un autre fichier ; Rétrova garde l'exemplaire vérifié par son empreinte, au nom propre. Les hacks sont repérés par les étiquettes du nom de fichier ((Hack), [h], [T+], [b]…).",
                                  items: head))
        guard let plan, !deleting, !analysing else { return out }

        let chosen = selectedGames
        let total = ByteCountFormatter.string(fromByteCount: chosen.reduce(0) { $0 + $1.size }, countStyle: .file)
        out.append(SettingSection(id: "summary", title: "Résultat",
                                  footer: plan.notLinked > 0 ? "\(plan.notLinked) fichier(s) hors des dossiers liés ne sont pas proposés (Rétrova ne les supprime pas d'ici)." : nil,
                                  items: [
            SettingItem(id: "counts", title: "\(plan.identified) jeux identifiés sur \(plan.examined)",
                        subtitle: "\(plan.groups.count) groupe\(plan.groups.count > 1 ? "s" : "") de doublons, \(plan.hacks.count) hack\(plan.hacks.count > 1 ? "s" : ""), \(plan.suspects.count) inconnu\(plan.suspects.count > 1 ? "s" : "") numéroté\(plan.suspects.count > 1 ? "s" : "") (probables hacks)",
                        icon: "doc.text.magnifyingglass", kind: .info("")),
            SettingItem(id: "move", title: "Déplacer la sélection dans Rétrova (\(chosen.count))",
                        subtitle: "\(total) rangés dans Fichiers › Rétrova › Doublons et hacks, par console", icon: "folder.badge.gearshape",
                        enabled: !chosen.isEmpty, kind: .run { action = .move }),
            SettingItem(id: "copy", title: "Copier la sélection dans Rétrova (\(chosen.count))",
                        subtitle: "Les originaux restent en place", icon: "doc.on.doc",
                        enabled: !chosen.isEmpty, kind: .run { action = .copy }),
            SettingItem(id: "delete", title: "Supprimer la sélection (\(chosen.count))", subtitle: "Libère \(total)", icon: "trash",
                        enabled: !chosen.isEmpty, kind: .destructive { action = .delete }),
            SettingItem(id: "none", title: "Tout décocher", icon: "square", enabled: !selected.isEmpty, kind: .run { selected = [] }),
            SettingItem(id: "safe", title: "Recocher les suggestions", subtitle: "Doublons vérifiés par empreinte et hacks marqués", icon: "checkmark.square",
                        kind: .run { selected = plan.preselected })
        ]))

        // Navigation : une console à la fois, par pages
        let consoleCounts = Dictionary(grouping: plan.groups, by: { $0.kept.console.rawValue }).mapValues { $0.count }
        var options = [SettingOption(value: "all", label: "Toutes les consoles (\(plan.groups.count))")]
        for (raw, count) in consoleCounts.sorted(by: { $0.key < $1.key }) {
            options.append(SettingOption(value: raw, label: "\(Console(rawValue: raw)?.name ?? raw) (\(count))"))
        }
        let shown = plan.groups.filter(visible)
        let pageCount = max(1, (shown.count + Self.pageSize - 1) / Self.pageSize)
        let current = min(page, pageCount - 1)
        let slice = shown.dropFirst(current * Self.pageSize).prefix(Self.pageSize)
        var nav: [SettingItem] = [
            SettingItem(id: "console", title: "Voir les doublons de", icon: "gamecontroller",
                        kind: .choice(options, Binding(get: { browseConsole }, set: { browseConsole = $0; page = 0 })))
        ]
        if pageCount > 1 {
            nav.append(SettingItem(id: "prev", title: "Page précédente", icon: "chevron.left", enabled: current > 0, kind: .run { page = current - 1 }))
            nav.append(SettingItem(id: "next", title: "Page suivante", subtitle: "Page \(current + 1) sur \(pageCount)", icon: "chevron.right",
                                   enabled: current < pageCount - 1, kind: .run { page = current + 1 }))
        }
        out.append(SettingSection(id: "nav", title: "Doublons",
                                  footer: "\(shown.count) groupe\(shown.count > 1 ? "s" : "") à cette console. Ce que tu coches ou décoches ici compte pour toute la sélection.",
                                  items: nav))

        for group in slice {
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

        let hacks = plan.hacks.filter { browseConsole == "all" || $0.game.console.rawValue == browseConsole }
        if !hacks.isEmpty {
            out.append(SettingSection(id: "hacks", title: "Hacks et versions modifiées",
                                      footer: hacks.count > Self.hackLimit
                                        ? "\(Self.hackLimit) affichés sur \(hacks.count) : choisis une console pour voir les autres. Repérés par le nom du fichier ; un jeu inconnu sans étiquette n'est jamais proposé."
                                        : "Repérés par le nom du fichier. Un jeu inconnu sans étiquette n'est jamais proposé.",
                                      items: hacks.prefix(Self.hackLimit).map {
                toggle($0.game, title: $0.game.fileName, subtitle: "\($0.tag) · \(size($0.game)) · \($0.game.console.name)")
            }))
        }
        let suspects = plan.suspects.filter { browseConsole == "all" || $0.console.rawValue == browseConsole }
        if !suspects.isEmpty {
            out.append(SettingSection(id: "suspects", title: "Inconnus numérotés (probables hacks)",
                                      footer: "Jeux que la base ne connaît pas et dont le nom commence par un numéro, comme les packs de hacks ou de traductions. Rien n'est coché d'avance : coche seulement ce que tu veux retirer. \(suspects.count > Self.hackLimit ? "\(Self.hackLimit) affichés sur \(suspects.count) : choisis une console pour voir les autres." : "")",
                                      items: suspects.prefix(Self.hackLimit).map {
                toggle($0, title: $0.fileName, subtitle: "Inconnu · \(size($0)) · \($0.console.name)")
            }))
        }
        return out
    }

    private func analyse() {
        analysing = true
        result = nil
        let games = library.games
        Task.detached(priority: .userInitiated) {
            let found = LibraryCleanup.analyse(games)
            await MainActor.run {
                plan = found
                selected = found.preselected
                browseConsole = "all"
                page = 0
                analysing = false
            }
        }
    }

    private func perform(_ chosen: Action) {
        let games = selectedGames
        guard !games.isEmpty else { return }
        let categories = plan?.categories ?? [:]
        deleting = true
        deleted = 0
        deleteTotal = games.count
        Task.detached(priority: .userInitiated) {
            var message: String
            switch chosen {
            case .delete:
                let outcome = LibraryCleanup.delete(games) { done in Task { @MainActor in deleted = done } }
                let removed = games.count - outcome.failed
                message = "\(removed) fichier\(removed > 1 ? "s" : "") supprimé\(removed > 1 ? "s" : ""), \(outcome.freed) libérés."
                if outcome.failed > 0 { message += " \(outcome.failed) n'ont pas pu être supprimés." }
                message += " Liste : nettoyage_rapport.txt"
            case .move, .copy:
                let outcome = LibraryCleanup.relocate(games, categories: categories, copy: chosen == .copy) { done in Task { @MainActor in deleted = done } }
                message = "\(outcome.done) jeu\(outcome.done > 1 ? "x" : "") \(chosen == .copy ? "copié" : "déplacé")\(outcome.done > 1 ? "s" : "") (\(outcome.size)) dans Fichiers › Rétrova › Doublons et hacks."
                if !outcome.failed.isEmpty { message += " \(outcome.failed.count) échec\(outcome.failed.count > 1 ? "s" : "") laissé\(outcome.failed.count > 1 ? "s" : "") en place." }
                message += " Liste : nettoyage_rapport.txt"
            }
            await MainActor.run {
                deleting = false
                plan = nil
                selected = []
                result = message
                library.refresh(full: true)
            }
        }
    }
}
