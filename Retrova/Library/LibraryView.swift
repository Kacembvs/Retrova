import SwiftUI
import MachO
import UniformTypeIdentifiers

/// Racine de l'app : pile de navigation (accueil → console), sélecteurs de fichiers, fenêtres,
/// écran de jeu. Les commandes de la manette passent toutes par `AppRouter.route`.
struct LibraryView: View {
    @ObservedObject var library: GameLibrary
    @EnvironmentObject private var gamepads: GamepadManager
    @StateObject private var router: AppRouter
    /// Jeu retenu avant un redémarrage (changement de moteur lourd) : relancé une seule fois
    @State private var resumedPending = false
    @AppStorage(InterfacePreference.theme) private var theme = "linear"
    @AppStorage(InterfacePreference.linearScheme) private var linearScheme = "dark"
    @AppStorage(InterfacePreference.accent) private var accent = "orange"

    init(library: GameLibrary) {
        self.library = library
        _router = StateObject(wrappedValue: AppRouter(library: library))
    }

    /// Accueil selon le thème choisi (Réglages › Interface) ; bibliothèque vide : l'accueil classique et son
    /// écran de bienvenue
    @ViewBuilder
    private var home: some View {
        if let folder = esdeFolder, !router.home.consoles.isEmpty {
            ThemedSystemView(model: router.home, folder: folder)
        } else if isLinear && !router.home.consoles.isEmpty {
            LinearHomeView(model: router.home)
        } else {
            HomeView(model: router.home)
        }
    }

    /// Thème ES-DE téléchargé choisi (Réglages › Interface › Thème), s'il est encore installé
    private var esdeFolder: String? {
        guard theme.hasPrefix("esde:") else { return nil }
        let folder = String(theme.dropFirst(5))
        return ThemeEngine.shared.installed[folder] != nil ? folder : nil
    }

    private var isLinear: Bool { theme == "linear" || theme.hasPrefix("esde:") }

    /// Pile accueil → console. Reconstruite quand le thème ou ses couleurs changent : chaque écran reprend les
    /// couleurs du thème choisi
    private var stack: some View {
        NavigationStack(path: $router.path) {
            home
                .navigationDestination(for: Console.self) { console in
                    if let folder = esdeFolder {
                        ThemedGamelistView(model: router.browser(for: console), folder: folder)
                    } else if isLinear {
                        LinearGameListView(model: router.browser(for: console))
                    } else {
                        ConsoleBrowserView(model: router.browser(for: console))
                    }
                }
                .navigationDestination(isPresented: Binding(get: { router.collectionModel != nil },
                                                           set: { if !$0 { router.closeCollection() } })) {
                    if let collection = router.collectionModel { LinearCollectionView(model: collection) }
                }
        }
        .id(theme + "-" + linearScheme + "-" + accent)
    }

