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
    /// Étape longue du lancement (PS3 : logiciel système, installation, compilation), affichée sur la carte
    @State private var bootStatus: String?
    /// Change à chaque relance : SwiftUI recrée alors l'émulateur avec les réglages du moment
    @State private var runID = 0
    @State private var settingsSnapshot: [String: String] = [:]
    @State private var launchCardVisible: Bool
    @State private var launchCardShownAt: Date?
    /// Disque montré avant la séquence de démarrage d'une console réelle (vrai d'emblée sans séquence)
    @State private var introDone: Bool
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
        let launchOn = LaunchSettings.enabled(for: game.console)
        _launchCardVisible = State(initialValue: launchOn)
        _introDone = State(initialValue: rig == nil || !launchOn)
    }

    /// Le moteur a démarré : la carte de lancement reste jusqu'à sa durée minimale (le jeu attend en pause
    /// derrière, moteurs libretro), puis s'efface. PS2, GameCube, Wii : pas de pause pendant leur démarrage.
    private func finishLaunchCard() {
        guard launchCardVisible else { return }
        let minimum = LaunchCard.minimumDuration(for: game.console)
        let elapsed = launchCardShownAt.map { Date().timeIntervalSince($0) } ?? minimum
        let remaining = minimum - elapsed
        let hide = { withAnimation(.easeInOut(duration: LaunchCard.exitDuration)) { launchCardVisible = false } }
        guard remaining > 0.15 else { hide(); return }
        let embedded = game.console.core?.runsInPS2Kit == true || game.console.embeddedEngine != nil
        if !embedded { session.controller?.pauseEmulation() }
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) {
            if !embedded && !showMenu { session.controller?.resumeEmulation() }
            hide()
        }
    }

    /// Dit si le jeu lancé a un pistolet
    @ObservedObject private var coreInputs = CoreInputs.shared

    @AppStorage(ConsoleBezel.modeKey) private var bezelMode = "controller"

    /// Cadre de console à afficher : couché seulement, selon le réglage (toujours, ou quand une manette est branchée)
    private func activeBezel(landscape: Bool) -> ConsoleBezel? {
        guard landscape, session.error == nil, bezelMode != "off",
              gamepads.connectedName != nil else { return nil }
        return ConsoleBezel.forConsole(game.console)
    }

    /// Cadre actif avec une manette branchée : la manette tactile disparaît (100 % console)
    private var bezelHidesTouch: Bool {
        bezelMode != "off" && gamepads.connectedName != nil && ConsoleBezel.forConsole(game.console) != nil
    }

    /// Transmet au moteur libretro la zone du cadre (couché) ou la bande debout
    private func placeLandscapeImage(_ geo: GeometryProxy) {
        let landscape = geo.size.width > geo.size.height
        if let bezel = activeBezel(landscape: landscape) {
            // Le cadre et l'image du jeu couvrent tout l'écran (encoche comprise) : même mesure pour les deux
            let insets = geo.safeAreaInsets
            let full = CGSize(width: geo.size.width + insets.leading + insets.trailing,
                              height: geo.size.height + insets.top + insets.bottom)
            let r = bezel.gameRect(in: full)
            RetrovaSetLandscapeRect(Float(r.minX), Float(r.minY), Float(r.width), Float(r.height))
        } else {
            RetrovaSetLandscapeRect(0, 0, 0, 0)
        }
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
                    .onAppear { placePortraitImage(geo); placeLandscapeImage(geo) }
                    .onChange(of: geo.size) { _ in placePortraitImage(geo); placeLandscapeImage(geo) }
                    .onChange(of: bezelMode) { _ in placeLandscapeImage(geo) }
                    .onChange(of: gamepads.connectedName) { _ in placeLandscapeImage(geo) }
            }
            .allowsHitTesting(false)

            // Cadre de console (couché) : au-dessus de l'image du jeu, sous les commandes
            GeometryReader { geo in
                if let bezel = activeBezel(landscape: geo.size.width > geo.size.height), bootStage == .done {
                    ConsoleBezelView(bezel: bezel)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)


            // Toucher l'écran (hors boutons) fait réapparaître la barre, comme un lecteur vidéo, et la manette tactile.
            // Nintendo DS : c'est aussi l'écran tactile de la console (stylet au doigt sur l'écran du bas).
            if coreInputs.gun && bootStage == .done {
                GunTouchSurface(onBegan: { if gamepads.usingController { gamepads.usingController = false } },
                                onOutside: { revealHUD() })
                    .ignoresSafeArea()
            } else if game.console == .nds {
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
            } else if game.console.hasFrontTouchscreen {
                // PS Vita : l'écran tactile de la console, sur l'image du jeu (plusieurs doigts)
                GameTouchSurface(target: { game.console.embeddedEngine?.gameView },
                                 onBegan: { if gamepads.usingController { gamepads.usingController = false } },
                                 onEnded: { revealHUD() })
                    .ignoresSafeArea()
            } else {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { gamepads.usingController = false; revealHUD() }
            }

            if showControls && !gamepads.usingController && session.error == nil && bootStage == .done && !bezelHidesTouch {
                TouchControlsView(console: game.console, game: game)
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
                    if game.console.supportsFastForward { Button { cycleSpeed() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "forward.fill")
                            if speed > 1 { Text("×\(speed)") }
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(speed > 1 ? DS.Palette.accent : .white)
                        .frame(minWidth: 54, minHeight: 30)
                        .padding(.horizontal, speed > 1 ? 6 : 0)
                        .background(.ultraThinMaterial, in: Capsule())
                    } }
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
            if bootStage != .done, let rig = bootRig, introDone {
                Group {
                    if let scene = rig.scene {
                        PhotoBootSequenceView(game: game, rig: rig, scene: scene, engineStarted: session.started,
                                              skipRequest: bootSkip,
                                              onPower: { bootStage = .powered },
                                              onFinished: { bootStage = .done; revealHUD() })
                    } else {
                        BootSequenceView(game: game, rig: rig, engineStarted: session.started, skipRequest: bootSkip,
                                         onPower: { bootStage = .powered },
                                         onFinished: { bootStage = .done; revealHUD() })
                    }
                }
                .transition(.opacity)
            }

            // Carte de lancement façon ES-DE : jaquette, disque (ou cartouche) qui arrive puis tourne pendant le
            // chargement ; affichée au moins LaunchCard.minimumDuration(for:), même quand le moteur est prêt avant
            if bootRig == nil && launchCardVisible && session.error == nil {
                LaunchCard(game: game, engineReady: session.started)
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
                    .zIndex(10)
                    .onAppear {
                        launchCardShownAt = Date()
                        if session.started { finishLaunchCard() }
                    }
            }
            // Console avec séquence de démarrage (PS2) : le disque du jeu d'abord, puis la console en 3D
            // (demande de Kacem, 6 déc. : « le disque en premier, après tu passes à la 3D »)
            if bootRig != nil && !introDone {
                LaunchCard(game: game, engineReady: false)
                    .transition(.opacity)
                    .zIndex(10)
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + LaunchCard.introDuration) {
                            withAnimation(.easeInOut(duration: LaunchCard.exitDuration)) { introDone = true }
                        }
                    }
            }

            if let bootStatus, session.error == nil {
                Text(bootStatus)
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                    .allowsHitTesting(false)
                    .zIndex(11)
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
        .onChange(of: session.started) { started in if started { finishLaunchCard() } }
        .onChange(of: session.error) { error in if error != nil { launchCardVisible = false } }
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
            bootStatus = game.console.embeddedEngine?.bootStatus
            sessionStart = Date(); revealHUD(); gamepads.playing = overlayOpen ? nil : game.console
            // Manette connectée au lancement : on part sur elle ; un toucher rend la manette tactile
            gamepads.usingController = gamepads.connectedName != nil
        }
        .onDisappear { gamepads.playing = nil }
        .onReceive(NotificationCenter.default.publisher(for: .retrovaOpenGameMenu)) { _ in if !overlayOpen { openMenu() } }
        .onReceive(gamepads.commands) { handle($0) }
        .onReceive(statsTimer) { _ in
            if showFPS { stats = session.controller?.statsText ?? "" }
            let status = session.started ? nil : game.console.embeddedEngine?.bootStatus
            if status != bootStatus { bootStatus = status }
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
        let actions = menuMode.actions(for: game.console)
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
        // Sauf ceux que le moteur ne lit qu'au lancement (PS3) ; valeur effective, réglage d'origine compris
        for setting in engine?.all ?? [] where setting.needsRelaunch { values[setting.storageKey] = setting.value }
        if let engine, engine.rawNeedsRelaunch {
            for (option, value) in engine.rawOverrides { values["\(engine.prefix)raw.\(option)"] = value }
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
            RetrovaSetGunMode(ArcadeCabinet.gunMode(game))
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


/// Carte de lancement d'un jeu, façon ES-DE : fond tiré de la jaquette, le disque du jeu (jaquette en étiquette)
/// qui descend se poser puis tourne pendant le chargement — ou la cartouche qui s'incline avec un reflet —,
/// le titre et le logo de la console. Demande de Kacem (6 déc.) : un temps pour voir le disque apparaître,
/// et la carte reste même quand la console démarre très vite.
struct LaunchCard: View {
    let game: Game
    let engineReady: Bool
    /// Durée minimale d'affichage, même si le moteur est prêt avant. Disque (demande de Kacem, 6 déc.) : on le voit
    /// d'abord immobile, puis il tourne doucement le temps du chargement, et au moins un moment même si ça charge vite
    static func minimumDuration(for console: Console) -> TimeInterval {
        usesDisc(console) ? stillDuration + minimumSpin : LaunchSettings.cartridgeDuration
    }
    static let exitDuration: TimeInterval = 0.45
    /// Avant une séquence de démarrage (PS2) : le disque arrive, reste immobile, tourne un moment, puis la console
    /// prend le relais
    static var introDuration: TimeInterval { stillDuration + max(1.2, minimumSpin) }
    /// Arrivée du disque, puis temps où il reste immobile (image figée) avant de se mettre à tourner
    private static let arrivalDuration: TimeInterval = 0.75
    /// Durées réglables (Réglages › Écran de lancement, demande de Kacem du 6 déc.)
    static var stillDuration: TimeInterval { LaunchSettings.stillDuration }
    /// Rotation minimale avant de lancer le jeu, même si le moteur est prêt avant
    private static var minimumSpin: TimeInterval { LaunchSettings.minimumSpin }
    /// Un tour de disque, lent (lecteur qui lit), atteint progressivement
    private static var spinPeriod: TimeInterval { LaunchSettings.spinPeriod }
    private static let spinRamp: TimeInterval = 1.2

    @State private var cover: UIImage?
    @State private var arrived = false
    /// Rotation prévue dès l'arrivée du disque et confiée à Core Animation : elle ne dépend ni d'une animation SwiftUI
    /// (build-142 : disque figé quand la jaquette arrivait) ni du fil principal (disque figé pendant le chargement PS3)
    @State private var spin: DiscSpin?
    @State private var inserted = false
    @State private var sheen: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func usesDisc(_ console: Console) -> Bool {
        switch console.hardware {
        case .dreamcast, .ps1, .ps2, .ps3, .xbox, .xbox360, .gamecube, .wii, .segacd, .pcenginecd: return true
        default: return false
        }
    }

    /// Dessous du disque : noir pour la PlayStation, bleuté pour la PS2, argent ailleurs
    private var underside: Color {
        switch game.console.hardware {
        case .ps1: return Color(white: 0.08)
        case .ps2: return Color(red: 0.25, green: 0.32, blue: 0.55)
        default: return Color(white: 0.7)
        }
    }

    private var accent: Color { game.console.colors.first ?? DS.Palette.accent }
    private var isDisc: Bool { Self.usesDisc(game.console) }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let item = min(side * 0.55, 260)
            ZStack {
                background(geo.size)
                VStack(spacing: side * 0.05) {
                    Spacer(minLength: 0)
                    ZStack {
                        // Halo aux couleurs de la console derrière le disque
                        Circle().fill(accent.opacity(0.45)).frame(width: item * 1.15, height: item * 1.15)
                            .blur(radius: item * 0.22)
                            .opacity(arrived ? 1 : 0)
                        if isDisc { disc(item) } else { cartridge(item) }
                    }
                    .frame(height: item * 1.1)
                    VStack(spacing: 10) {
                        Text(game.title)
                            .font(.system(size: min(28, side * 0.065), weight: .bold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 24)
                        ConsoleEmblem(console: game.console, height: 26)
                            .opacity(0.9)
                        status
                    }
                    .opacity(arrived ? 1 : 0)
                    .offset(y: arrived ? 0 : 14)
                    Spacer(minLength: 0)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .ignoresSafeArea()
        .task(id: game.key) { cover = await CoverLoader.shared.cover(for: game, size: .large) }
        .onAppear(perform: start)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Démarrage de \(game.title)")
    }

    private func background(_ size: CGSize) -> some View {
        ZStack {
            Color.black
            if let cover {
                Image(uiImage: cover).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .blur(radius: 38)
                    .opacity(0.55)
                    .transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.15), .black.opacity(0.85)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    /// Étiquette du disque : la jaquette de face seulement. Une image en paysage (capture d'écran, montage jaquette +
    /// boîte 3D…) n'est jamais une jaquette : on montre alors un disque neutre avec le logo de la console
    private var discCover: UIImage? {
        guard let cover, cover.size.height > 0, cover.size.width / cover.size.height <= 1.2 else { return nil }
        return cover
    }

    private func disc(_ size: CGFloat) -> some View {
        DiscView(cover: discCover, underside: underside, title: game.title, coreSpin: spin, usesCoreSpin: true,
                 console: game.console)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.6), radius: size * 0.08, y: size * 0.05)
            // Arrivée : le disque descend en tournant, incliné, et se pose à plat
            .rotation3DEffect(.degrees(arrived ? 0 : 55), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .scaleEffect(arrived ? 1 : 0.55)
            .offset(y: arrived ? 0 : -size * 0.9)
            .opacity(arrived ? 1 : 0)
    }

    /// Plastique de la cartouche, d'après la console (noir Mega Drive, gris Super Nintendo / NES…)
    private var cartridgePlastic: Color {
        switch game.console.hardware {
        case .megadrive, .sega32x, .mastersystem, .neogeo: return Color(white: 0.11)
        case .n64: return Color(white: 0.26)
        case .pcengine: return Color(white: 0.92)
        default: return Color(white: 0.62)
        }
    }

    /// Une vraie cartouche : coque en plastique avec stries de prise en haut, étiquette (la jaquette) encastrée,
    /// et les contacts dorés qui dépassent en bas. Retour de Kacem (6 déc.) : la version précédente
    /// ressemblait à une boîte, pas à une cartouche.
    @ViewBuilder
    private func cartridge(_ size: CGFloat) -> some View {
        if let art = CartridgeArt.art(for: game.console) {
            ArtCartridgeView(image: art.image, zone: art.zone, cover: cover, title: game.title, accent: accent,
                             sheen: sheen, size: size)
                .shadow(color: .black.opacity(0.6), radius: size * 0.08, y: size * 0.05)
                // Arrivée : la cartouche monte et se pose de face (même geste que l'ancienne, sans l'inclinaison)
                .scaleEffect(arrived ? 1 : 0.6)
                .offset(y: arrived ? 0 : size * 0.6)
                .opacity(arrived ? 1 : 0)
        } else {
            codedCartridge(size)
        }
    }

    private func codedCartridge(_ size: CGFloat) -> some View {
        let width = size * 0.82
        let height = size * 0.9
        let plastic = cartridgePlastic
        return VStack(spacing: 0) {
            ZStack(alignment: .top) {
                // Coque en plastique
                RoundedRectangle(cornerRadius: size * 0.045)
                    .fill(LinearGradient(colors: [plastic.opacity(1), plastic.opacity(0.82)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.045)
                            .stroke(Color.white.opacity(0.18), lineWidth: max(1, size * 0.006))
                    )
                VStack(spacing: size * 0.02) {
                    // Stries de prise
                    VStack(spacing: size * 0.012) {
                        ForEach(0..<4, id: \.self) { _ in
                            Capsule().fill(Color.black.opacity(0.28)).frame(width: width * 0.5, height: size * 0.008)
                        }
                    }
                    .padding(.top, size * 0.03)
                    // Étiquette encastrée : la jaquette
                    ZStack {
                        RoundedRectangle(cornerRadius: size * 0.02).fill(Color.black.opacity(0.35))
                        Group {
                            if let cover {
                                Image(uiImage: cover).resizable().aspectRatio(contentMode: .fill)
                            } else {
                                ZStack {
                                    accent.opacity(0.7)
                                    Text(game.title).font(.system(size: size * 0.07, weight: .bold))
                                        .foregroundStyle(.white).multilineTextAlignment(.center).padding(size * 0.06)
                                }
                            }
                        }
                        .frame(width: width * 0.74, height: height * 0.56)
                        .clipShape(RoundedRectangle(cornerRadius: size * 0.015))
                        // Reflet qui balaie l'étiquette
                        LinearGradient(colors: [.clear, .white.opacity(0.32), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: width * 0.22, height: height * 0.56)
                            .offset(x: sheen * width * 0.45)
                            .blendMode(.screen)
                            .clipShape(Rectangle())
                    }
                    .frame(width: width * 0.8, height: height * 0.62)
                    .clipped()
                }
            }
            .frame(width: width, height: height)
            // Contacts dorés
            HStack(spacing: size * 0.008) {
                ForEach(0..<14, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(LinearGradient(colors: [Color(red: 0.95, green: 0.8, blue: 0.4), Color(red: 0.75, green: 0.55, blue: 0.2)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: size * 0.028, height: size * 0.06)
                }
            }
            .padding(.horizontal, size * 0.03)
            .padding(.vertical, size * 0.012)
            .background(Color(red: 0.12, green: 0.32, blue: 0.18), in: Rectangle())
        }
        .shadow(color: .black.opacity(0.6), radius: size * 0.08, y: size * 0.05)
        // Arrivée : la cartouche monte en pivotant puis se présente, légèrement de trois quarts
        .rotation3DEffect(.degrees(arrived ? -12 : 70), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        .scaleEffect(arrived ? 1 : 0.6)
        .offset(y: arrived ? 0 : size * 0.6)
        .opacity(arrived ? 1 : 0)
    }

    private var status: some View {
        HStack(spacing: 8) {
            ProgressView().tint(.white.opacity(0.8)).scaleEffect(0.8)
            Text(statusText)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.75))
                .contentTransition(.opacity)
        }
        .animation(.easeInOut(duration: 0.3), value: statusText)
    }

    private var statusText: String {
        if engineReady { return "C'est parti !" }
        if !inserted { return isDisc ? "Insertion du disque…" : "Insertion de la cartouche…" }
        return "Chargement…"
    }

    private func start() {
        if reduceMotion {
            arrived = true
            inserted = true
            return
        }
        if isDisc { spin = DiscSpin(begin: CACurrentMediaTime() + Self.stillDuration, period: Self.spinPeriod, ramp: Self.spinRamp) }
        withAnimation(.spring(response: Self.arrivalDuration, dampingFraction: 0.78)) { arrived = true }
        // Image figée le temps de bien voir le disque, puis il se met à tourner jusqu'à la fin du chargement
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stillDuration) {
            inserted = true
        }
        withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: false).delay(Self.arrivalDuration)) { sheen = 1 }
    }
}
