import SwiftUI

@main
struct RetrovaApp: App {
    @StateObject private var library = GameLibrary()
    @StateObject private var gamepads = GamepadManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .environmentObject(gamepads)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { library.refreshIfStale() }
        }
    }
}

enum Theme {
    static let accent = Color(red: 1.0, green: 0.48, blue: 0.16)
    static let background = LinearGradient(
        colors: [Color(red: 0.06, green: 0.06, blue: 0.10), Color(red: 0.02, green: 0.02, blue: 0.04)],
        startPoint: .top, endPoint: .bottom)
    static let card = Color.white.opacity(0.06)
}
