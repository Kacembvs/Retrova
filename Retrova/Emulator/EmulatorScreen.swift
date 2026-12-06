import SwiftUI

/// Garde une référence vers le contrôleur d'émulation pour les actions du menu.
final class EmulatorSession: ObservableObject {
    weak var controller: EmulationController?
    @Published var error: String?
    @Published var started = false
    @Published var toast: String?
    /// État à recharger juste après un redémarrage (« Relancer en gardant ma partie »)
    var pendingState: String?
    /// Durée d'affichage d'un message en jeu
    static let toastDuration: TimeInterval = 1.8

    /// Message bref en haut de l'écran (état sauvegardé, vitesse…)
    func show(_ text: String) {
        withAnimation { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.toastDuration) { [weak self] in
            guard self?.toast == text else { return }
            withAnimation { self?.toast = nil }
        }
    }
}

struct EmulatorScreen: View {
    let game: Game
    /// Délai sans toucher l'écran avant de masquer la barre du haut
    private static let hudAutoHideDelay: TimeInterval = 3
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var gamepads: GamepadManager
    @StateObject private var session = EmulatorSession()
    @State private var showMenu = false
    @State private var pauseFocus = 0
    @State private var menuMode: PauseMenuMode = .pause
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showControls = true
    @State private var slotsMode: StateSlotsView.Mode?
    @State private var slotFocus = 0
    @State private var speed = 1
    @State private var sessionStart = Date()
    @State private var showHUD = true
    @State private var hideTask: DispatchWorkItem?
    @State private var showSettings = false
    @State private var stats = ""
    /// Change à chaque relance : SwiftUI recrée alors l'émulateur avec les réglages du moment
    @State private var runID = 0
    @State private var settingsSnapshot: [String: String] = [:]
    @AppStorage("retrova.showFPS") private var showFPS = false
    @EnvironmentObject private var library: GameLibrary
    private let statsTimer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    /// Séquence de démarrage (console réelle) : jouée avant le moteur, qui ne démarre qu'à « Power »
    private enum BootStage { case ritual, powered, done }
    @State private var bootStage: BootStage
    @State private var bootSkip = 0
    private let bootRig: BootRig?

    init(game: Game) {
        self.game = game
        let rig = BootRig.shouldPlay(for: game) ? BootRig.load(for: game.console) : nil
        bootRig = rig
        _bootStage = State(initialValue: rig == nil ? .done : .ritual)
    }

    /// Transmet au moteur libretro la bande où centrer l'image, téléphone debout (GameScreenLayout)
    private func placePortraitImage(_ geo: GeometryProxy) {
        let screenHeight = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
        guard game.console != .nds, screenHeight > 0 else { RetrovaSetPortraitBand(0, 0); return }
        let band = GameScreenLayout.portraitBand(screenHeight: screenHeight, safeTop: geo.safeAreaInsets.top)
        RetrovaSetPortraitBand(Float(band.lowerBound / screenHeight), Float(band.upperBound / screenHeight))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if bootStage != .ritual {
                EmulatorContainer(game: game, session: session)
                    .id(runID)
                    .ignoresSafeArea()
            }
            // Place de l'image debout (moteurs libretro) : même règle que les moteurs intégrés.
            // Nintendo DS : deux écrans superposés, elle garde tout l'écran.
            GeometryReader { geo in
                Color.clear
                    .onAppear { placePortraitImage(geo) }
                    .onChange(of: geo.size) { _ in placePortraitImage(geo) }
            }
            .allowsHitTesting(false)

            if bootStage == .done && !session.started && session.error == nil {
                VStack(spacing: 12) {
                    if LoadingDisc.applies(to: game.console) {
                        LoadingDisc(game: game).frame(width: 150, height: 150)
                    } else {
                        ProgressView().tint(.white)
                    }
                    Text("Démarrage de \(game.title)…").foregroundStyle(.secondary)
                }
            }

            // Toucher l'écran (hors boutons) fait réapparaître la barre, comme un lecteur vidéo, et la manette tactile.
            // Nintendo DS : c'est aussi l'écran tactile de la console (stylet au doigt sur l'écran du bas).
            if game.console == .nds {
                GeometryReader { geo in
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { value in
                                RetrovaSetPointer(Float(value.location.x), Float(value.location.y),
                                                  Float(geo.size.width), Float(geo.size.height), true)
                                if gamepads.usingController { gamepads.usingController = false }
                            }
                            .onEnded { value in
                                RetrovaSetPointer(Float(value.location.x), Float(value.location.y),
                                                  Float(geo.size.width), Float(geo.size.height), false)
                                revealHUD()
                            })
                }
                .ignoresSafeArea()
            } else {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { gamepads.usingController = false; revealHUD() }
            }

