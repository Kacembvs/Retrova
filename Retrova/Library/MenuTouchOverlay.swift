import SwiftUI
import UIKit

/// Manette tactile des menus, comme la « touch overlay » d'ES-DE (Android) : croix, A B X Y, L R, ☰ et ⧉ posés
/// sur l'interface pour s'y promener comme avec une vraie manette. Graphismes d'ES-DE (licence MIT,
/// assets/touch-esde/LICENSE.txt). Elle disparaît toute seule dès qu'une manette est connectée, pendant une
/// partie (le jeu a sa propre manette tactile) et quand on la désactive dans Réglages › Général.
enum MenuTouchSettings {
    static let enabledKey = "retrova.menuTouch.enabled"
    static let sizeKey = "retrova.menuTouch.size"
    static let opacityKey = "retrova.menuTouch.opacity"
    static let fadeKey = "retrova.menuTouch.fade"

    static let defaultSize = 1.0
    static let defaultOpacity = 0.7
    /// Secondes sans toucher avant qu'elle s'efface ; 0 = toujours visible (comme ES-DE)
    static let defaultFade = 6.0

    static func resetToDefaults() {
        for key in [enabledKey, sizeKey, opacityKey, fadeKey] { UserDefaults.standard.removeObject(forKey: key) }
    }

    static func image(_ name: String) -> UIImage? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("assets/touch-esde/button_\(name).png") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
}

extension GamepadManager {
    /// Bouton de la manette tactile des menus appuyé : même effet qu'un bouton de la vraie manette,
    /// répétition comprise pour les directions tenues
    func virtualPress(_ command: NavCommand) {
        pressFromTouch(command)
    }

    func virtualRelease(_ command: NavCommand) {
        releaseFromTouch(command)
    }
}

struct MenuTouchOverlay: View {
    @EnvironmentObject private var gamepads: GamepadManager
    @AppStorage(MenuTouchSettings.enabledKey) private var enabled = true
    @AppStorage(MenuTouchSettings.sizeKey) private var size = MenuTouchSettings.defaultSize
    @AppStorage(MenuTouchSettings.opacityKey) private var opacity = MenuTouchSettings.defaultOpacity
    @AppStorage(MenuTouchSettings.fadeKey) private var fade = MenuTouchSettings.defaultFade
    @AppStorage(SettingKey.haptics) private var haptics = true
    @State private var awake = true
    @State private var lastTouch = Date()

    var body: some View {
        if enabled && gamepads.connectedName == nil {
            GeometryReader { geo in
                layout(geo.size, insets: geo.safeAreaInsets)
            }
            .opacity(awake ? opacity : 0.06)
            .animation(.easeInOut(duration: 0.35), value: awake)
            .task(id: "\(lastTouch.timeIntervalSince1970)|\(fade)") {
                guard fade > 0 else { awake = true; return }
                try? await Task.sleep(nanoseconds: UInt64(fade * 1_000_000_000))
                guard !Task.isCancelled else { return }
                awake = false
            }
            .accessibilityHidden(true)
        }
    }

    private func layout(_ area: CGSize, insets: EdgeInsets) -> some View {
        let landscape = area.width > area.height
        let unit = (landscape ? 54.0 : 50.0) * size
        let margin = 16.0
        let bottom = area.height - margin - (landscape ? 0 : 10)
        // Croix à gauche, A B X Y à droite, en bas ; L et R au-dessus ; ⧉ et ☰ vers le centre, en bas
        let dpadCenter = CGPoint(x: margin + unit * 1.55, y: bottom - unit * 1.55 - (landscape ? unit * 0.2 : unit * 1.2))
        let faceCenter = CGPoint(x: area.width - margin - unit * 1.5, y: dpadCenter.y)
        let shoulderY = dpadCenter.y - unit * 2.55
        return ZStack {
            dpad(center: dpadCenter, unit: unit)
            face("y", .alternate, at: CGPoint(x: faceCenter.x, y: faceCenter.y - unit), unit: unit)
            face("x", .secondary, at: CGPoint(x: faceCenter.x - unit, y: faceCenter.y), unit: unit)
            face("b", .back, at: CGPoint(x: faceCenter.x + unit, y: faceCenter.y), unit: unit)
            face("a", .confirm, at: CGPoint(x: faceCenter.x, y: faceCenter.y + unit), unit: unit)
            pad("shoulder_l", .previousTab, size: CGSize(width: unit * 1.9, height: unit * 0.74),
                at: CGPoint(x: dpadCenter.x, y: shoulderY))
            pad("shoulder_r", .nextTab, size: CGSize(width: unit * 1.9, height: unit * 0.74),
                at: CGPoint(x: faceCenter.x, y: shoulderY))
            pad("back", .search, size: CGSize(width: unit * 0.95, height: unit * 0.7),
                at: CGPoint(x: dpadCenter.x + unit * (landscape ? 2.9 : 2.2), y: bottom - unit * 0.35))
            pad("start", .options, size: CGSize(width: unit * 0.95, height: unit * 0.7),
                at: CGPoint(x: faceCenter.x - unit * (landscape ? 2.9 : 2.2), y: bottom - unit * 0.35))
        }
    }

    // MARK: Boutons

    private func face(_ name: String, _ command: NavCommand, at point: CGPoint, unit: CGFloat) -> some View {
        pad(name, command, size: CGSize(width: unit * 0.92, height: unit * 0.92), at: point)
    }

    private func pad(_ name: String, _ command: NavCommand, size: CGSize, at point: CGPoint, angle: Double = 0) -> some View {
        // Flèche tournée d'un quart de tour : la zone de toucher suit l'image (debout au lieu de couchée)
        let quarter = angle == 90 || angle == 270
        let frame = quarter ? CGSize(width: size.height, height: size.width) : size
        return TouchPadButton(image: MenuTouchSettings.image(name), imageSize: size, angle: angle) { pressed in
            touched()
            if pressed {
                if haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                gamepads.virtualPress(command)
            } else {
                gamepads.virtualRelease(command)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .position(point)
    }

    /// Croix : quatre flèches d'ES-DE tournées vers le centre
    private func dpad(center: CGPoint, unit: CGFloat) -> some View {
        let piece = CGSize(width: unit * 0.95, height: unit * 0.73)
        let offset = piece.width / 2 + unit * 0.38
        return ZStack {
            pad("dpad", .left, size: piece, at: CGPoint(x: center.x - offset, y: center.y))
            pad("dpad", .up, size: piece, at: CGPoint(x: center.x, y: center.y - offset), angle: 90)
            pad("dpad", .right, size: piece, at: CGPoint(x: center.x + offset, y: center.y), angle: 180)
            pad("dpad", .down, size: piece, at: CGPoint(x: center.x, y: center.y + offset), angle: 270)
        }
    }

    private func touched() {
        lastTouch = Date()
        if !awake { awake = true }
    }
}

/// Un bouton : appuyé dès que le doigt se pose, relâché quand il se lève
private struct TouchPadButton: View {
    let image: UIImage?
    let imageSize: CGSize
    let angle: Double
    let onChange: (Bool) -> Void
    @State private var down = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Circle().stroke(.white, lineWidth: 2)
            }
        }
        .frame(width: imageSize.width, height: imageSize.height)
        .rotationEffect(.degrees(angle))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(down ? 0.9 : 1)
        .brightness(down ? 0.25 : 0)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard !down else { return }
                down = true
                onChange(true)
            }
            .onEnded { _ in
                down = false
                onChange(false)
            })
    }
}
