import Foundation
import GameController
import Combine

/// Commandes de navigation dans l'app à la manette (comme sur une console)
enum NavCommand {
    case up, down, left, right
    case confirm      // A / Croix
    case back         // B / Rond
    case previousTab  // L1
    case nextTab      // R1
    case alternate    // Y / Triangle : changer d'affichage
    case secondary    // X / Carré : action secondaire (favori)
    case options      // Menu / Start : réglages
    case search       // Select / Options (⧉) : rechercher un jeu au clavier manette
    case firstItem    // L2 / LT : premier élément de la liste (comme ES-DE)
    case lastItem     // R2 / RT : dernier élément de la liste
}

/// Manettes physiques (DualSense, Xbox, Razer Kishi, MFi…).
/// En jeu : manette du joueur 1. Hors jeu : navigation dans la bibliothèque.
final class GamepadManager: ObservableObject {
    @Published private(set) var connectedName: String?
    /// En jeu, le joueur se sert de la manette (sa dernière action vient d'elle) : la manette tactile s'efface.
    /// Un toucher sur l'écran la fait revenir, même si une manette reste connectée (manette à clipser, manette
    /// oubliée allumée…). Avant, la seule présence d'une manette masquait le tactile pour toute la partie.
    @Published var usingController = false
    /// Une autre interface a la manette (ES-DE intégré) : Rétrova ne réagit plus aux boutons
    var suspended = false
    /// Console en cours de jeu (nil = on est dans les menus)
    var playing: Console? {
        didSet { sentButtons = [:]; sentAxes = [:] }
    }
    /// Dernier état envoyé au jeu par la manette physique. Seuls les CHANGEMENTS sont envoyés : une manette
    /// branchée mais au repos (Kishi clipsée, petit bruit du stick) ne relâche plus en permanence les boutons
    /// tenus sur la manette tactile — c'était la cause des appuis tactiles perdus ou répétés (menus PS2).
    private var sentButtons: [RetrovaPadButton: Bool] = [:]
    private var sentAxes: [Int: Float] = [:]
    /// Commandes de navigation (hors jeu)
    let commands = PassthroughSubject<NavCommand, Never>()

    /// Seuils et cadences de la manette, réglés une fois pour toute l'app
    private enum Tuning {
        /// Inclinaison du stick qui compte comme une direction dans les menus
        static let menuStickThreshold: Float = 0.55
        /// Inclinaison du stick recopiée sur la croix en jeu (consoles sans stick analogique)
        static let gameStickThreshold: Float = 0.5
        /// Direction maintenue : délai avant la répétition, puis intervalle entre deux pas
        static let repeatDelay: TimeInterval = 0.38
        static let repeatInterval: TimeInterval = 0.085
        /// Sticks et gâchettes en jeu : zone morte (bruit au repos) et plus petit écart transmis
        static let analogDeadZone: Float = 0.08
        static let analogEpsilon: Float = 0.01
    }

    private var held: [NavCommand: Bool] = [:]
    private var repeatTimer: Timer?
    private var repeating: NavCommand?

    init() {
        NotificationCenter.default.addObserver(self, selector: #selector(update),
                                               name: .GCControllerDidConnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(update),
                                               name: .GCControllerDidDisconnect, object: nil)
        GCController.startWirelessControllerDiscovery(completionHandler: nil)
        update()
    }

    @objc private func update() {
        DispatchQueue.main.async {
            let pad = GCController.controllers().first { $0.extendedGamepad != nil }
            self.connectedName = pad.map { $0.vendorName ?? "Manette" }
            if pad == nil { self.usingController = false }
            if let pad, let gamepad = pad.extendedGamepad { self.bind(gamepad) }
        }
    }

    private func bind(_ g: GCExtendedGamepad) {
        g.valueChangedHandler = { [weak self] g, _ in
            guard let self, !self.suspended else { return }
            if let console = self.playing {
                self.sendToGame(g, console: console)
            } else {
                self.navigate(g)
            }
        }
    }

    // MARK: En jeu

    private var homeWasPressed = false

    /// Envoie un bouton seulement s'il a changé depuis le dernier envoi de la manette
    private func send(_ button: RetrovaPadButton, _ pressed: Bool) {
        guard sentButtons[button, default: false] != pressed else { return }
        sentButtons[button] = pressed
        RetrovaSetButton(0, button, pressed)
    }

    /// Axe analogique (stick, gâchette) : zone morte, puis envoi seulement s'il a changé
    private func axis(_ id: Int, _ raw: Float) -> Float? {
        let value = abs(raw) < Tuning.analogDeadZone ? 0 : raw
        let last = sentAxes[id, default: 0]
        guard abs(value - last) > Tuning.analogEpsilon || (value == 0 && last != 0) else { return nil }
        sentAxes[id] = value
        return value
    }

