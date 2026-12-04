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
                    Text("Formats convertis : .cdi, .gdi, .cue et .iso. Compte environ une minute par jeu. Sources liées : chaque jeu est téléchargé, converti, vérifié, puis le .chd remplace l'original (gardé 30 jours dans « Supprimés récemment » d'iCloud). Lance-le en Wi-Fi.")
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
