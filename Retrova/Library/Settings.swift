import SwiftUI

/// Clés des réglages (partagées avec RetrovaCore.m via NSUserDefaults).
enum SettingKey {
    static let resolution = "retrova.dc.resolution"
    static let widescreen = "retrova.dc.widescreen"
    static let language = "retrova.dc.language"
    static let useBIOS = "retrova.dc.useBIOS"
    static let textureFiltering = "retrova.dc.textureFiltering"
    static let controlsOpacity = "retrova.controls.opacity"
    static let controlsScale = "retrova.controls.scale"
    static let haptics = "retrova.controls.haptics"
    static let ps1BootLogo = "retrova.ps1.bootLogo"
    static let ps1HD = "retrova.ps1.hd"
    static let ps2Resolution = "retrova.ps2.resolution"
    static let showFPS = "retrova.showFPS"
    /// Région du BIOS des bornes Naomi / Atomiswave (lue par RetrovaCore.m)
    static let naomiRegion = "retrova.naomi.region"
    /// Cadence de Flycast : « accurate » (une image de la console par image affichée) ou « threaded »
    static let dcPacing = "retrova.dc.pacing"

    /// Contrôles tactiles : joystick à la place de la croix (la croix reste pilotée par le joystick)
    static func touchStick(_ console: Console) -> String { "retrova.touch.stick.\(console.rawValue)" }

    /// Rendu à l'écran d'une console : « smooth » (lissé), « sharp » (pixels nets) ou « crt »
    static func filter(_ console: Console) -> String { "retrova.filter.\(console.coreName)" }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: GameLibrary

