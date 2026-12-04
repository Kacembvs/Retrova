import SwiftUI
import MachO
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var gamepads: GamepadManager
    @State private var selectedConsole: Console = .dreamcast
    @State private var showImporter = false
    @State private var importFolder = false
    @State private var showLinker = false
    @State private var showBIOSPicker = false
    @State private var showJITHelp = false
    @State private var playing: Game?
    @State private var jitEnabled = RetrovaIsJITEnabled()
    @State private var search = ""
    @State private var showSettings = false
    @ObservedObject private var stats = GameStatsStore.shared

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14)]

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header
                        consolePicker
                        if selectedConsole.available {
                            statusRow
                            gamesSection
                        } else {
                            comingSoon
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 40)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: importFolder ? [.folder] : [.item],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { library.importFiles(urls, console: selectedConsole) }
        }
        .background {
            // Second sélecteur : lier un dossier de ROMs (les jeux restent où ils sont)
            Color.clear.fileImporter(isPresented: $showLinker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first { library.link(url) }
            }
        }
        .background {
            // BIOS : un dossier entier (ou des fichiers), chaque BIOS est reconnu et rangé tout seul
            Color.clear.fileImporter(isPresented: $showBIOSPicker, allowedContentTypes: [.folder, .item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { library.importBIOS(urls) }
            }
        }
        .overlay {
            if let preparing = library.preparing { PreparingOverlay(state: preparing) { library.cancelPreparation() } }
        }
        .sheet(isPresented: $showJITHelp) { JITHelpView() }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(library) }
        .fullScreenCover(item: $playing) { game in
            EmulatorScreen(game: game)
                .environmentObject(gamepads)
                .environmentObject(library)
        }
        .alert(library.lastImportMessage ?? "", isPresented: Binding(
            get: { library.lastImportMessage != nil },
            set: { if !$0 { library.lastImportMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            jitEnabled = RetrovaIsJITEnabled()
        }
    }

    // MARK: - En-tête

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Rétrova")
                    .font(.system(size: 38, weight: .heavy, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [Theme.accent, .pink], startPoint: .leading, endPoint: .trailing))
                Text("Toutes tes consoles, une seule app · build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Réglages")
            Menu {
                Button { showLinker = true } label: {
                    Label("Lier mon dossier de ROMs (iCloud…)", systemImage: "link.badge.plus")
                }
                Button { showBIOSPicker = true } label: {
                    Label("Ajouter mon dossier BIOS (tri automatique)", systemImage: "cpu")
                }
                Button { importFolder = false; showImporter = true } label: {
                    Label("Importer des fichiers (zip, 7z, chd…)", systemImage: "doc.badge.plus")
                }
                Button { importFolder = true; showImporter = true } label: {
                    Label("Importer un dossier (.cue + .bin, .gdi…)", systemImage: "folder.badge.plus")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.title3.weight(.bold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Importer des jeux")
        }
        .padding(.top, 12)
    }

    private var consolePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Console.allCases) { console in
                    Button { withAnimation(.spring(response: 0.3)) { selectedConsole = console } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: console.symbol)
                            Text(console.name)
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background {
                            if selectedConsole == console {
                                Capsule().fill(LinearGradient(colors: console.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                            } else {
                                Capsule().fill(Theme.card)
                            }
                        }
                        .foregroundStyle(console.available || selectedConsole == console ? .white : .secondary)
                    }
                }
            }
        }
    }

    // MARK: - JIT / BIOS / manette

    private var statusRow: some View {
        VStack(spacing: 10) {
            if selectedConsole.needsJIT {
                Button { if jitEnabled { showJITHelp = true } else { enableJIT() } } label: {
                    StatusPill(icon: jitEnabled ? "bolt.fill" : "bolt.slash.fill",
                               title: jitEnabled ? "JIT actif" : "Activer le JIT",
                               detail: jitEnabled ? "Prêt à jouer à pleine vitesse" : "Touche ici : StikDebug l'active et te ramène ici",
                               color: jitEnabled ? .green : .orange)
                }
            }
            HStack(spacing: 10) {
                let _ = library.ps1BIOS   // se redessine après un import
                let found = Storage.biosFiles(for: selectedConsole)
                if Storage.needsNoBIOS(selectedConsole) {
                    StatusPill(icon: "checkmark.seal.fill", title: "Aucun BIOS requis",
                               detail: "Importe directement tes jeux", color: .green)
                } else {
                    Button { showBIOSPicker = true } label: {
                        StatusPill(icon: found.isEmpty ? "plus.circle.fill" : "checkmark.seal.fill",
                                   title: found.isEmpty ? "Ajouter le BIOS" : "BIOS \(selectedConsole.name) trouvé",
                                   detail: found.isEmpty ? selectedConsole.biosHint : found.joined(separator: ", "),
                                   color: found.isEmpty ? (selectedConsole == .neogeo ? .red : .orange) : .green)
                    }
                }
                StatusPill(icon: "gamecontroller.fill",
                           title: gamepads.connectedName ?? "Tactile",
                           detail: gamepads.connectedName == nil ? "Aucune manette" : "Manette connectée",
                           color: gamepads.connectedName == nil ? .gray : .blue)
            }
        }
    }

    // MARK: - Jeux

    private var filteredGames: [Game] {
        let trimmed = search.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return consoleGames }
        return consoleGames.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    @ViewBuilder
    private var gamesSection: some View {
        HStack {
            Text("Jeux \(selectedConsole.name)").font(.title2.weight(.bold))
            Text("\(consoleGames.count)").font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            if library.isImporting || library.isScanning { ProgressView().tint(Theme.accent) }
        }
        if let text = library.progressText {
            Label(text, systemImage: "arrow.triangle.2.circlepath")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
        }
        if consoleGames.isEmpty {
            EmptyLibraryCard(console: selectedConsole) { importFolder = false; showImporter = true }
        } else {
            if consoleGames.count > 6 {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Rechercher un jeu", text: $search)
                }
                .padding(12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
            }
            if search.isEmpty {
                shelf("Continuer", games: recentGames)
                shelf("Favoris", games: favoriteGames)
            }
            Text(search.isEmpty ? "Tous les jeux" : "Résultats").font(.headline).foregroundStyle(.secondary)
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(filteredGames) { game in
                    gameCell(game)
                }
            }
        }
    }

    private var consoleGames: [Game] { library.games(for: selectedConsole) }

    private var recentGames: [Game] {
        consoleGames
            .filter { stats.stat($0).lastPlayed != nil }
            .sorted { (stats.stat($0).lastPlayed ?? .distantPast) > (stats.stat($1).lastPlayed ?? .distantPast) }
            .prefix(8).map { $0 }
    }

    private var favoriteGames: [Game] {
        consoleGames.filter { stats.stat($0).favorite }
    }

    @ViewBuilder
    private func shelf(_ title: String, games: [Game]) -> some View {
        if !games.isEmpty {
            Text(title).font(.headline).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(games) { game in
                        gameCell(game).frame(width: 130)
                    }
                }
            }
        }
    }

    private func gameCell(_ game: Game) -> some View {
        GameCard(game: game, stat: stats.stat(game))
            .onTapGesture { launch(game) }
            .contextMenu {
                Button { launch(game) } label: { Label("Jouer", systemImage: "play.fill") }
                Button { stats.toggleFavorite(game) } label: {
                    Label(stats.stat(game).favorite ? "Retirer des favoris" : "Ajouter aux favoris",
                          systemImage: stats.stat(game).favorite ? "star.slash" : "star")
                }
                if game.isLinked {
                    if game.inCloud {
                        Button { Task { _ = await library.prepareForLaunch(game) } } label: {
                            Label("Télécharger sur l'iPhone", systemImage: "icloud.and.arrow.down")
                        }
                    } else if library.canFreeSpace(game) {
                        Button { library.freeSpace(game) } label: {
                            Label("Libérer l'espace (garder dans iCloud)", systemImage: "icloud.and.arrow.up")
                        }
                    }
                    if game.console.chdConvertible.contains(game.url.pathExtension.lowercased()) {
                        Button { library.convertLinkedToCHD([game]) } label: {
                            Label("Convertir en CHD (remplace l'original)", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                } else {
                    Button(role: .destructive) { library.delete(game) } label: { Label("Supprimer", systemImage: "trash") }
                }
            }
    }

    private func launch(_ game: Game) {
        if !game.missingTracks.isEmpty {
            library.lastImportMessage = "Il manque des pistes pour \(game.title) : \(game.missingTracks.joined(separator: ", ")).\n\nLe plus simple : + › « Importer un dossier » et choisis le dossier qui contient le .cue et ses .bin. Ou importe le .zip / .7z complet."
            return
        }
        jitEnabled = RetrovaIsJITEnabled()
        guard !game.console.needsJIT || jitEnabled else { enableJIT(); return }
        guard library.preparing == nil else { return }
        Task {
            // Dossier lié : téléchargement iCloud et extraction éventuels avant de lancer
            if let ready = await library.prepareForLaunch(game) { playing = ready }
        }
    }

    /// Demande à StikDebug d'activer le JIT sur CETTE instance de Rétrova (pid), avec universal.js,
    /// puis StikDebug nous ramène dans l'app.
    private func enableJIT() {
        var components = URLComponents()
        components.scheme = "stikdebug"
        components.host = "enable-jit"
        components.queryItems = [
            URLQueryItem(name: "pid", value: String(ProcessInfo.processInfo.processIdentifier)),
            URLQueryItem(name: "bundle-id", value: HostApp.bundleIdentifier),
            URLQueryItem(name: "script-name", value: "universal.js")
        ]
        guard let url = components.url else { return }
        UIApplication.shared.open(url) { opened in
            if !opened { showJITHelp = true }
        }
    }

    private var comingSoon: some View {
        VStack(spacing: 14) {
            Image(systemName: selectedConsole.symbol)
                .font(.system(size: 54))
                .foregroundStyle(LinearGradient(colors: selectedConsole.colors, startPoint: .top, endPoint: .bottom))
            Text("\(selectedConsole.name) arrive bientôt")
                .font(.title3.weight(.bold))
            Text("On commence par la Dreamcast. Les autres consoles suivront, une par une, quand elles tourneront parfaitement.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(30)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22))
        .padding(.top, 20)
    }
}

// MARK: - Composants

struct StatusPill: View {
    let icon: String
    let title: String
    let detail: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct GameCard: View {
    let game: Game
    var stat = GameStat()
    @State private var cover: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 16)
                    .fill(LinearGradient(colors: game.console.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                if let cover {
                    Image(uiImage: cover)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                } else {
                    Image(systemName: game.console.symbol)
                        .font(.system(size: 64))
                        .foregroundStyle(.white.opacity(0.15))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HStack(spacing: 4) {
                    Text(game.missingTracks.isEmpty ? game.format : "PISTES MANQUANTES")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(game.missingTracks.isEmpty ? Color.black.opacity(0.45) : Color.orange, in: Capsule())
                    if game.inCloud {
                        Image(systemName: "icloud")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(Color.black.opacity(0.45), in: Circle())
                    }
                    if stat.favorite {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(.yellow)
                            .padding(4)
                            .background(Color.black.opacity(0.45), in: Circle())
                    }
                }
                .padding(8)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            Text(game.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .foregroundStyle(.white)
            if stat.playSeconds > 0 {
                Text(GameStatsStore.format(stat.playSeconds))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .task(id: game.key) {
            cover = await CoverLoader.shared.cover(for: game)
        }
    }
}

struct EmptyLibraryCard: View {
    var console: Console = .dreamcast
    let onImport: () -> Void

    private var formats: String {
        switch console {
        case .dreamcast: return "CHD (recommandé), CDI, GDI (avec ses pistes), CUE, M3U, zip, 7z"
        case .ps1: return "CHD (recommandé), CUE + BIN, PBP, ISO, M3U, zip, 7z"
        case .snes: return "SFC, SMC, zip, 7z"
        case .megadrive: return "MD, GEN, SMD, BIN, et Master System / Game Gear (SMS, GG), zip, 7z"
        case .gba: return "GBA, et Game Boy / Game Boy Color (GB, GBC), zip, 7z"
        case .neogeo: return "zip FBNeo (mslug.zip, kof98.zip…) + le BIOS neogeo.zip"
        default: return "bientôt"
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.and.arrow.down.on.square")
                .font(.system(size: 44))
                .foregroundStyle(Theme.accent)
            Text("Ajoute tes jeux \(console.name)")
                .font(.headline)
            Text("Formats : \(formats).\nTu peux aussi les déposer dans Fichiers › Sur mon iPhone › Rétrova › ROMs › \(console.folderName), ou lier ton dossier de ROMs (+ › Lier mon dossier) : les jeux restent où ils sont, sans copie.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button(action: onImport) {
                Label("Importer", systemImage: "plus")
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(26)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22))
    }
}

/// L'app « hôte » réelle du processus : Rétrova elle-même, ou LiveContainer quand Rétrova tourne dedans.
/// StikDebug a besoin de son identifiant pour nous ramener dans la bonne app après avoir activé le JIT.
enum HostApp {
    static var executableBundle: Bundle? {
        guard let image = _dyld_get_image_name(0) else { return nil }
        let appPath = (String(cString: image) as NSString).deletingLastPathComponent
        return Bundle(path: appPath)
    }

    static var isInsideLiveContainer: Bool {
        guard let host = executableBundle else { return false }
        return host.bundleURL.standardizedFileURL != Bundle.main.bundleURL.standardizedFileURL
    }

    static var bundleIdentifier: String {
        executableBundle?.bundleIdentifier ?? Bundle.main.bundleIdentifier ?? "com.kacembvs.retrova"
    }
}

/// Téléchargement iCloud / extraction en cours avant de lancer un jeu
struct PreparingOverlay: View {
    let state: GameLibrary.PreparingGame
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "icloud.and.arrow.down")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.accent)
                Text(state.title).font(.headline).multilineTextAlignment(.center)
                if let fraction = state.fraction {
                    ProgressView(value: fraction).tint(Theme.accent)
                } else {
                    ProgressView().tint(Theme.accent)
                }
                Text(state.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Annuler", role: .cancel, action: onCancel)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(24)
            .frame(maxWidth: 340)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22))
        }
    }
}