            if showControls && !gamepads.usingController && session.error == nil && bootStage == .done {
                TouchControlsView(console: game.console)
            }

            if showFPS && !stats.isEmpty {
                // En haut à droite : le coin gauche est celui des messages des moteurs (ARMSX2)
                VStack {
                    HStack {
                        Spacer()
                        Text(stats)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
                    }
                    Spacer()
                }
                .padding(.trailing, 8)
                .padding(.top, 4)
                .allowsHitTesting(false)
            }

            // Barre du haut centrée (pause, avance rapide, réglages) : masquée automatiquement en jeu
            if showHUD && bootStage == .done {
            VStack {
                HStack(spacing: 10) {
                    Button { openMenu() } label: {
                        Image(systemName: "pause.fill")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 54, height: 30)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    Button { cycleSpeed() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "forward.fill")
                            if speed > 1 { Text("×\(speed)") }
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(speed > 1 ? DS.Palette.accent : .white)
                        .frame(minWidth: 54, minHeight: 30)
                        .padding(.horizontal, speed > 1 ? 6 : 0)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                    Button { openSettings() } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 54, height: 30)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .padding(.top, 6)
                Spacer()
            }
            .transition(.opacity)
            }

            // Séquence de démarrage : la console réelle, au-dessus de l'émulateur jusqu'à ce qu'il tourne
            if bootStage != .done, let rig = bootRig {
                BootSequenceView(game: game, rig: rig, engineStarted: session.started, skipRequest: bootSkip,
                                 onPower: { bootStage = .powered },
                                 onFinished: { bootStage = .done; revealHUD() })
                    .transition(.opacity)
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
        .overlay {
            if showMenu {
                PauseMenuView(game: game, mode: menuMode, touchVisible: showControls, focus: $pauseFocus) { perform($0) }
            }
        }
        .animation(DS.Motion.resolve(DS.Motion.navigate, reduceMotion: reduceMotion), value: showMenu)
        // Menu ouvert : la manette pilote le menu au lieu du jeu
        .onChange(of: overlayOpen) { open in gamepads.playing = open ? nil : game.console }
        .sheet(item: Binding(get: { slotsMode.map { SlotsRequest(mode: $0) } },
                             set: { if $0 == nil { slotsMode = nil } })) { request in
            StateSlotsView(game: game, mode: request.mode, focus: $slotFocus) { slot in
                if request.mode == .save { saveState(slot) } else { loadState(slot) }
            }
            .onDisappear { session.controller?.resumeEmulation() }
        }
        .onAppear {
            sessionStart = Date(); revealHUD(); gamepads.playing = overlayOpen ? nil : game.console
            // Manette connectée au lancement : on part sur elle ; un toucher rend la manette tactile
            gamepads.usingController = gamepads.connectedName != nil
        }
        .onDisappear { gamepads.playing = nil }
        .onReceive(gamepads.commands) { handle($0) }
        .onReceive(statsTimer) { _ in
            if showFPS { stats = session.controller?.statsText ?? "" }
        }
        .sheet(isPresented: $showSettings, onDismiss: {
            session.controller?.applyLiveSettings()
            // Un réglage a changé : on propose de relancer pour l'appliquer tout de suite
            if settingsValues() != settingsSnapshot {
                // Réglages modifiés : même menu, pilotable à la manette, avec les choix de relance
                menuMode = .applySettings
                pauseFocus = 0
                showMenu = true
            } else {
                session.controller?.resumeEmulation()
                revealHUD()
            }
        }) {
            SettingsSheet(start: .console(game.console)) { showSettings = false }
                .environmentObject(library)
        }
        .alert("Oups", isPresented: Binding(get: { session.error != nil }, set: { if !$0 { session.error = nil } })) {
            Button("Retour") { quit() }
        } message: {
            Text(session.error ?? "")
        }
    }

    // MARK: Menu pause

    /// Une fenêtre couvre le jeu : la manette pilote l'interface, plus le jeu
    private var overlayOpen: Bool { showMenu || showSettings || slotsMode != nil || bootStage == .ritual }

    private func openMenu() {
        session.controller?.pauseEmulation()
        menuMode = .pause
        pauseFocus = 0
        showMenu = true
    }

    private func closeMenu() {
        showMenu = false
        session.controller?.resumeEmulation()
        revealHUD()
    }

