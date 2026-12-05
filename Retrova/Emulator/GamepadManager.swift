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
}

/// Manettes physiques (DualSense, Xbox, Razer Kishi, MFi…).
/// En jeu : manette du joueur 1. Hors jeu : navigation dans la bibliothèque.
final class GamepadManager: ObservableObject {
    @Published private(set) var connectedName: String?
    /// En jeu, le joueur se sert de la manette (sa dernière action vient d'elle) : la manette tactile s'efface.
    /// Un toucher sur l'écran la fait revenir, même si une manette reste connectée (manette à clipser, manette
    /// oubliée allumée…). Avant, la seule présence d'une manette masquait le tactile pour toute la partie.
    @Published var usingController = false
    /// Console en cours de jeu (nil = on est dans les menus)
    var playing: Console?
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
            guard let self else { return }
            if let console = self.playing {
                self.sendToGame(g, console: console)
            } else {
                self.navigate(g)
            }
        }
    }

    // MARK: En jeu

    private var homeWasPressed = false

    private func sendToGame(_ g: GCExtendedGamepad, console: Console) {
        if !usingController { DispatchQueue.main.async { self.usingController = true } }
        // Bouton Home / PS / Xbox (ou Select + Start) : menu de pause de Rétrova
        let home = (g.buttonHome?.isPressed ?? false) || ((g.buttonOptions?.isPressed ?? false) && g.buttonMenu.isPressed)
        if home != homeWasPressed {
            homeWasPressed = home
            if home { emit(.options) }
        }
        // Disposition par position : bouton du bas = A (Dreamcast) / ✕ (PlayStation) / B (Super Nintendo)…
        RetrovaSetButton(0, .faceBottom, g.buttonA.isPressed)
        RetrovaSetButton(0, .faceRight, g.buttonB.isPressed)
        RetrovaSetButton(0, .faceLeft, g.buttonX.isPressed)
        RetrovaSetButton(0, .faceTop, g.buttonY.isPressed)
        RetrovaSetButton(0, .start, g.buttonMenu.isPressed)
        RetrovaSetButton(0, .select, g.buttonOptions?.isPressed ?? false)
        RetrovaSetButton(0, .shoulderL, g.leftShoulder.isPressed)
        RetrovaSetButton(0, .shoulderR, g.rightShoulder.isPressed)
        RetrovaSetButton(0, .thumbL, g.leftThumbstickButton?.isPressed ?? false)
        RetrovaSetButton(0, .thumbR, g.rightThumbstickButton?.isPressed ?? false)
        // Stick gauche = croix aussi, pour toutes les consoles sans vrai stick analogique
        let x = g.leftThumbstick.xAxis.value, y = g.leftThumbstick.yAxis.value
        let stick = console.stickDrivesDpad
        let t = Tuning.gameStickThreshold
        RetrovaSetButton(0, .up, g.dpad.up.isPressed || (stick && y > t))
        RetrovaSetButton(0, .down, g.dpad.down.isPressed || (stick && y < -t))
        RetrovaSetButton(0, .left, g.dpad.left.isPressed || (stick && x < -t))
        RetrovaSetButton(0, .right, g.dpad.right.isPressed || (stick && x > t))
        RetrovaSetButton(0, .triggerL, g.leftTrigger.isPressed)
        RetrovaSetButton(0, .triggerR, g.rightTrigger.isPressed)
        RetrovaSetTrigger(0, false, g.leftTrigger.value)
        RetrovaSetTrigger(0, true, g.rightTrigger.value)
        // Sticks analogiques (y inversé : positif = bas)
        RetrovaSetAnalog(0, 0, x, -y)
        RetrovaSetAnalog(0, 1, g.rightThumbstick.xAxis.value, -g.rightThumbstick.yAxis.value)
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
            .search: g.buttonOptions?.isPressed ?? false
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