    var body: some View {
        stack
        .environmentObject(router)
        .fileImporter(isPresented: router.importerShown,
                      allowedContentTypes: router.importRequest?.folder == true ? [.folder] : [.item],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, let request = router.importRequest {
                library.importFiles(urls, console: request.console)
            }
        }
        // Un seul fileImporter par vue : les deux autres sont portés par des vues vides
        .background {
            Color.clear.fileImporter(isPresented: $router.showLinker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first { library.link(url) }
            }
        }
        .background {
            Color.clear.fileImporter(isPresented: $router.showBIOSPicker, allowedContentTypes: [.folder, .item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { library.importBIOS(urls) }
            }
        }
        .overlay {
            if let preparing = library.preparing { PreparingOverlay(state: preparing) { library.cancelPreparation() } }
        }
        .overlay {
            if let request = router.restartRequest {
                EngineRestartOverlay(game: request.game, from: request.from,
                                     onRestart: { router.restartForPendingGame() },
                                     onCancel: { router.cancelRestart() })
            }
        }
        .onReceive(library.$games) { _ in
            if !resumedPending { resumedPending = router.resumePendingLaunch(scanning: library.isScanning) }
        }
        .onReceive(library.$isScanning) { scanning in
            if !resumedPending { resumedPending = router.resumePendingLaunch(scanning: scanning) }
        }
        .overlay {
            if let activation = router.jitActivation {
                JITActivationOverlay(gameTitle: activation.game?.title,
                                     onRetry: { router.retryJIT() },
                                     onSettings: { router.openJITSettings() },
                                     onCancel: { router.cancelJIT() })
            }
        }
        .modifier(LinearOverlays(router: router, library: library))
        .sheet(isPresented: $router.showJITHelp) { JITHelpView() }
        .sheet(isPresented: $router.showSettings) {
            SettingsSheet(start: router.settingsStart) { router.showSettings = false; router.settingsStart = nil }
                .environmentObject(library)
        }
        .sheet(isPresented: $router.showSources) {
            SettingsSheet(start: .sources) { router.showSources = false }.environmentObject(library)
        }
        .fullScreenCover(item: $router.playing) { game in
            EmulatorScreen(game: game)
                .environmentObject(gamepads)
                .environmentObject(library)
        }
        .alert(library.lastImportMessage ?? "", isPresented: Binding(
            get: { library.lastImportMessage != nil },
            set: { if !$0 { library.lastImportMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .onReceive(gamepads.commands) { router.route($0) }
        // Manette tactile des menus et partage du tactile, comme ES-DE (fenêtre au-dessus de l'appli)
        .onAppear { MenuTouchController.shared.install(gamepads: gamepads) }
        .onChange(of: router.playing?.id) { MenuTouchController.shared.playing = $0 != nil }
        .onAppear {
            ESDEBridge.router = router
            ESDEBridge.openAtStartupIfWanted()
            if let notice = ESDEBridge.startupNotice {
                ESDEBridge.startupNotice = nil
                router.library.lastImportMessage = notice
            }
        }
        // Jeu touché dans l'app Fichiers (icône Rétrova ou « Ouvrir avec »)
        .onOpenURL { router.openExternal($0) }
        .confirmationDialog(router.externalFile.map { "Avec quelle console ouvrir « \($0.lastPathComponent) » ?" } ?? "",
                            isPresented: Binding(get: { router.externalFile != nil }, set: { if !$0 { router.externalFile = nil } }),
                            titleVisibility: .visible) {
            if let url = router.externalFile {
                ForEach(Console.candidates(for: url)) { console in
                    Button(console.name) { router.openExternal(url, as: console) }
                }
            }
            Button("Annuler", role: .cancel) { router.externalFile = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            router.refreshJIT()
            ExternalEmulators.refreshAvailability()
        }
        .onAppear { ExternalEmulators.refreshAvailability() }
        .preferredColorScheme(.dark)
    }
}

/// Menu « + » : ajouter des jeux (sans copie), une collection, des BIOS, gérer les sources
struct AddMenu: View {
    let console: Console
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        Menu {
            Section("Sans copie : les jeux restent où ils sont") {
                Button { router.showLinker = true } label: {
                    Label("Ma collection (toutes consoles)", systemImage: "link.badge.plus")
                }
                Menu {
                    ForEach(Console.allCases.filter(\.available)) { console in
                        Button(console.name) { router.importRequest = .init(console: console, folder: true) }
                    }
                } label: {
                    Label("Un dossier pour une console…", systemImage: "folder.badge.plus")
                }
            }
            Button { router.showBIOSPicker = true } label: {
                Label("Mon dossier BIOS (tri automatique)", systemImage: "cpu")
            }
            Button { router.showSources = true } label: {
                Label("Mes sources de jeux", systemImage: "externaldrive.connected.to.line.below")
            }
        } label: {
            RoundMenuLabel(icon: "plus")
        }
        .accessibilityLabel("Ajouter des jeux ou des BIOS")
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
    /// Largeur de la fenêtre de progression
    private static let width: CGFloat = 340

    var body: some View {
        ZStack {
            DS.Palette.scrim.ignoresSafeArea()
            VStack(spacing: DS.Spacing.md) {
                Image(systemName: "icloud.and.arrow.down")
                    .font(.largeTitle)
                    .foregroundStyle(DS.Palette.accent)
                    .accessibilityHidden(true)
                Text(state.title).font(.headline).multilineTextAlignment(.center)
                if let fraction = state.fraction {
                    ProgressView(value: fraction).tint(DS.Palette.accent)
                } else {
                    ProgressView().tint(DS.Palette.accent)
                }
                Text(state.detail)
                    .font(.footnote)
                    .foregroundStyle(DS.Palette.textSecondary)
                    .multilineTextAlignment(.center)
                Button("Annuler", role: .cancel, action: onCancel)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(DS.Spacing.xl)
            .frame(maxWidth: Self.width)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.large))
            .accessibilityElement(children: .contain)
        }
    }
}

/// Menu principal et fiche de console du thème Linear (à part : le corps de LibraryView reste vérifiable vite)
private struct LinearOverlays: ViewModifier {
    @ObservedObject var router: AppRouter
    let library: GameLibrary
    @ObservedObject private var screensaver = Screensaver.shared
    @ObservedObject private var scraper = ScraperService.shared

    func body(content: Content) -> some View {
        content
            // Tout toucher repousse l'écran de veille (sans gêner les gestes des écrans)
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in screensaver.noteActivity() })
            // Scraping en cours : pastille discrète en haut, visible sur tous les écrans
            .overlay(alignment: .top) {
                if let text = scraper.progressText, router.playing == nil {
                    Label(text, systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(DS.Palette.textPrimary)
                        .padding(.horizontal, DS.Spacing.sm).padding(.vertical, 6)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .padding(.top, 4)
                        .frame(maxWidth: 420)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            // Fenêtre de scraping façon ES-DE (jaquette, informations et leur source, jeux déjà passés)
            .overlay {
                if scraper.showPanel, router.playing == nil {
                    ScraperProgressView(scraper: scraper)
                        .transition(.opacity)
                        .zIndex(90)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: scraper.showPanel)
            // « Afficher la progression » touché dans les réglages : la fenêtre s'affichait sous les réglages,
            // invisible, et B la refermait aussitôt. Les réglages se ferment pour la montrer.
            .onChange(of: scraper.showPanel) { shown in
                if shown { router.showSettings = false; router.showSources = false }
            }
            .overlay {
                if screensaver.active {
                    ScreensaverView(games: Array(library.games.lazy.filter { !$0.inCloud }.prefix(400))) { screensaver.wake() }
                        .transition(.opacity)
                        .zIndex(100)
                }
            }
            .onAppear {
                screensaver.canStart = { [weak router] in
                    guard let router else { return false }
                    // Pas d'écran de veille de Rétrova pendant qu'ES-DE est affiché (il a le sien).
                    return router.playing == nil && !router.modalOpen && !ESDEBridge.running
                }
                screensaver.start()
            }
            .overlay {
                if let menu = router.mainMenu {
                    LinearMainMenuView(model: menu) { router.closeMenu() }
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.18), value: router.mainMenu != nil)
            .sheet(item: $router.systemSheet) { console in
                LinearSystemSheet(console: console).environmentObject(library)
            }
    }
}
