import SwiftUI

/// Commandes d'une borne Naomi / Atomiswave : seulement les boutons du jeu, avec le nom qu'ils portent sur la borne.
/// Table tirée de Flycast (Resources/naomi_controls.tsv, produite par scripts/make_naomi_controls.py).
struct ArcadeCabinet {
    struct Control { let key: String; let label: String }
    var buttons: [Control] = []
    /// Directions qui servent de boutons (marche avant / arrière de Crazy Taxi, changement de vue)
    var extras: [Control] = []
    var pedals: [Control] = []
    /// Volant ou manche analogique : la boule ne doit pas appuyer sur les directions
    var steering = false

    private static let table: [String: [String]] = {
        guard let url = Bundle.main.url(forResource: "naomi_controls", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var table: [String: [String]] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if fields.count == 3 { table[fields[0]] = fields }
        }
        return table
    }()

    private static func controls(_ field: String) -> [Control] {
        field.split(separator: "|").compactMap { item in
            let parts = item.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            return parts.count == 2 ? Control(key: parts[0], label: french[parts[1]] ?? parts[1]) : nil
        }
    }

    private static let french = [
        "ACCEL": "GAZ", "GAS PEDAL": "GAZ", "BRAKE": "FREIN", "BRAKE PEDAL": "FREIN", "HORN": "KLAXON", "VIEW": "VUE",
        "VIEW CHANGE": "VUE", "DRIVE GEAR": "AVANT", "REVERSE GEAR": "ARRIÈRE", "GEAR UP": "VITESSE +", "GEAR DOWN": "VITESSE −",
        "HIGH GEAR": "VITESSE +", "LOW GEAR": "VITESSE −"
    ]

    /// Jeu inconnu de la table (copie en un seul fichier) : quatre boutons numérotés
    static let unknown = ArcadeCabinet(buttons: [("b", "1"), ("a", "2"), ("y", "3"), ("x", "4")].map { Control(key: $0.0, label: $0.1) })

    static func forGame(_ game: Game?) -> ArcadeCabinet {
        guard let game else { return unknown }
        // Un jeu mal nommé est lancé sous son nom de borne (NaomiGame.resolve)
        let name = (game.launchURL ?? game.url).deletingPathExtension().lastPathComponent.lowercased()
        guard let fields = table[name] else { return unknown }
        let axes = controls(fields[2])
        var cabinet = ArcadeCabinet()
        let directions: Set<String> = ["up", "down", "left", "right"]
        for control in controls(fields[1]) {
            if directions.contains(control.key) { cabinet.extras.append(control) } else { cabinet.buttons.append(control) }
        }
        cabinet.steering = axes.contains { $0.key == "steer" }
        cabinet.pedals = ["l2", "r2"].compactMap { key in
            axes.first { $0.key == key }.map { Control(key: key, label: $0.label.isEmpty ? key.uppercased() : $0.label) }
        }
        if cabinet.buttons.isEmpty && cabinet.pedals.isEmpty { cabinet.buttons = unknown.buttons }
        return cabinet
    }

    // MARK: Disposition

    private static let colors = ["red", "yellow", "blue", "green", "white", "orange", "red", "yellow"]
    private static let darkText: Set<String> = ["yellow", "white"]

    /// Places des boutons ronds, en unités de l'écran (largeur debout, hauteur couché), depuis le coin bas droit
    private static func slots(_ count: Int, landscape: Bool) -> (radius: CGFloat, points: [CGPoint]) {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        if landscape {
            switch count {
            case ...2: return (0.115, [p(0.50, 0.21), p(0.25, 0.34)])
            case 3: return (0.103, [p(0.53, 0.18), p(0.39, 0.37), p(0.19, 0.46)])
            case 4: return (0.098, [p(0.53, 0.22), p(0.37, 0.40), p(0.17, 0.33), p(0.33, 0.16)])
            default: return (0.088, [p(0.57, 0.41), p(0.38, 0.48), p(0.18, 0.48), p(0.57, 0.20), p(0.38, 0.27), p(0.18, 0.27), p(0.38, 0.68), p(0.18, 0.68)])
            }
        }
        switch count {
        case ...2: return (0.108, [p(0.39, 0.467), p(0.165, 0.597)])
        case 3: return (0.096, [p(0.425, 0.437), p(0.30, 0.617), p(0.12, 0.697)])
        case 4: return (0.089, [p(0.435, 0.480), p(0.275, 0.640), p(0.105, 0.560), p(0.265, 0.395)])
        default: return (0.083, [p(0.455, 0.667), p(0.28, 0.727), p(0.10, 0.727), p(0.455, 0.477), p(0.28, 0.537), p(0.10, 0.537), p(0.28, 0.917), p(0.10, 0.917)])
        }
    }