    private func sendToGame(_ g: GCExtendedGamepad, console: Console) {
        // La manette tactile ne s'efface que sur une vraie action du joueur (pas sur le bruit du stick)
        let t = Tuning.gameStickThreshold
        let acted = g.buttonA.isPressed || g.buttonB.isPressed || g.buttonX.isPressed || g.buttonY.isPressed
            || g.dpad.up.isPressed || g.dpad.down.isPressed || g.dpad.left.isPressed || g.dpad.right.isPressed
            || g.leftShoulder.isPressed || g.rightShoulder.isPressed || g.leftTrigger.isPressed || g.rightTrigger.isPressed
            || g.buttonMenu.isPressed || abs(g.leftThumbstick.xAxis.value) > t || abs(g.leftThumbstick.yAxis.value) > t
            || abs(g.rightThumbstick.xAxis.value) > t || abs(g.rightThumbstick.yAxis.value) > t
        if acted && !usingController { DispatchQueue.main.async { self.usingController = true } }
        // Bouton Home / PS / Xbox (ou Select + Start) : menu de pause de Rétrova
        let home = (g.buttonHome?.isPressed ?? false) || ((g.buttonOptions?.isPressed ?? false) && g.buttonMenu.isPressed)
        if home != homeWasPressed {
            homeWasPressed = home
            if home { emit(.options) }
        }
        // Disposition par position : bouton du bas = A (Dreamcast) / ✕ (PlayStation) / B (Super Nintendo)…
        send(.faceBottom, g.buttonA.isPressed)
        send(.faceRight, g.buttonB.isPressed)
        send(.faceLeft, g.buttonX.isPressed)
        send(.faceTop, g.buttonY.isPressed)
        send(.start, g.buttonMenu.isPressed)
        send(.select, g.buttonOptions?.isPressed ?? false)
        send(.shoulderL, g.leftShoulder.isPressed)
        send(.shoulderR, g.rightShoulder.isPressed)
        send(.thumbL, g.leftThumbstickButton?.isPressed ?? false)
        send(.thumbR, g.rightThumbstickButton?.isPressed ?? false)
        // Stick gauche = croix aussi, pour toutes les consoles sans vrai stick analogique
        let x = g.leftThumbstick.xAxis.value, y = g.leftThumbstick.yAxis.value
        let stick = console.stickDrivesDpad
        send(.up, g.dpad.up.isPressed || (stick && y > t))
        send(.down, g.dpad.down.isPressed || (stick && y < -t))
        send(.left, g.dpad.left.isPressed || (stick && x < -t))
        send(.right, g.dpad.right.isPressed || (stick && x > t))
        send(.triggerL, g.leftTrigger.isPressed)
        send(.triggerR, g.rightTrigger.isPressed)
        if let value = axis(0, g.leftTrigger.value) { RetrovaSetTrigger(0, false, value) }
        if let value = axis(1, g.rightTrigger.value) { RetrovaSetTrigger(0, true, value) }
        // Sticks analogiques (y inversé : positif = bas) ; envoyés seulement quand ils bougent
        let lx = axis(2, x), ly = axis(3, y)
        if lx != nil || ly != nil { RetrovaSetAnalog(0, 0, sentAxes[2, default: 0], -sentAxes[3, default: 0]) }
        let rx = axis(4, g.rightThumbstick.xAxis.value), ry = axis(5, g.rightThumbstick.yAxis.value)
        if rx != nil || ry != nil { RetrovaSetAnalog(0, 1, sentAxes[4, default: 0], -sentAxes[5, default: 0]) }
    }

    // MARK: Dans les menus

    private func navigate(_ g: GCExtendedGamepad) {
        let x = g.leftThumbstick.xAxis.value, y = g.leftThumbstick.yAxis.value
        let t = Tuning.menuStickThreshold
        let state: [NavCommand: Bool] = [
            .up: g.dpad.up.isPressed || y > t,
            .down: g.dpad.down.isPressed || y < -t,
            .left: g.dpad.left.isPressed || x < -t,
            .right: g.dpad.right.isPressed || x > t,
            .confirm: g.buttonA.isPressed,
            .back: g.buttonB.isPressed,
            .previousTab: g.leftShoulder.isPressed,
            .nextTab: g.rightShoulder.isPressed,
            .alternate: g.buttonY.isPressed,
            .secondary: g.buttonX.isPressed,
            .options: g.buttonMenu.isPressed,
            .search: g.buttonOptions?.isPressed ?? false,
            .firstItem: g.leftTrigger.value > 0.6,
            .lastItem: g.rightTrigger.value > 0.6
        ]
        for (command, pressed) in state {
            let was = held[command] ?? false
            guard pressed != was else { continue }
            held[command] = pressed
            if pressed {
                emit(command)
                if [.up, .down, .left, .right].contains(command) { startRepeat(command) }
            } else if repeating == command {
                stopRepeat()
            }
        }
    }

    /// Manette tactile des menus (MenuTouchOverlay) : appui et relâchement, comme un bouton de la vraie manette
    func pressFromTouch(_ command: NavCommand) {
        held[command] = true
        emit(command)
        if [.up, .down, .left, .right].contains(command) { startRepeat(command) }
    }

    func releaseFromTouch(_ command: NavCommand) {
        held[command] = false
        if repeating == command { stopRepeat() }
    }

    private func emit(_ command: NavCommand) {
        DispatchQueue.main.async { self.commands.send(command) }
    }

    /// Direction maintenue : défilement rapide, comme sur une console
    private func startRepeat(_ command: NavCommand) {
        stopRepeat()
        repeating = command
        DispatchQueue.main.async {
            self.repeatTimer = Timer.scheduledTimer(withTimeInterval: Tuning.repeatDelay, repeats: false) { [weak self] _ in
                guard let self, self.repeating == command else { return }
                self.repeatTimer = Timer.scheduledTimer(withTimeInterval: Tuning.repeatInterval, repeats: true) { [weak self] _ in
                    guard let self, self.repeating == command, self.held[command] == true else { self?.stopRepeat(); return }
                    self.commands.send(command)
                }
            }
        }
    }

    private func stopRepeat() {
        repeating = nil
        let timer = repeatTimer
        repeatTimer = nil
        DispatchQueue.main.async { timer?.invalidate() }
    }
}