    /// Manette : Home ouvre le menu ; menu ouvert, haut / bas / A / B le pilotent
    private func handle(_ command: NavCommand) {
        // Séquence de démarrage : A saute à « Power », B revient à la bibliothèque
        if bootStage == .ritual {
            switch command {
            case .confirm: bootSkip += 1
            case .back: quit()
            default: break
            }
            return
        }
        // Fenêtre de réglages ou d'états : B la referme
        if showSettings {
            SettingsNavigator.active?.handle(command)
            return
        }
        if let mode = slotsMode {
            handleSlots(command, mode: mode)
            return
        }
        guard showMenu else {
            if command == .options { openMenu() }
            return
        }
        let actions = menuMode.actions
        let grid = FocusGrid(count: actions.count, columns: 1)
        if let target = grid.move(from: pauseFocus, command), [.up, .down].contains(command) {
            if target != pauseFocus { pauseFocus = target; FocusFeedback.shared.moved() }
            return
        }
        switch command {
        case .confirm: if pauseFocus < actions.count { perform(actions[pauseFocus]) }
        case .back, .options: closeMenu()
        default: break
        }
    }

    /// Fenêtre des états à la manette : croix / stick = emplacement, A = valider, B = fermer
    private func handleSlots(_ command: NavCommand, mode: StateSlotsView.Mode) {
        let slots = StateSlotsView.slots
        let grid = FocusGrid(count: slots.count, columns: StateSlotsView.columnCount)
        if let target = grid.move(from: slotFocus, command) {
            if target != slotFocus { slotFocus = target; FocusFeedback.shared.moved() }
            return
        }
        switch command {
        case .confirm:
            let slot = slots[min(slotFocus, slots.count - 1)]
            guard StateSlotsView.canPick(slot, game: game, mode: mode) else { return }
            FocusFeedback.shared.confirmed()
            slotsMode = nil
            if mode == .save { saveState(slot) } else { loadState(slot) }
        case .back, .options:
            slotsMode = nil
        default: break
        }
    }

    private func perform(_ action: PauseAction) {
        FocusFeedback.shared.confirmed()
        switch action {
        case .resume: closeMenu()
        case .saveState: showMenu = false; slotFocus = 0; slotsMode = .save
        case .loadState: showMenu = false; slotFocus = 0; slotsMode = .load
        case .settings: showMenu = false; openSettings()
        case .relaunchKeep: showMenu = false; relaunch(keepProgress: true)
        case .relaunchFresh: showMenu = false; relaunch(keepProgress: false)
        case .toggleTouch: showControls.toggle(); closeMenu()
        case .quit: showMenu = false; quit()
        }
    }

    private func openSettings() {
        session.controller?.pauseEmulation()
        settingsSnapshot = settingsValues()
        showSettings = true
    }

    /// Réglages appliqués en direct (contrôles tactiles, interface) ou sans rapport avec le cœur :
    /// les changer ne demande pas de relancer le jeu
    private static let liveSettingPrefixes = ["retrova.gameStats", "retrova.touch.", "retrova.controls.", "retrova.ui.",
                                              "retrova.homeConsole", "retrova.layout", "retrova.scope"]

    /// Réglages de Rétrova (hors statistiques) : sert à voir si quelque chose a changé
    private func settingsValues() -> [String: String] {
        // Moteurs intégrés : leurs réglages et le rendu (lissé / net / CRT) s'appliquent en direct
        let engine = EngineSettings.forConsole(game.console)
        let live = Self.liveSettingPrefixes + (engine.map { [$0.prefix, SettingKey.filter(game.console)] } ?? [])
        var values: [String: String] = [:]
        for (key, value) in UserDefaults.standard.dictionaryRepresentation()
        where key.hasPrefix("retrova.") && !live.contains(where: key.hasPrefix) && !(value is Data) {
            values[key] = "\(value)"
        }
        return values
    }

    /// Redémarre le jeu sans revenir à la bibliothèque (nouveaux réglages appliqués)
    private func relaunch(keepProgress: Bool) {
        let resume = Storage.states.appendingPathComponent("\(game.fileName).relance.state")
        try? FileManager.default.removeItem(at: resume)
        guard keepProgress, session.started, let controller = session.controller else {
            session.pendingState = nil
            restart()
            return
        }
        controller.saveState(to: resume.path) { ok, _ in
            session.pendingState = ok ? resume.path : nil
            restart()
        }
    }

    /// Arrête l'émulateur et le recrée (l'état éventuel est rechargé à sa première image)
    private func restart() {
        if session.started && !game.isPS2SystemMenu {
            GameStatsStore.shared.recordSession(game, seconds: Date().timeIntervalSince(sessionStart))
        }
        session.controller?.stopEmulation()
        session.started = false
        session.controller = nil
        sessionStart = Date()
        runID += 1
        revealHUD()
    }

