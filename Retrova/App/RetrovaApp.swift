import SwiftUI

@main
struct RetrovaApp: App {
    @StateObject private var library = GameLibrary()
    @StateObject private var gamepads = GamepadManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            LibraryView(library: library)
                .environmentObject(library)
                .environmentObject(gamepads)
                .preferredColorScheme(.dark)
                .tint(DS.Palette.accent)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { library.refreshIfStale() }
        }
    }
}
