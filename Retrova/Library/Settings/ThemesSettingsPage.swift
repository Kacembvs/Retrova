import SwiftUI

/// Réglages › Thèmes ES-DE : les thèmes installés et ceux à télécharger (liste officielle d'ES-DE)
struct ThemesSettingsPage: View {
    @ObservedObject private var catalog = ThemeCatalog.shared
    @ObservedObject private var engine = ThemeEngine.shared
    @AppStorage(InterfacePreference.theme) private var theme = "linear"
    @State private var focused: String?
    @State private var slide = 0

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let page = SettingsPage(title: "Thèmes ES-DE", sections: sections) { focused = $0 }
            if landscape {
                HStack(spacing: 0) {
                    page
                    preview.frame(width: geo.size.width * 0.38)
                }
            } else {
                VStack(spacing: 0) {
                    preview.frame(height: min(220, geo.size.height * 0.3))
                    page
                }
            }
        }
        .onAppear { if catalog.entries.isEmpty { catalog.refresh() } }
    }

    /// Dossier du thème sous le curseur (ligne « catalog.x » ou « installed.x »)
    private var focusedFolder: String? {
        guard let id = focused else { return nil }
        for prefix in ["catalog.", "installed."] where id.hasPrefix(prefix) { return String(id.dropFirst(prefix.count)) }
        if id == "theme", let folder = ThemeEngine.selectedFolder { return folder }
        return nil
    }

    /// Aperçu du thème sous le curseur, sans avoir à l'ouvrir
    @ViewBuilder
    private var preview: some View {
        let folder = focusedFolder
        let entry = folder.flatMap { catalog.entry($0) }
        let shots = entry?.screenshots ?? []
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            if let entry, !shots.isEmpty, let shot = shots[slide % shots.count].url {
                RemoteImage(url: shot)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(shot)
                Text(entry.name + (shots.count > 1 ? "  ·  \(slide % shots.count + 1) / \(shots.count)" : ""))
                    .font(.headline).foregroundStyle(DS.Palette.textPrimary)
                if !entry.author.isEmpty {
                    Text("par \(entry.author)").font(.caption).foregroundStyle(DS.Palette.textSecondary)
                }
            } else {
                Text(folder == nil ? "Place le curseur sur un thème pour le voir ici." : "Pas d'aperçu pour ce thème.")
                    .font(.caption).foregroundStyle(DS.Palette.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(DS.Spacing.md)
        .background(DS.Palette.background)
        // Les captures du thème défilent toutes seules, toutes les trois secondes
        .task(id: folder) {
            slide = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.3)) { slide += 1 }
            }
        }
    }

    private var sections: [SettingSection] {
        let installed = engine.installed.keys.sorted()
        var result: [SettingSection] = [
            SettingSection(id: "current", title: "Thème de l'accueil et des listes",
                           footer: "Linear (Rétrova) est dessiné pour Rétrova. Les thèmes ES-DE sont lus par le moteur de thèmes de Rétrova, comme dans ES-DE : certains éléments rares (animations, badges) ne sont pas encore dessinés.",
                           items: [
                SettingItem(id: "theme", title: "Thème utilisé", icon: "paintbrush", kind: .choice(
                    [SettingOption(value: "linear", label: "Linear (Rétrova)"), SettingOption(value: "classic", label: "Rétrova classique")]
                        + installed.map { SettingOption(value: ThemeEngine.themeValue($0), label: engine.installed[$0]?.themeName ?? $0) },
                    $theme))
            ])
        ]
        if !installed.isEmpty {
            result.append(SettingSection(id: "installed", title: "Installés", footer: "Rangés dans Fichiers › Rétrova › themes, comme dans ES-DE.",
                                         items: installed.map { folder in
                SettingItem(id: "installed." + folder, title: engine.installed[folder]?.themeName ?? folder,
                            subtitle: theme == ThemeEngine.themeValue(folder) ? "Utilisé" : nil,
                            icon: "checkmark.circle", preview: catalog.entry(folder)?.screenshots.first?.url,
                            kind: .link(.esdeTheme(folder)))
            }))
        }
        var download: [SettingItem] = []
        if catalog.loading {
            download.append(SettingItem(id: "loading", title: "Chargement de la liste…", icon: "arrow.down.circle", kind: .info("")))
        } else if let error = catalog.listError {
            download.append(SettingItem(id: "retry", title: "Réessayer", subtitle: error, icon: "arrow.clockwise", kind: .run { catalog.refresh() }))
        }
        for entry in catalog.entries where engine.installed[entry.reponame] == nil {
            var subtitle = entry.author.isEmpty ? "" : "par \(entry.author)"
            if entry.newEntry { subtitle += subtitle.isEmpty ? "Nouveau" : " · nouveau" }
            if catalog.status[entry.reponame] == .downloading { subtitle = "Téléchargement…" }
            download.append(SettingItem(id: "catalog." + entry.reponame, title: entry.name, subtitle: subtitle,
                                        icon: "arrow.down.circle", preview: entry.screenshots.first?.url,
                                        kind: .link(.esdeTheme(entry.reponame))))
        }
        result.append(SettingSection(id: "download", title: "Télécharger",
                                     footer: "Liste officielle des thèmes d'ES-DE. Chaque thème garde la licence de son auteur (souvent pour un usage non commercial) ; elle est dans son dossier.",
                                     items: download))
        return result
    }
}

