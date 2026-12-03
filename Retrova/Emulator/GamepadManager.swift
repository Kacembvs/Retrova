import Foundation
import GameController

/// Manettes physiques (DualSense PS5, Xbox, MFi…) → manette Dreamcast du joueur 1.
final class GamepadManager: ObservableObject {
    @Published private(set) var connectedName: String?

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
            if let pad, let gamepad = pad.extendedGamepad { self.bind(gamepad) }
        }
    }

    private func bind(_ g: GCExtendedGamepad) {
        g.valueChangedHandler = { g, _ in
            // Disposition Dreamcast : bouton du bas = A, droite = B, gauche = X, haut = Y.
            RetrovaSetButton(0, .faceBottom, g.buttonA.isPressed)
            RetrovaSetButton(0, .faceRight, g.buttonB.isPressed)
            RetrovaSetButton(0, .faceLeft, g.buttonX.isPressed)
            RetrovaSetButton(0, .faceTop, g.buttonY.isPressed)
            RetrovaSetButton(0, .start, g.buttonMenu.isPressed)
            RetrovaSetButton(0, .select, g.buttonOptions?.isPressed ?? false)
            RetrovaSetButton(0, .shoulderL, g.leftShoulder.isPressed)
            RetrovaSetButton(0, .shoulderR, g.rightShoulder.isPressed)
            RetrovaSetButton(0, .up, g.dpad.up.isPressed)
            RetrovaSetButton(0, .down, g.dpad.down.isPressed)
            RetrovaSetButton(0, .left, g.dpad.left.isPressed)
            RetrovaSetButton(0, .right, g.dpad.right.isPressed)
            RetrovaSetButton(0, .triggerL, g.leftTrigger.isPressed)
            RetrovaSetButton(0, .triggerR, g.rightTrigger.isPressed)
            RetrovaSetTrigger(0, false, g.leftTrigger.value)
            RetrovaSetTrigger(0, true, g.rightTrigger.value)
            // Stick gauche → stick Dreamcast (y inversé : positif = bas)
            RetrovaSetAnalog(0, 0, g.leftThumbstick.xAxis.value, -g.leftThumbstick.yAxis.value)
            RetrovaSetAnalog(0, 1, g.rightThumbstick.xAxis.value, -g.rightThumbstick.yAxis.value)
        }
    }
}