    func overlay(size: CGSize, stick: Bool) -> ControlSkin.Overlay {
        let landscape = size.width > size.height
        // Unité bornée : sur iPad, la manette garde une taille de téléphone au lieu de grandir avec l'écran
        let unit = landscape ? min(size.height, size.width * 0.47) : min(size.width, size.height * 0.47)
        var descs: [ControlSkin.Desc] = []
        /// x et y en unités depuis un coin du bas (gauche ou droit) ou le milieu
        enum Edge { case left, right, middle }
        func add(_ names: [String], _ edge: Edge, _ x: CGFloat, _ y: CGFloat, _ hw: CGFloat, _ hh: CGFloat, round: Bool, image: String?,
                 range: CGFloat = 1.15, analog: Bool = false, floats: Bool = false, label: String? = nil, dark: Bool = false, labelY: CGFloat = 0) {
            let px: CGFloat
            switch edge {
            case .left: px = x * unit
            case .right: px = size.width - x * unit
            case .middle: px = size.width / 2 + x * unit
            }
            // SkinMetrics.half : tailles rapportées à un écran 16:9
            let base = landscape ? size.height : size.width, k = SkinMetrics.baseScale
            let w = hw * unit / base / k, h = hh * unit / base / k
            descs.append(ControlSkin.Desc(names: names, x: px / size.width, y: (size.height - y * unit) / size.height,
                                          shape: round ? "radial" : "rect",
                                          hw: landscape ? w * 9 / 16 : w, hh: landscape ? h : h * 9 / 16,
                                          analog: analog, range: range, image: image,
                                          label: label, darkLabel: dark, labelY: labelY, floats: floats))
        }

        // Boule d'arcade, ou croix si le joueur a coupé le joystick
        let ball: (x: CGFloat, y: CGFloat, r: CGFloat) = landscape ? (0.32, 0.31, 0.21) : (0.25, 0.567, 0.205)
        if stick || steering {
            add([], .left, ball.x, ball.y, ball.r, ball.r, round: true, image: "arcade-base.png", floats: true)
            add(["analog_left"], .left, ball.x, ball.y, ball.r, ball.r, round: true, image: "arcade-ball.png", range: 1.4, analog: true, floats: true)
        } else {
            let r = ball.r, step = r * 0.66, q = r * 0.34
            add([], .left, ball.x, ball.y, r, r, round: false, image: "ps1-dpad.png")
            for (name, dx, dy) in [("up", 0, 1), ("down", 0, -1), ("left", -1, 0), ("right", 1, 0)] as [(String, CGFloat, CGFloat)] {
                add([name], .left, ball.x + dx * step, ball.y + dy * step, q, q, round: false, image: nil)
            }
            for (h, dx) in [("left", -1), ("right", 1)] as [(String, CGFloat)] {
                for (v, dy) in [("up", 1), ("down", -1)] as [(String, CGFloat)] {
                    add([h, v], .left, ball.x + dx * step, ball.y + dy * step, q * 0.8, q * 0.8, round: false, image: nil)
                }
            }
        }

        // Jeu à pédales : elles prennent la place des gros boutons, qui passent en rangée au-dessus
        var row = extras
        if pedals.isEmpty {
            let (radius, points) = Self.slots(buttons.count, landscape: landscape)
            for (index, control) in buttons.prefix(points.count).enumerated() {
                let color = Self.colors[index]
                add([control.key], .right, points[index].x, points[index].y, radius, radius, round: true, image: "arcade-\(color).png",
                    label: control.label, dark: Self.darkText.contains(color))
            }
        } else {
            row = buttons + extras
            for control in pedals {
                let gas = control.key == "r2"
                add([control.key], .right, gas ? 0.16 : 0.385, landscape ? (gas ? 0.31 : 0.27) : (gas ? 0.587 : 0.547),
                    gas ? 0.095 : 0.085, gas ? 0.155 : 0.12, round: false, image: "arcade-pedal.png", label: control.label, labelY: -0.34)
            }
        }
        // Petits boutons en rangées de quatre, alignées à droite. Six boutons ronds montent plus haut : la rangée aussi
        let rowTop: CGFloat = landscape ? 0.60 : (pedals.isEmpty && buttons.count > 4 ? 0.95 : 0.90)
        for (index, control) in row.enumerated() {
            let line = index / 4, inLine = min(4, row.count - line * 4)
            add([control.key], .right, 0.13 + 0.245 * CGFloat(inLine - 1 - index % 4), rowTop + 0.10 * CGFloat(line), 0.112, 0.043,
                round: false, image: "arcade-pill.png", label: control.label)
        }

        // Pièce et départ : petits, loin des pouces
        if landscape {
            add(["select"], .left, 0.27, 0.72, 0.105, 0.042, round: false, image: "arcade-pill.png", label: "COIN")
            add(["start"], .right, 0.27, 0.84, 0.105, 0.042, round: false, image: "arcade-pill.png", label: "START")
        } else {
            add(["select"], .middle, -0.115, 0.167, 0.095, 0.038, round: false, image: "arcade-pill.png", label: "COIN")
            add(["start"], .middle, 0.115, 0.167, 0.095, 0.038, round: false, image: "arcade-pill.png", label: "START")
        }
        return ControlSkin.Overlay(alpha: 1, descs: descs, stickPressesDpad: !steering)
    }
}
