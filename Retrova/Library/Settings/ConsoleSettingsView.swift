import SwiftUI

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
