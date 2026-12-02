import SwiftUI

/// Garde une référence vers le contrôleur d'émulation pour les actions du menu.
final class EmulatorSession: ObservableObject {
    weak var controller: RetrovaEmulatorViewController?
    @Published var error: String?
    @Published var started = false
    @Published var toast: String?
}

struct EmulatorScreen: View {
    let game: Game
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gamepads: GamepadManager
    @StateObject private var session = EmulatorSession()
    @State private var showMenu = false
    @State private var showControls = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            EmulatorContainer(game: game, session: session)
                .ignoresSafeArea()

            if !session.started && session.error == nil {
                VStack(spacing: 12) {
                    ProgressView().tint(.white)
                    Text("Démarrage de \(game.title)…").foregroundStyle(.secondary)
                }
            }

            if showControls && gamepads.connectedName == nil && session.error == nil {
                TouchControlsView()
            }

            VStack {
                HStack {
                    Spacer()
                    Button {
                        session.controller?.pauseEmulation()
                        showMenu = true
                    } label: {
                        Image(systemName: "pause.fill")
                            .font(.headline)
                            .frame(width: 40, height: 40)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .padding(.trailing, 14)
                    .padding(.top, 8)
                }
                Spacer()
            }

            if let toast = session.toast {
                Text(toast)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .transition(.opacity)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 60)
            }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .confirmationDialog(game.title, isPresented: $showMenu, titleVisibility: .visible) {
            Button("Reprendre", role: .cancel) { session.controller?.resumeEmulation() }
            Button("Sauvegarder l'état") { saveState() }
            Button("Charger l'état") { loadState() }
            Button(showControls ? "Masquer les contrôles tactiles" : "Afficher les contrôles tactiles") {
                showControls.toggle()
                session.controller?.resumeEmulation()
            }
            Button("Quitter le jeu", role: .destructive) { quit() }
        }
        .alert("Oups", isPresented: Binding(get: { session.error != nil }, set: { if !$0 { session.error = nil } })) {
            Button("Retour") { quit() }
        } message: {
            Text(session.error ?? "")
        }
    }

    private func saveState() {
        let ok = session.controller?.saveState(toPath: Storage.stateURL(for: game, slot: 1).path) ?? false
        flash(ok ? "État sauvegardé" : "Échec de la sauvegarde")
        session.controller?.resumeEmulation()
    }

    private func loadState() {
        let ok = session.controller?.loadState(fromPath: Storage.stateURL(for: game, slot: 1).path) ?? false
        flash(ok ? "État chargé" : "Aucun état sauvegardé")
        session.controller?.resumeEmulation()
    }

    private func flash(_ text: String) {
        withAnimation { session.toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation { session.toast = nil }
        }
    }

    private func quit() {
        session.controller?.stopEmulation()
        dismiss()
    }
}

struct EmulatorContainer: UIViewControllerRepresentable {
    let game: Game
    let session: EmulatorSession

    func makeUIViewController(context: Context) -> RetrovaEmulatorViewController {
        let vc = RetrovaEmulatorViewController(gamePath: game.url.path,
                                               systemDirectory: Storage.system.path,
                                               saveDirectory: Storage.saves.path)
        vc.onError = { message in
            DispatchQueue.main.async { session.error = message }
        }
        vc.onStarted = {
            DispatchQueue.main.async { session.started = true }
        }
        session.controller = vc
        return vc
    }

    func updateUIViewController(_ uiViewController: RetrovaEmulatorViewController, context: Context) {}
}
