import SwiftUI
import UIKit

/// Coordinateur de l'app : pile de navigation, fenêtres, lancement des jeux et aiguillage des
/// commandes de la manette vers l'écran affiché. Les écrans ne s'abonnent pas eux-mêmes à la
/// manette : un seul endroit décide qui reçoit quoi (pas de commande perdue ni reçue deux fois).
@MainActor
final class AppRouter: ObservableObject {
    @Published var path: [Console] = []
    @Published var playing: Game?
    @Published var showSettings = false
    @Published var showSources = false
    @Published var showJITHelp = false
    @Published var showBIOSPicker = false
    @Published var showLinker = false
    @Published var importRequest: ImportRequest?
    @Published private(set) var jitEnabled = RetrovaIsJITEnabled()

    let library: GameLibrary
    let home: HomeViewModel
    private var browsers: [Console: ConsoleBrowserViewModel] = [:]

    struct ImportRequest: Identifiable {
        let console: Console
        let folder: Bool
        var id: String { "\(console.rawValue)-\(folder)" }
    }

    init(library: GameLibrary) {
        self.library = library
        self.home = HomeViewModel(library: library)
        home.router = self
    }

    /// Page d'une console (gardée en mémoire : on y retrouve son dossier et son focus)
    func browser(for console: Console) -> ConsoleBrowserViewModel {
        if let existing = browsers[console] { return existing }
        let model = ConsoleBrowserViewModel(console: console, library: library)
        model.router = self
        browsers[console] = model
        return model
    }

    var importerShown: Binding<Bool> {
        Binding(get: { self.importRequest != nil }, set: { if !$0 { self.importRequest = nil } })
    }

    /// Une fenêtre couvre l'écran : la manette ne pilote plus la bibliothèque
    var modalOpen: Bool {
        playing != nil || showSettings || showSources || showJITHelp || showBIOSPicker || showLinker
            || importRequest != nil || library.preparing != nil
    }

    // MARK: Manette

    func route(_ command: NavCommand) {
        // Message affiché : A ou B le ferme
        if library.lastImportMessage != nil {
            if command == .confirm || command == .back { library.lastImportMessage = nil }
            return
        }
        // Fenêtre ouverte : B la referme (les réglages ne se pilotent pas encore entièrement à la manette)
        if command == .back {
            if showSettings { showSettings = false; return }
            if showSources { showSources = false; return }
            if showJITHelp { showJITHelp = false; return }
        }
        guard !modalOpen else { return }
        if let console = path.last {
            browser(for: console).handle(command)
        } else {
            home.handle(command)
        }
    }

    // MARK: Navigation

    func open(_ console: Console) {
        FocusFeedback.shared.confirmed()
        path = [console]
    }

    func goHome() { path.removeAll() }

    // MARK: Lancement

    func launch(_ game: Game) {
        if !game.missingTracks.isEmpty {
            library.lastImportMessage = "Il manque des pistes pour \(game.title) : \(game.missingTracks.joined(separator: ", ")).\n\nAjoute plutôt le dossier qui contient le .cue et ses .bin."
            return
        }
        refreshJIT()
        guard !game.console.needsJIT || jitEnabled else { enableJIT(); return }
        guard library.preparing == nil else { return }
        FocusFeedback.shared.confirmed()
        Task {
            // Source liée : téléchargement iCloud et extraction éventuels avant de lancer
            if let ready = await library.prepareForLaunch(game) { playing = ready }
        }
    }

    func refreshJIT() { jitEnabled = RetrovaIsJITEnabled() }

    /// Demande à StikDebug d'activer le JIT sur CETTE instance de Rétrova (pid), avec universal.js,
    /// puis StikDebug nous ramène dans l'app.
    func enableJIT() {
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
            if !opened { self.showJITHelp = true }
        }
    }
}