/// Un thème : aperçus, téléchargement ou mise à jour, et ses réglages (variante, palette, police, format)
struct ThemeDetailPage: View {
    let folder: String
    @ObservedObject private var catalog = ThemeCatalog.shared
    @ObservedObject private var engine = ThemeEngine.shared
    @AppStorage(InterfacePreference.theme) private var theme = "linear"
    @State private var variant = ""
    @State private var colorScheme = ""
    @State private var fontSize = ""
    @State private var aspectRatio = ""
    @State private var shot = "0"

    private var shots: [ThemeCatalog.Screenshot] { catalog.entry(folder)?.screenshots ?? [] }
    private var shotIndex: Int { min(max(0, Int(shot) ?? 0), max(0, shots.count - 1)) }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            if shots.isEmpty {
                SettingsPage(title: title, sections: sections)
            } else if landscape {
                HStack(spacing: 0) {
                    SettingsPage(title: title, sections: sections)
                    gallery.frame(width: geo.size.width * 0.45)
                }
            } else {
                VStack(spacing: 0) {
                    gallery.frame(height: min(260, geo.size.height * 0.34))
                    SettingsPage(title: title, sections: sections)
                }
            }
        }
        .onAppear(perform: loadChoices)
    }

    /// Captures du thème, une à la fois : ‹ › au doigt, ou la ligne « Captures » à la manette
    private var gallery: some View {
        let index = shotIndex
        return VStack(spacing: DS.Spacing.xs) {
            RemoteImage(url: shots[index].url)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(index)
            HStack {
                Button { shot = String((index - 1 + shots.count) % shots.count) } label: { Image(systemName: "chevron.left.circle.fill") }
                Spacer()
                Text(shots[index].caption.isEmpty ? "\(index + 1) / \(shots.count)" : "\(shots[index].caption)  ·  \(index + 1) / \(shots.count)")
                    .font(.caption).foregroundStyle(DS.Palette.textSecondary).lineLimit(1)
                Spacer()
                Button { shot = String((index + 1) % shots.count) } label: { Image(systemName: "chevron.right.circle.fill") }
            }
            .font(.title2)
            .foregroundStyle(DS.Palette.textPrimary)
        }
        .padding(DS.Spacing.md)
        .background(DS.Palette.background)
    }

    private var title: String { engine.installed[folder]?.themeName ?? catalog.entry(folder)?.name ?? folder }
    private var caps: ThemeCapabilities? { engine.installed[folder] }

    private func loadChoices() {
        let defaults = UserDefaults.standard
        variant = defaults.string(forKey: ThemeEngine.variantKey + "." + folder) ?? caps?.variants.first?.name ?? ""
        colorScheme = defaults.string(forKey: ThemeEngine.colorSchemeKey + "." + folder) ?? caps?.colorSchemes.first?.name ?? ""
        fontSize = defaults.string(forKey: ThemeEngine.fontSizeKey + "." + folder) ?? caps?.fontSizes.first ?? ""
        aspectRatio = defaults.string(forKey: ThemeEngine.aspectRatioKey + "." + folder) ?? "automatic"
    }

    /// Choix enregistré pour ce thème, puis thème relu
    private func binding(_ value: Binding<String>, _ key: String) -> Binding<String> {
        Binding(get: { value.wrappedValue }, set: { newValue in
            value.wrappedValue = newValue
            UserDefaults.standard.set(newValue, forKey: key + "." + folder)
            ThemeEngine.shared.invalidate()
        })
    }

    private var sections: [SettingSection] {
        let entry = catalog.entry(folder)
        let installed = caps != nil
        let downloading = catalog.status[folder] == .downloading
        var actions: [SettingItem] = []
        if case .failed(let message) = catalog.status[folder] {
            actions.append(SettingItem(id: "error", title: "Échec", subtitle: message, icon: "exclamationmark.triangle", kind: .info("")))
        }
        if installed {
            if theme == ThemeEngine.themeValue(folder) {
                actions.append(SettingItem(id: "used", title: "Thème utilisé", icon: "checkmark.circle.fill", kind: .info("")))
                actions.append(SettingItem(id: "linear", title: "Revenir à Linear (Rétrova)", icon: "arrow.uturn.backward", kind: .run { theme = "linear" }))
            } else {
                actions.append(SettingItem(id: "use", title: "Utiliser ce thème", icon: "paintbrush", kind: .run { theme = ThemeEngine.themeValue(folder) }))
            }
            if let entry {
                actions.append(SettingItem(id: "update", title: downloading ? "Mise à jour…" : "Mettre à jour",
                                           icon: "arrow.triangle.2.circlepath", enabled: !downloading,
                                           kind: .run { catalog.download(entry, use: false) }))
            }
            actions.append(SettingItem(id: "delete", title: "Supprimer ce thème", icon: "trash", kind: .destructive { catalog.remove(folder) }))
        } else if let entry {
            actions.append(SettingItem(id: "download", title: downloading ? "Téléchargement…" : "Télécharger et utiliser",
                                       subtitle: entry.author.isEmpty ? nil : "Thème de \(entry.author)",
                                       icon: "arrow.down.circle", enabled: !downloading,
                                       kind: .run { catalog.download(entry, use: true) }))
        }
        if shots.count > 1 {
            actions.insert(SettingItem(id: "shots", title: "Captures du thème", subtitle: "◀ ▶ pour les faire défiler", icon: "photo.on.rectangle",
                                       kind: .choice(shots.indices.map { SettingOption(value: String($0), label: "\($0 + 1) / \(shots.count)") }, $shot)), at: 0)
        }
        var result = [SettingSection(id: "actions", title: nil, footer: entry.map { "Source : \($0.url)" }, items: actions)]
        guard let caps else { return result }
        var options: [SettingItem] = []
        if !caps.variants.isEmpty {
            options.append(SettingItem(id: "variant", title: "Variante", icon: "square.on.square", kind: .choice(
                caps.variants.map { SettingOption(value: $0.name, label: $0.label) }, binding($variant, ThemeEngine.variantKey))))
        }
        if !caps.colorSchemes.isEmpty {
            options.append(SettingItem(id: "colorScheme", title: "Palette de couleurs", icon: "paintpalette", kind: .choice(
                caps.colorSchemes.map { SettingOption(value: $0.name, label: $0.label) }, binding($colorScheme, ThemeEngine.colorSchemeKey))))
        }
        if !caps.fontSizes.isEmpty {
            options.append(SettingItem(id: "fontSize", title: "Taille du texte", icon: "textformat.size", kind: .choice(
                caps.fontSizes.map { SettingOption(value: $0, label: Self.fontSizeLabel($0)) }, binding($fontSize, ThemeEngine.fontSizeKey))))
        }
        if !caps.aspectRatios.isEmpty {
            options.append(SettingItem(id: "aspectRatio", title: "Format d'écran", icon: "aspectratio", kind: .choice(
                [SettingOption(value: "automatic", label: "Automatique")]
                    + caps.aspectRatios.filter { $0 != "automatic" }.map { SettingOption(value: $0, label: $0.replacingOccurrences(of: "_vertical", with: " (debout)")) },
                binding($aspectRatio, ThemeEngine.aspectRatioKey))))
        }
        if !options.isEmpty {
            result.append(SettingSection(id: "options", title: "Réglages du thème",
                                         footer: "Les mêmes réglages que dans ES-DE (Réglages de l'interface). Format automatique : celui qui colle le mieux à l'écran, couché ou debout.",
                                         items: options))
        }
        return result
    }

    static func fontSizeLabel(_ value: String) -> String {
        switch value {
        case "x-small": return "Très petite"
        case "small": return "Petite"
        case "medium": return "Moyenne"
        case "large": return "Grande"
        case "x-large": return "Très grande"
        default: return value
        }
    }
}
