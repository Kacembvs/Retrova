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
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: GameLibrary

    @AppStorage(SettingKey.resolution) private var resolution = "1280x960"
    @AppStorage(SettingKey.widescreen) private var widescreen = false
    @AppStorage(SettingKey.language) private var language = "French"
    @AppStorage(SettingKey.useBIOS) private var useBIOS = true
    @AppStorage(SettingKey.textureFiltering) private var textureFiltering = "0"
    @AppStorage(SettingKey.controlsOpacity) private var opacity = 0.85
    @AppStorage(SettingKey.controlsScale) private var scale = 1.0
    @AppStorage(SettingKey.haptics) private var haptics = true
    @State private var showBIOSImporter = false
    @State private var showLinker = false
    @AppStorage(CHDConverter.autoConvertKey) private var autoCHD = true
    @AppStorage("retrova.ps1.bootLogo") private var ps1BootLogo = true
    @AppStorage("retrova.ps1.hd") private var ps1HD = true
    @AppStorage("retrova.showFPS") private var showFPS = false

    private let resolutions: [(String, String)] = [
        ("640x480", "Native (640×480)"),
        ("1280x960", "×2 (1280×960) — recommandé"),
        ("1920x1440", "×3 (1920×1440)"),
        ("2560x1920", "×4 (2560×1920)")
    ]
    private let languages: [(String, String)] = [
        ("French", "Français"), ("English", "Anglais"), ("Spanish", "Espagnol"),
        ("German", "Allemand"), ("Italian", "Italien"), ("Japanese", "Japonais")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Image(systemName: library.hasBIOS ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(library.hasBIOS ? .green : .orange)
                        VStack(alignment: .leading) {
                            Text(library.hasBIOS ? "BIOS Dreamcast installé" : "Aucun BIOS installé")
                            Text(library.hasBIOS ? "dc_boot.bin" : "Le BIOS de remplacement intégré est utilisé")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button { showBIOSImporter = true } label: {
                        Label(library.hasBIOS ? "Remplacer le BIOS" : "Ajouter mon BIOS (dc_boot.bin, dc_flash.bin)", systemImage: "cpu")
                    }
                    Toggle(isOn: $useBIOS) {
                        VStack(alignment: .leading) {
                            Text("Démarrer avec mon BIOS")
                            Text("Affiche l'animation et le logo Dreamcast au lancement")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!library.hasBIOS)
                } header: {
                    Text("BIOS Dreamcast")
                } footer: {
                    Text("Uniquement le BIOS de ta propre console. Sans BIOS, les jeux démarrent directement, sans animation.")
                }

                Section {
                    HStack {
                        Image(systemName: library.ps1BIOS.isEmpty ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                            .foregroundStyle(library.ps1BIOS.isEmpty ? .orange : .green)
                        VStack(alignment: .leading) {
                            Text(library.ps1BIOS.isEmpty ? "Aucun BIOS PlayStation" : "BIOS PlayStation installé")
                            Text(library.ps1BIOS.isEmpty ? "Le BIOS de remplacement intégré est utilisé" : library.ps1BIOS.joined(separator: ", "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button { showBIOSImporter = true } label: {
                        Label("Ajouter un BIOS PlayStation (scph5501.bin…)", systemImage: "cpu")
                    }
                    Toggle(isOn: $ps1BootLogo) {
                        VStack(alignment: .leading) {
                            Text("Logo PlayStation au démarrage")
                            Text("Avec un vrai BIOS : écran Sony + logo PlayStation, comme sur la console")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(library.ps1BIOS.isEmpty)
                    Toggle(isOn: $ps1HD) {
                        VStack(alignment: .leading) {
                            Text("Haute résolution (×2)")
                            Text("Rend la 3D deux fois plus fine. Les décors 2D et les vidéos restent en résolution d'origine.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("PlayStation")
                } footer: {
                    Text("La PlayStation n'a pas besoin du JIT : pas besoin de StikDebug pour y jouer.")
                }

                Section {
                    Toggle(isOn: $autoCHD) {
                        VStack(alignment: .leading) {
                            Text("Convertir en CHD à l'import")
                            Text("Zip, 7z, .cue + .bin, .gdi, .iso → un seul fichier .chd bien plus léger")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        library.convertExistingToCHD()
                        dismiss()
                    } label: {
                        Label("Convertir mes jeux existants en CHD", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                    .disabled(library.isImporting)
                    if !library.linkedFolders.isEmpty {
                        Button {
                            library.convertLinkedToCHD()
                            dismiss()
                        } label: {
                            Label("Convertir les jeux de mes dossiers liés", systemImage: "icloud.and.arrow.up")
                        }
                        .disabled(library.isImporting)
                    }
                } header: {
                    Text("Format CHD")
                } footer: {
                    Text("Les .cdi ne peuvent pas être convertis. Compte environ une minute par jeu. Dossiers liés : chaque jeu est téléchargé, converti, vérifié, puis le .chd remplace l'original (gardé 30 jours dans « Supprimés récemment » d'iCloud). Lance-le en Wi-Fi.")
                }

                Section {
                    ForEach(library.linkedFolders, id: \.self) { folder in
                        HStack {
                            Image(systemName: "folder.fill").foregroundStyle(Theme.accent)
                            VStack(alignment: .leading) {
                                Text(folder.lastPathComponent)
                                Text(LinkedFolders.consoleFolders(in: folder).map(\.url.lastPathComponent).joined(separator: ", "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                            Button(role: .destructive) { library.unlink(folder) } label: {
                                Image(systemName: "link.badge.minus")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Button { showLinker = true } label: {
                        Label("Lier un dossier de ROMs", systemImage: "link.badge.plus")
                    }
                } header: {
                    Text("Dossiers de ROMs liés")
                } footer: {
                    Text("Les jeux restent où ils sont (iCloud Drive, Sur mon iPhone…), rien n'est copié. Rétrova reconnaît les dossiers aux noms standard : dreamcast, psx, ps2, snes, megadrive, gba, gb, gbc, neogeo, fbneo… Un jeu dans le nuage se télécharge quand tu le lances.")
                }

                Section("Image Dreamcast") {
                    Picker("Résolution interne", selection: $resolution) {
                        ForEach(resolutions, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    Toggle(isOn: $widescreen) {
                        VStack(alignment: .leading) {
                            Text("Écran large 16:9")
                            Text("Élargit le champ de vision (peut créer des défauts sur certains jeux)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Filtrage des textures", selection: $textureFiltering) {
                        Text("Par défaut").tag("0")
                        Text("Pixels nets").tag("1")
                        Text("Lissé").tag("2")
                    }
                    Picker("Langue de la console", selection: $language) {
                        ForEach(languages, id: \.0) { Text($0.1).tag($0.0) }
                    }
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
                    Text("Les réglages d'image s'appliquent au prochain lancement d'un jeu.")
                }

                Section("À propos") {
                    LabeledContent("Version", value: "build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")
                    LabeledContent("Moteur Dreamcast", value: "Flycast (libretro)")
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
            .background {
                Color.clear.fileImporter(isPresented: $showLinker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                    if case .success(let urls) = result, let url = urls.first { library.link(url) }
                }
            }
        }
    }
}