    @AppStorage(SettingKey.controlsOpacity) private var opacity = 0.85
    @AppStorage(SettingKey.controlsScale) private var scale = 1.0
    @AppStorage(SettingKey.haptics) private var haptics = true
    @AppStorage(InterfacePreference.focusFeedback) private var focusFeedback = true
    @AppStorage(CHDConverter.autoConvertKey) private var autoCHD = true
    @AppStorage(SettingKey.showFPS) private var showFPS = false
    @AppStorage(GameLibrary.copyImportsKey) private var copyImports = false
    @State private var showBIOSImporter = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        SourcesView()
                    } label: {
                        Label {
                            VStack(alignment: .leading) {
                                Text("Mes sources de jeux")
                                Text(library.sources.isEmpty ? "Aucune pour l'instant" : "\(library.sources.count) source\(library.sources.count > 1 ? "s" : "") liée\(library.sources.count > 1 ? "s" : "")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "externaldrive.connected.to.line.below") }
                    }
                    Button { showBIOSImporter = true } label: {
                        Label("Ajouter mon dossier BIOS (tri automatique)", systemImage: "cpu")
                    }
                    Toggle(isOn: $copyImports) {
                        VStack(alignment: .leading) {
                            Text("Copier les jeux dans Rétrova")
                            Text("Désactivé (conseillé) : Rétrova lit tes jeux là où ils sont, sans les dupliquer")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Bibliothèque")
                }

                Section {
                    ForEach(Console.allCases.filter(\.available)) { console in
                        NavigationLink {
                            ConsoleSettingsView(console: console)
                        } label: {
                            HStack {
                                ConsoleEmblem(console: console, height: 20)
                                Spacer()
                                Text(ConsoleSettingsView.summary(console)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Consoles")
                } footer: {
                    Text("Image (lissée, nette ou CRT), définition, BIOS… propres à chaque console.")
                }

                Section {
                    Toggle(isOn: $autoCHD) {
                        VStack(alignment: .leading) {
                            Text("Convertir en CHD (jeux copiés)")
                            Text("Seulement si « Copier les jeux » est activé : zip, 7z, .cue + .bin, .gdi, .iso → un seul .chd")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        library.convertExistingToCHD()
                        dismiss()
                    } label: {
                        Label("Convertir les jeux copiés dans Rétrova", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                    .disabled(library.isImporting)
                    if !library.sources.isEmpty {
                        Button {
                            library.convertLinkedToCHD()
                            dismiss()
                        } label: {
                            Label("Convertir les jeux de mes sources", systemImage: "icloud.and.arrow.up")
                        }
                        .disabled(library.isImporting)
                    }
                } header: {
                    Text("Format CHD")
                } footer: {
                    Text("Les .cdi ne peuvent pas être convertis. Compte environ une minute par jeu. Sources liées : chaque jeu est téléchargé, converti, vérifié, puis le .chd remplace l'original (gardé 30 jours dans « Supprimés récemment » d'iCloud). Lance-le en Wi-Fi.")
                }

                Section {
                    Toggle(isOn: $showFPS) {
                        VStack(alignment: .leading) {
                            Text("Afficher les statistiques")
                            Text("Images par seconde, temps de calcul, résolution, moteur")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Affichage en jeu")
                }

                Section {
                    VStack(alignment: .leading) {
                        Text("Opacité : \(Int(opacity * 100)) %")
                        Slider(value: $opacity, in: 0.2...1.0)
                    }
                    VStack(alignment: .leading) {
                        Text("Taille : \(Int(scale * 100)) %")
                        Slider(value: $scale, in: 0.7...1.3)
                    }
                    Toggle("Vibrations", isOn: $haptics)
                } header: {
                    Text("Contrôles tactiles")
                } footer: {
                    Text("Tes propres logos de consoles : dépose psx.png, snes.png… dans Fichiers › Rétrova › Thèmes › logos.")
                }

                Section {
                    Toggle("Son et vibration au déplacement", isOn: $focusFeedback)
                } header: {
                    Text("Navigation dans l'app")
                } footer: {
                    Text("Manette : A valider, B retour, X favori, Y liste ou grille, L1 / R1 changer de console, bouton Home (ou Select + Start) menu.")
                }

                Section("À propos") {
                    LabeledContent("Version", value: "build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")
                }
            }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
            .fileImporter(isPresented: $showBIOSImporter, allowedContentTypes: [.folder, .item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { library.importBIOS(urls) }
            }
        }
    }
}

// MARK: - Réglages d'une console

struct ConsoleSettingsView: View {
    let console: Console
    @EnvironmentObject private var library: GameLibrary
    @AppStorage private var filter: String
    @AppStorage(SettingKey.resolution) private var dcResolution = "1280x960"
    @AppStorage(SettingKey.naomiRegion) private var naomiRegion = "Japan"
    @AppStorage(SettingKey.dcPacing) private var dcPacing = "accurate"
    @AppStorage private var touchStick: Bool
    @AppStorage(SettingKey.widescreen) private var widescreen = false
    @AppStorage(SettingKey.language) private var language = "French"
    @AppStorage(SettingKey.useBIOS) private var useBIOS = true
    @AppStorage(SettingKey.textureFiltering) private var textureFiltering = "0"
    @AppStorage(SettingKey.ps1BootLogo) private var ps1BootLogo = true
    @AppStorage(SettingKey.ps1HD) private var ps1HD = true
    @AppStorage(SettingKey.ps2Resolution) private var ps2Resolution = "1x"
    @AppStorage("retrova.ps1.beetleResolution") private var beetleResolution = "2x"
    @AppStorage("retrova.ps1.pgxp") private var pgxp = true
    @State private var showBIOSImporter = false
    @State private var coreRaw: String

    init(console: Console) {
        self.console = console
        _coreRaw = State(initialValue: console.core?.rawValue ?? "")
        _filter = AppStorage(wrappedValue: Self.defaultFilter(console), SettingKey.filter(console))
        _touchStick = AppStorage(wrappedValue: TouchLayout.defaultStick(console), SettingKey.touchStick(console))
    }

    static func defaultFilter(_ console: Console) -> String {
        [.dreamcast, .ps1, .ps2].contains(console) ? "smooth" : "sharp"
    }

    static func summary(_ console: Console) -> String {
        let value = UserDefaults.standard.string(forKey: SettingKey.filter(console)) ?? defaultFilter(console)
        return ["smooth": "Lissé", "sharp": "Net", "crt": "CRT"][value] ?? ""
    }

    /// Définition d'origine de chaque console (ce que « native » veut dire pour elle)
    private var nativeText: String {
        switch console {
        case .dreamcast, .naomi: return "640 × 480"
        case .ps1: return "320 × 240 (jusqu'à 640 × 480)"
        case .ps2: return "640 × 448"
        case .snes: return "256 × 224"
        case .megadrive: return "320 × 224"
        case .gba: return "240 × 160"
        case .neogeo, .cps1, .cps2: return "320 × 224"
        case .cps3: return "384 × 224"
        case .arcade: return "selon la borne"
        case .mastersystem: return "256 × 192"
        case .gamegear: return "160 × 144"
        case .gbc, .gb: return "160 × 144"
        case .n64: return "320 × 240"
        }
    }

    var body: some View {
        Form {
            if console.installedCores.count > 1 {
                Section {
                    Picker("Moteur", selection: $coreRaw) {
                        ForEach(console.installedCores) { core in
                            Text(core.displayName).tag(core.rawValue)
                        }
                    }
                    .onChange(of: coreRaw) { value in
                        UserDefaults.standard.set(value, forKey: Console.coreKey(console))
                    }
                } header: {
                    Text("Moteur d'émulation")
                } footer: {
                    Text(EmulatorCore(rawValue: coreRaw)?.summary ?? "")
                }
            }
            Section {
                Picker("Rendu", selection: $filter) {
                    Text("Lissé").tag("smooth")
                    Text("Net (pixels francs)").tag("sharp")
                    Text("CRT (télé cathodique)").tag("crt")
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Image")
            } footer: {
                Text("CRT : lignes de balayage, masque de phosphores et légère courbure, comme sur une télé d'époque. Idéal pour les consoles 2D. Définition d'origine de la \(console.name) : \(nativeText).")
            }

            Section {
                Toggle(isOn: $touchStick) {
                    VStack(alignment: .leading) {
                        Text("Joystick à la place de la croix")
                        Text("Sur l'écran tactile, déplace-toi avec un joystick, comme sur une manette.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Contrôles tactiles")
            }

            if let core = console.core {
                Section {
                    NavigationLink {
                        CoreOptionsView(core: core)
                    } label: {
                        Label("Toutes les options de \(core.displayName)", systemImage: "slider.horizontal.3")
                    }
                } footer: {
                    Text("Tout ce que Rétrova règle pour toi y est indiqué, et tu peux le changer.")
                }
            }

            switch console {
            case .dreamcast: dreamcastSections
            case .naomi: naomiSections
            case .ps1: ps1Sections
            case .ps2: ps2Sections
            default: EmptyView()
            }
        }
        .navigationTitle(console.name)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showBIOSImporter, allowedContentTypes: [.folder, .item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { library.importBIOS(urls) }
        }
    }

    @ViewBuilder
    private var dreamcastSections: some View {
        flycastRenderSection
        Section {
            biosStatus(found: library.hasBIOS ? ["dc_boot.bin"] : [])
            Toggle(isOn: $useBIOS) {
                VStack(alignment: .leading) {
                    Text("Démarrer avec mon BIOS")
                    Text("Animation et logo Dreamcast au lancement").font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(!library.hasBIOS)
        } header: {
            Text("BIOS")
        }
    }

    @ViewBuilder
    private var naomiSections: some View {
        flycastRenderSection
        Section {
            biosStatus(found: Storage.biosFiles(for: .naomi))
            Picker("Région de la borne", selection: $naomiRegion) {
                Text("Japon (conseillé)").tag("Japan")
                Text("USA").tag("USA")
                Text("Export").tag("Europe")
            }
        } header: {
            Text("BIOS")
        } footer: {
            Text("« ERROR 01 – This game is not acceptable by main board » : la région de la borne ne convient pas au jeu. Le Japon accepte presque tous les jeux Naomi et Atomiswave.")
        }
    }

    /// Rendu 3D de Flycast (Dreamcast, Naomi, Atomiswave)
    private var flycastRenderSection: some View {
        Section {
            Picker("Vitesse du jeu", selection: $dcPacing) {
                Text("Fidèle à la console (conseillé)").tag("accurate")
                Text("Performances (rendu en parallèle)").tag("threaded")
            }
            Picker("Définition", selection: $dcResolution) {
                Text("Native (640 × 480)").tag("640x480")
                Text("×2 (1280 × 960) — conseillé").tag("1280x960")
                Text("×3 (1920 × 1440)").tag("1920x1440")
                Text("×4 (2560 × 1920)").tag("2560x1920")
            }
            Toggle("Écran large 16:9", isOn: $widescreen)
            Picker("Filtrage des textures", selection: $textureFiltering) {
                Text("Par défaut").tag("0")
                Text("Pixels nets").tag("1")
                Text("Lissé").tag("2")
            }
            Picker("Langue de la console", selection: $language) {
                Text("Français").tag("French")
                Text("Anglais").tag("English")
                Text("Espagnol").tag("Spanish")
                Text("Allemand").tag("German")
                Text("Italien").tag("Italian")
                Text("Japonais").tag("Japanese")
            }
        } header: {
            Text("Rendu 3D")
        } footer: {
            Text("Vitesse fidèle : chaque image affichée correspond à exactement une image de la console, comme sur la vraie machine. « Performances » sépare le calcul et l'affichage : plus rapide sur les jeux lourds, mais la vitesse peut s'emballer.")
        }
    }

    @ViewBuilder
    private var ps1Sections: some View {
        if coreRaw == EmulatorCore.beetlePSX.rawValue {
            Section {
                Picker("Définition", selection: $beetleResolution) {
                    Text("Native (320 × 240)").tag("1x(native)")
                    Text("×2 — conseillé").tag("2x")
                    Text("×4").tag("4x")
                    Text("×8").tag("8x")
                }
                Toggle(isOn: $pgxp) {
                    VStack(alignment: .leading) {
                        Text("3D stable (PGXP)")
                        Text("Supprime les tremblements des polygones typiques de la PS1").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Rendu 3D (Beetle)")
            }
        } else {
            Section {
            Toggle(isOn: $ps1HD) {
                VStack(alignment: .leading) {
                    Text("Haute définition (×2)")
                    Text("La 3D passe en 640 × 480 et plus ; les décors 2D et les vidéos restent d'origine.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Rendu 3D")
        }
        }
        Section {
            biosStatus(found: library.ps1BIOS)
            Toggle(isOn: $ps1BootLogo) {
                VStack(alignment: .leading) {
                    Text("Logo PlayStation au démarrage")
                    Text("Écran Sony puis logo PlayStation, comme sur la console").font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(library.ps1BIOS.isEmpty)
        } header: {
            Text("BIOS")
        }
    }

    @ViewBuilder
    private var ps2Sections: some View {
        Section {
            Picker("Définition", selection: $ps2Resolution) {
                Text("Native (640 × 448) — conseillé").tag("1x")
                Text("×2 (1280 × 896)").tag("2x")
                Text("×4 (2560 × 1792)").tag("4x")
            }
        } header: {
            Text("Rendu 3D")
        } footer: {
            Text("La PS2 est très exigeante : garde la définition native tant que les jeux ne tournent pas à pleine vitesse. Aucun BIOS n'est nécessaire.")
        }
    }

    private func biosStatus(found: [String]) -> some View {
        Button { showBIOSImporter = true } label: {
            HStack {
                Image(systemName: found.isEmpty ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .foregroundStyle(found.isEmpty ? .orange : .green)
                VStack(alignment: .leading) {
                    Text(found.isEmpty ? "Aucun BIOS : BIOS de remplacement intégré" : "BIOS installé")
                        .foregroundStyle(.primary)
                    Text(found.isEmpty ? "Touche pour choisir ton dossier BIOS (tri automatique)" : found.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Sources de jeux

struct SourcesView: View {
    @EnvironmentObject private var library: GameLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var showPicker = false
    @State private var pickerConsole: Console?

    var body: some View {
        List {
            if library.sources.isEmpty {
                Section {
                    Text("Aucune source pour l'instant. Ajoute ton dossier de ROMs : Rétrova lira les jeux là où ils sont, sans copie.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(library.sources) { source in
                    SourceRow(source: source)
                }
                .onDelete { offsets in
                    offsets.map { library.sources[$0] }.forEach { library.unlink($0.url) }
                }
            } header: {
                Text("Sources liées")
            } footer: {
                Text("Glisse vers la gauche pour retirer une source : tes fichiers ne sont pas touchés, ils disparaissent seulement de Rétrova.")
            }

            Section {
                Button { pickerConsole = nil; showPicker = true } label: {
                    Label("Lier toute ma collection (consoles reconnues)", systemImage: "link.badge.plus")
                }
                Menu {
                    ForEach(Console.allCases.filter(\.available)) { console in
                        Button(console.name) { pickerConsole = console; showPicker = true }
                    }
                } label: {
                    Label("Ajouter un dossier pour une console…", systemImage: "folder.badge.plus")
                }
            }

            let hidden = Array(library.hiddenFolders).sorted()
            if !hidden.isEmpty {
                Section {
                    ForEach(hidden, id: \.self) { path in
                        HStack {
                            Image(systemName: "eye.slash").foregroundStyle(.secondary)
                            Text(FolderName.display(URL(fileURLWithPath: path).lastPathComponent))
                            Spacer()
                            Button("Afficher") { library.setHidden(false, folder: URL(fileURLWithPath: path)) }
                                .buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Dossiers masqués")
                }
            }
        }
        .navigationTitle("Mes sources de jeux")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { library.link(url, console: pickerConsole) }
        }
    }
}

struct SourceRow: View {
    let source: LinkedSource
    @EnvironmentObject private var library: GameLibrary

    private var gameCount: Int {
        let path = source.url.standardizedFileURL.path
        return library.games.filter { $0.isLinked && ($0.url.standardizedFileURL.path == path || $0.url.standardizedFileURL.path.hasPrefix(path + "/")) }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: source.isFile ? "doc.fill" : (source.console == nil ? "rectangle.stack.fill" : "folder.fill"))
                    .font(.title3)
                    .foregroundStyle(DS.Palette.accent)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.name).font(.headline)
                    Text("\(source.kindLabel) · \(gameCount) jeu\(gameCount > 1 ? "x" : "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !source.isFile {
                Menu {
                    Button("Reconnaissance automatique des consoles") { library.setConsole(nil, for: source) }
                    ForEach(Console.allCases.filter(\.available)) { console in
                        Button("Tout pour \(console.name)") { library.setConsole(console, for: source) }
                    }
                } label: {
                    Label(source.console.map { "Console : \($0.name)" } ?? "Console : automatique", systemImage: "slider.horizontal.3")
                        .font(.subheadline)
                }
            }
            Button(role: .destructive) { library.unlink(source.url) } label: {
                Label("Retirer cette source", systemImage: "link.badge.minus").font(.subheadline)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }
}
