import SwiftUI

@main
struct RetrovaApp: App {
    @StateObject private var library = GameLibrary()
    @StateObject private var gamepads = GamepadManager()
    @Environment(\.scenePhase) private var scenePhase
    /// Lus ici pour que la couleur d'accent suive le thème dès qu'il change
    @AppStorage(InterfacePreference.theme) private var theme = "linear"
    @AppStorage(InterfacePreference.linearScheme) private var linearScheme = "dark"

    var body: some Scene {
        WindowGroup {
            LibraryView(library: library)
                .environmentObject(library)
                .environmentObject(gamepads)
                .preferredColorScheme(.dark)
                .tint(theme == "linear" ? LinearPalette.named(linearScheme).primary : DS.Palette.accent)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { library.refreshIfStale() }
        }
    }
}
