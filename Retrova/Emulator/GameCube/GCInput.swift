import Foundation

/// Correspondance entre les commandes de Rétrova (positions des boutons, sticks) et celles de Dolphin
/// (types de boutons de DolphiniOS, voir InputCommon/ControllerInterface/iOS/ButtonType.h).
struct GCInput {
    /// Manette de DolphiniOS : 0 = manette GameCube, 4 = Wiimote (profils Touchscreen)
    let controller: Int32
    /// Bouton Rétrova → boutons Dolphin (plusieurs : la secousse de la Wiimote agit sur ses trois axes)
    let buttons: [RetrovaPadButton: [Int32]]
    /// Boutons Rétrova qui pilotent un axe analogique Dolphin à fond (gâchettes GameCube)
    let axisButtons: [RetrovaPadButton: Int32]
    /// Premier axe de chaque stick Rétrova (gauche, droit) : haut, bas, gauche, droite se suivent
    let sticks: [Int: Int32]

    /// Disposition utilisée par le jeu en cours (lue par les fonctions C, qui ne capturent rien)
    nonisolated(unsafe) static var active: GCInput?

    static func layout(for console: Console) -> GCInput { console == .wii ? wii : gamecube }

    /// GameCube, par position (comme Dolphin avec une manette moderne) : A en bas, B à gauche, X à droite,
    /// Y en haut, Z sur R1, gâchettes L / R analogiques sur L2 / R2, stick C sur le stick droit
    static let gamecube = GCInput(controller: 0, buttons: [
        .faceBottom: [0], .faceLeft: [1], .start: [2], .faceRight: [3], .faceTop: [4], .shoulderR: [5],
        .up: [6], .down: [7], .left: [8], .right: [9]
    ], axisButtons: [.triggerL: 20, .triggerR: 21], sticks: [0: 11, 1: 16])

    /// Wii : Wiimote + Nunchuk. A en bas, B à droite (et R2), 1 à gauche, 2 en haut, − / + sur Select / Start,
    /// Home sur R3, C / Z du Nunchuk sur L1 / L2, secousse sur R1 ; stick gauche = Nunchuk, stick droit = pointeur
    static let wii = GCInput(controller: 4, buttons: [
        .faceBottom: [100], .faceRight: [101], .triggerR: [101], .faceLeft: [105], .faceTop: [106],
        .select: [102], .start: [103], .thumbR: [104],
        .up: [107], .down: [108], .left: [109], .right: [110],
        .shoulderL: [200], .triggerL: [201], .shoulderR: [132, 133, 134]
    ], axisButtons: [:], sticks: [0: 203, 1: 112])

    func press(_ button: Int, _ pressed: Bool) {
        guard let api = GCKit.api, let position = RetrovaPadButton(rawValue: button) else { return }
        buttons[position]?.forEach { api.setButton(controller, $0, pressed) }
        if let axis = axisButtons[position] { api.setAxis(controller, axis, pressed ? 1 : 0) }
    }

    /// x, y entre -1 et 1 (y positif = bas), réparti sur les quatre demi-axes de Dolphin
    func stick(_ index: Int, _ x: Float, _ y: Float) {
        guard let api = GCKit.api, let first = sticks[index] else { return }
        api.setAxis(controller, first, min(y, 0))       // haut
        api.setAxis(controller, first + 1, max(y, 0))   // bas
        api.setAxis(controller, first + 2, min(x, 0))   // gauche
        api.setAxis(controller, first + 3, max(x, 0))   // droite
    }
}