    private func saveState(_ slot: Int) {
        guard let controller = session.controller else { return }
        controller.saveState(to: Storage.stateURL(for: game, slot: slot).path) { ok, image in
            if ok, let png = image?.pngData() {
                try? png.write(to: Storage.stateThumbnailURL(for: game, slot: slot))
            }
            flash(ok ? "État sauvegardé (emplacement \(slot))" : "Échec de la sauvegarde")
            controller.resumeEmulation()
        }
    }

    private func loadState(_ slot: Int) {
        guard let controller = session.controller else { return }
        controller.loadState(from: Storage.stateURL(for: game, slot: slot).path) { ok in
            flash(ok ? "État chargé (emplacement \(slot))" : "Impossible de charger cet état")
            controller.resumeEmulation()
        }
    }

    /// Affiche la barre du haut puis la masque après 3 secondes sans toucher l'écran
    private func revealHUD() {
        withAnimation(.easeOut(duration: 0.2)) { showHUD = true }
        hideTask?.cancel()
        let task = DispatchWorkItem {
            if !showMenu && !showSettings && slotsMode == nil {
                withAnimation(.easeIn(duration: 0.3)) { showHUD = false }
            }
        }
        hideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hudAutoHideDelay, execute: task)
    }

    private func cycleSpeed() {
        revealHUD()
        speed = speed >= 3 ? 1 : speed + 1
        session.controller?.speed = speed
        flash(speed == 1 ? "Vitesse normale" : "Avance rapide ×\(speed)")
    }

    private func flash(_ text: String) { session.show(text) }

    private func quit() {
        if session.started && !game.isPS2SystemMenu {
            GameStatsStore.shared.recordSession(game, seconds: Date().timeIntervalSince(sessionStart))
        }
        session.controller?.stopEmulation()
        dismiss()
    }
}

struct EmulatorContainer: UIViewControllerRepresentable {
    let game: Game
    let session: EmulatorSession

    func makeUIViewController(context: Context) -> UIViewController {
        let gamePath = (game.launchURL ?? game.url).path
        let vc: UIViewController & EmulationController
        if let engine = game.console.embeddedEngine {
            // Menu de la console PS2 : démarrage sans disque, le BIOS affiche son navigateur
            vc = EmbeddedEmulatorViewController(engine: engine, gamePath: game.isPS2SystemMenu ? "" : gamePath)
        } else {
            vc = RetrovaEmulatorViewController(gamePath: gamePath,
                                               coreName: game.console.coreName,
                                               requiresJIT: game.console.needsJIT,
                                               systemDirectory: game.console.systemDir.path,
                                               saveDirectory: Storage.saves.path)
        }
        vc.onError = { message in
            DispatchQueue.main.async { session.error = message }
        }
        vc.onStarted = {
            DispatchQueue.main.async { session.started = true }
        }
        // Relance « en gardant ma partie » : l'état mis de côté est rechargé dès que le cœur a
        // produit sa première image (signal réel « cœur prêt », pas un délai deviné)
        if let path = session.pendingState {
            session.pendingState = nil
            vc.onFirstFrame = { [weak vc] in
                vc?.loadState(from: path) { restored in
                    try? FileManager.default.removeItem(atPath: path)
                    if restored { session.show("Partie reprise avec les nouveaux réglages") }
                }
            }
        }
        session.controller = vc
        return vc
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

private struct SlotsRequest: Identifiable {
    let mode: StateSlotsView.Mode
    var id: Int { mode == .save ? 0 : 1 }
}


/// Attente du démarrage d'un jeu sur disque : le disque du jeu (sa jaquette en étiquette) tourne,
/// comme dans le lecteur de la console (demande de Kacem, 6 déc.)
struct LoadingDisc: View {
    let game: Game
    @State private var cover: UIImage?
    @State private var spin: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func applies(to console: Console) -> Bool {
        switch console.hardware {
        case .dreamcast, .ps1, .ps2, .gamecube, .wii, .segacd, .pcenginecd: return true
        default: return false
        }
    }

    /// Couleur du dessous du disque : noir pour la PlayStation, bleuté pour la PS2, argent ailleurs
    private var underside: Color {
        switch game.console.hardware {
        case .ps1: return Color(white: 0.08)
        case .ps2: return Color(red: 0.25, green: 0.32, blue: 0.55)
        default: return Color(white: 0.7)
        }
    }

    var body: some View {
        DiscView(cover: cover, underside: underside, title: game.title, spin: spin)
            .task(id: game.key) { cover = await CoverLoader.shared.cover(for: game, size: .medium) }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { spin = 360 }
            }
            .accessibilityHidden(true)
    }
}
