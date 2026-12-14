import SwiftUI

@main
struct RetrovaApp: App {
    @StateObject private var library = GameLibrary()
    @StateObject private var gamepads = GamepadManager()
    @Environment(\.scenePhase) private var scenePhase
    /// Lus ici pour que la couleur d'accent suive le thème dès qu'il change
    @AppStorage(InterfacePreference.theme) private var theme = "linear"
    @AppStorage(InterfacePreference.linearScheme) private var linearScheme = "dark"
    @AppStorage(InterfacePreference.accent) private var accent = "orange"

    init() {
        // Journal des blocages de l'écran (Fichiers › Rétrova › Journaux › blocages.log)
        HangDetector.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                LibraryView(library: library)
                    .environmentObject(library)
                    .environmentObject(gamepads)
                    .preferredColorScheme(.dark)
                    .tint(theme == "linear" || theme.hasPrefix("esde:") ? LinearPalette.named(linearScheme).primary : DS.Palette.accent)
                // Démarrage sur ES-DE : écran noir (comme le fond d'ES-DE) au lieu de l'interface de Rétrova, jusqu'à
                // ce qu'ES-DE s'affiche par-dessus.
                ESDEStartupCoverView()
                LaunchSplashView()
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { library.refreshIfStale() }
            if phase == .background { GameMetadataStore.shared.flush() }
        }
    }
}
