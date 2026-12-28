import SwiftUI

/// Commandes du joueur 1 annoncées par le moteur pour le jeu lancé
final class CoreInputs: ObservableObject {
    struct Input {
        let isAnalog: Bool
        var isGun = false
        let stick: Int
        let id: Int
        let name: String
    }
    static let shared = CoreInputs()
    @Published private(set) var list: [Input] = []
    /// Le jeu en cours a un pistolet branché : l'image se vise au doigt
    @Published private(set) var gun = false

    private init() {
        read()
        NotificationCenter.default.addObserver(forName: Notification.Name("RetrovaCoreInputsChanged"), object: nil, queue: .main) { [weak self] _ in self?.read() }
    }

    private func read() {
        gun = RetrovaGunIsActive()
        list = RetrovaCoreInputs().compactMap { item in
            guard let device = item["device"] as? Int, let index = item["index"] as? Int,
                  let id = item["id"] as? Int, let name = item["name"] as? String else { return nil }
            return Input(isAnalog: device == 5, isGun: device == 4, stick: index, id: id, name: name)
        }
    }
}

/// Manette d'arcade adaptée au jeu lancé (Naomi, Atomiswave, Neo Geo, Dreamcast, CPS, Arcade).
/// Naomi / Atomiswave : seulement les boutons du jeu, avec le nom qu'ils portent sur la borne. Table tirée de Flycast (Resources/naomi_controls.tsv, produite par
/// scripts/make_naomi_controls.py). Neo Geo et Dreamcast : Resources/arcade_profiles.tsv ; tous leurs boutons restent
/// à l'écran (menus, jeu réglé autrement), ceux du jeu en grand. Dreamcast sans profil : manette de la console.
struct ArcadeCabinet {
    struct Control {
        let key: String
        let label: String
        /// Rôle dans le jeu, sous la lettre du bouton (« A », « SHOT »), dans les mots du jeu
        var role = ""
        var color: String? = nil
    }
    var buttons: [Control] = []
    /// Directions qui servent de boutons (marche avant / arrière de Crazy Taxi, changement de vue)
    var extras: [Control] = []
    var pedals: [Control] = []
    /// Volant ou manche analogique : la boule ne doit pas appuyer sur les directions
    var steering = false
    /// Second stick à la place des gros boutons, qui passent en rangée (Robotron, Smash TV…)
    var rightStick = false
    /// Jeu de pistolet : l'image se touche pour tirer, il reste RELOAD, la croix (menus des consoles) et peu de boutons
    var isGun = false
    var hasReload = true
    var hasCross = false
    var coinLabel = "COIN"
    var hasCoin = true
    /// Manette de la console (stick, croix, quatre boutons en losange, gâchettes) au lieu de la borne
    var isPad = false
    /// Quatre boutons en arc, comme sur une borne Neo Geo
    var inArc = false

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
            return parts.count == 2 ? Control(key: parts[0], label: short[parts[1]] ?? parts[1]) : nil
        }
    }

    /// Mots de la borne gardés en anglais, comme le jeu les affiche ; seuls les plus longs sont raccourcis
    private static let short = [
        "GAS PEDAL": "GAS", "BRAKE PEDAL": "BRAKE", "VIEW CHANGE": "VIEW", "DRIVE GEAR": "DRIVE", "REVERSE GEAR": "REVERSE"
    ]

    /// Jeu inconnu de la table (copie en un seul fichier) : quatre boutons numérotés
    static let unknown = ArcadeCabinet(buttons: [("b", "1"), ("a", "2"), ("y", "3"), ("x", "4")].map { Control(key: $0.0, label: $0.1) })

    static func supports(_ console: Console) -> Bool {
        [.naomi, .neogeo, .dreamcast, .cps1, .cps2, .cps3, .arcade].contains(console)
    }

    static func forGame(_ game: Game?, console: Console, inputs: [CoreInputs.Input], gun: Bool) -> ArcadeCabinet {
        if gun { return pistol(game, console: console, inputs: inputs) }
        switch console {
        case .neogeo: return neoGeo(game)
        case .dreamcast: return dreamcast(game)
        case .cps1, .cps2, .cps3, .arcade: return announced(inputs)
        default: return naomi(game)
        }
    }

    // MARK: Neo Geo, Dreamcast

    private struct Profile { let console: String; let name: String; let buttons: [Control]; let kind: String }

    private static let profiles: [Profile] = {
        guard let url = Bundle.main.url(forResource: "arcade_profiles", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let list = text.split(separator: "\n").compactMap { line -> Profile? in
            guard !line.hasPrefix("#") else { return nil }
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 4 else { return nil }
            let buttons = f[2].split(separator: "|").compactMap { item -> Control? in
                let p = item.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
                return p.count == 3 ? Control(key: p[0], label: p[1], role: p[2]) : nil
            }
            return Profile(console: f[0], name: f[1], buttons: buttons, kind: f[3])
        }
        return list.sorted { $0.name.count > $1.name.count }   // le nom le plus long d'abord : « crazytaxi2 » avant « crazytaxi »
    }()

    /// Profil d'un jeu de console, reconnu par son titre, son fichier ou son dossier
    private static func findProfile(_ game: Game?, console: String) -> Profile? {
        guard let game else { return nil }
        let plain = NaomiGame.plain
        let names = [plain(game.title), plain(game.url.deletingPathExtension().lastPathComponent),
                     plain(game.url.deletingLastPathComponent().lastPathComponent)]
        return profiles.first { profile in profile.console == console && names.contains { $0.contains(profile.name) } }
    }

    // MARK: Pistolet

    /// Réglage par console : « Pistolet au doigt »
    static func gunKey(_ console: Console) -> String { "retrova.gun.\(console.hardware.rawValue)" }
    static func canHaveGun(_ console: Console) -> Bool { [.naomi, .dreamcast, .arcade, .nes].contains(console.hardware) }

    /// Pistolet à brancher au lancement. Arcade : le moteur le dira lui-même.
    static func gunMode(_ game: Game) -> RetrovaGunMode {
        let console = game.console.hardware
        guard canHaveGun(console), UserDefaults.standard.object(forKey: gunKey(console)) as? Bool ?? true else { return .off }
        switch console {
        case .arcade: return .auto
        case .naomi: return naomiGun(game) == nil ? .off : .on
        case .dreamcast: return findProfile(game, console: "dreamcast")?.kind == "pistolet" ? .on : .off
        case .nes: return findProfile(game, console: "nes")?.kind == "pistolet" ? .on : .off
        default: return .off
        }
    }

    /// Boutons d'un jeu de pistolet Naomi / Atomiswave, sinon nil. Une gâchette, aucun stick, et pas de saut (Outtrigger).
    private static func naomiGun(_ game: Game?) -> [Control]? {
        guard let game else { return nil }
        guard let fields = naomiFields(game), fields[2].isEmpty else { return nil }
        let all = controls(fields[1])
        guard all.contains(where: { $0.label == "TRIGGER" || $0.label == "PUMP" }), !all.contains(where: { $0.label == "JUMP" }) else { return nil }
        return all
    }

    private static func pistol(_ game: Game?, console: Console, inputs: [CoreInputs.Input]) -> ArcadeCabinet {
        var cabinet = ArcadeCabinet()
        cabinet.isGun = true
        switch console {
        case .naomi:
            // Fusil à pompe (Atomiswave) : la pompe est le premier bouton du pistolet
            cabinet.buttons = (naomiGun(game) ?? []).filter { $0.label != "TRIGGER" }
                .map { $0.label == "PUMP" ? Control(key: "a", label: "PUMP") : $0 }
        case .dreamcast:
            cabinet.buttons = [Control(key: "a", label: "B", color: "blue")]
            cabinet.hasCross = true
            cabinet.hasCoin = false
        case .nes:
            cabinet.buttons = [Control(key: "b", label: "B", color: "red"), Control(key: "a", label: "A", color: "red")]
            cabinet.hasCross = true
            cabinet.hasReload = false
            cabinet.coinLabel = "SELECT"
        default:
            // FinalBurn Neo : numéros RETRO_DEVICE_ID_LIGHTGUN_* des boutons autres que la gâchette
            let keys = [3: "a", 4: "y", 8: "x"]
            for input in inputs where input.isGun {
                if let key = keys[input.id], !cabinet.buttons.contains(where: { $0.key == key }) {
                    cabinet.buttons.append(Control(key: key, label: buttonName(input.name.uppercased())))
                }
            }
            // Volant et pistolet (Lucky & Wild) : la boule conduit
            cabinet.steering = inputs.contains { $0.isAnalog && $0.stick == 0 && !$0.name.contains("(Fake") }
            for input in inputs where cabinet.steering && !input.isAnalog && !input.isGun && padKeys.indices.contains(input.id) {
                let label = buttonName(input.name.uppercased())
                if ["ACCEL", "BRAKE", "GAS", "PEDAL"].contains(where: { label.contains($0) }) {
                    cabinet.buttons.append(Control(key: padKeys[input.id], label: label))
                }
            }
        }
        return cabinet
    }

    /// Couleurs des bornes Neo Geo
    private static let neoGeoButtons = [("b", "A", "red"), ("a", "B", "yellow"), ("y", "C", "green"), ("x", "D", "blue")]
        .map { Control(key: $0.0, label: $0.1, color: $0.2) }

    private static func neoGeo(_ game: Game?) -> ArcadeCabinet {
        var cabinet = ArcadeCabinet(buttons: neoGeoButtons)
        cabinet.inArc = true
        guard let game else { return cabinet }
        let name = game.url.deletingPathExtension().lastPathComponent.lowercased()
        // Version modifiée ou régionale : les commandes du jeu d'origine
        let names = [name, ArcadeTitles.shared.parent(of: name) ?? name]
        if let profile = profiles.first(where: { profile in
            profile.console == "neogeo" && names.contains { $0.hasPrefix(profile.name) }
        }) {
            cabinet.buttons = neoGeoButtons.map { button in
                var button = button
                button.role = profile.buttons.first { $0.key == button.key }?.role ?? ""
                return button
            }
        }
        return cabinet
    }

    /// Boutons et couleurs de la manette Dreamcast (A en bas, B à droite, X à gauche, Y en haut)
    private static let dreamcastButtons = [("b", "A", "red"), ("a", "B", "blue"), ("y", "X", "yellow"), ("x", "Y", "green"),
                                           ("l2", "L", "white"), ("r2", "R", "white")]
        .map { Control(key: $0.0, label: $0.1, color: $0.2) }

    private static func dreamcast(_ game: Game?) -> ArcadeCabinet {
        var cabinet = ArcadeCabinet()
        cabinet.hasCoin = false
        guard let profile = findProfile(game, console: "dreamcast") else {
            cabinet.isPad = true
            cabinet.buttons = dreamcastButtons
            return cabinet
        }
        cabinet.steering = profile.kind == "course"
        cabinet.buttons = profile.buttons.filter { $0.key != "up" }.map { button in
            var button = button
            button.color = dreamcastButtons.first { $0.key == button.key }?.color
            return button
        }
        var used = Set(cabinet.buttons.map(\.key))
        if profile.kind == "course" {
            cabinet.pedals = [Control(key: "l2", label: "BRAKE"), Control(key: "r2", label: "ACCEL")]
            used.formUnion(["l2", "r2"])
        }
        cabinet.extras = dreamcastButtons.filter { !used.contains($0.key) }
            + profile.buttons.filter { $0.key == "up" }.map { Control(key: "up", label: $0.role) }
        return cabinet
    }

    // MARK: Arcade, CPS (commandes annoncées par FinalBurn Neo)

    /// Touches de Rétrova, dans l'ordre des numéros libretro (RETRO_DEVICE_ID_JOYPAD_*)
    private static let padKeys = ["b", "y", "select", "start", "up", "down", "left", "right", "a", "x", "l", "r", "l2", "r2", "l3", "r3"]
    /// Pupitre à six boutons : poings en haut, pieds en bas (disposition FinalBurn Neo)
    private static let fighterKeys = ["y", "x", "l", "b", "a", "r"]
    /// Moteur muet (jeu pas encore démarré) : le pupitre à six boutons, numéroté
    private static let sixButtons = ArcadeCabinet(buttons: fighterKeys.enumerated().map { Control(key: $1, label: "\($0 + 1)") })

    private static func announced(_ inputs: [CoreInputs.Input]) -> ArcadeCabinet {
        // « Fake » : doublure croix/stick ajoutée par le moteur, pas une commande de la borne
        let real = inputs.filter { !$0.name.contains("(Fake Digital") && !$0.name.contains("(Fake Left") }
        guard !real.isEmpty else { return sixButtons }
        var cabinet = ArcadeCabinet()
        let leftAxes = real.filter { $0.isAnalog && $0.stick == 0 }
        let rightAxes = real.filter { $0.isAnalog && $0.stick == 1 }
        cabinet.steering = !leftAxes.isEmpty
        cabinet.rightStick = Set(rightAxes.map(\.id)).count == 2

        var seen = Set<String>(), controls: [Control] = [], fighter = false
        for input in real where !input.isAnalog && padKeys.indices.contains(input.id) {
            let key = padKeys[input.id], name = input.name.uppercased()
            guard key != "select", key != "start", !seen.contains(key) else { continue }
            // Réglages de la borne : rien à faire sous les pouces
            if ["SERVICE", "TEST", "VOLUME", "DIAG"].contains(where: { name.hasPrefix($0) }) { continue }
            if ["up", "down", "left", "right"].contains(key) {
                // Direction rebaptisée à côté d'un volant : c'est un bouton (levier de vitesse…)
                guard cabinet.steering, name.range(of: #"\b(UP|DOWN|LEFT|RIGHT)$"#, options: .regularExpression) == nil || name.contains("SHIFT")
                else { continue }
            }
            if name.contains("3X ") { fighter = true }
            seen.insert(key)
            controls.append(Control(key: key, label: buttonName(name)))
        }
        if fighter {
            func rank(_ c: Control) -> Int { fighterKeys.firstIndex(of: c.key) ?? 9 }
            controls = controls.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        }
        let pedals = controls.filter { (c: Control) -> Bool in ["ACCEL", "BRAKE", "GAS", "PEDAL"].contains { c.label.contains($0) } }
        if (1...2).contains(pedals.count) {
            cabinet.pedals = pedals
            controls.removeAll { c in pedals.contains { $0.key == c.key } }
        }
        // Un seul axe à droite (manette des gaz, tourelle) : deux petits boutons
        if !cabinet.rightStick, let axis = rightAxes.first {
            let name = buttonName(axis.name.uppercased()), vertical = axis.id == 1
            cabinet.extras = [Control(key: vertical ? "r_y_minus" : "r_x_minus", label: "\(name) \(vertical ? "▲" : "◀")"),
                              Control(key: vertical ? "r_y_plus" : "r_x_plus", label: "\(name) \(vertical ? "▼" : "▶")")]
        }
        cabinet.buttons = Array(controls.prefix(6))
        // Deux rangées de petits boutons au plus
        let small = Array(controls.dropFirst(6)) + cabinet.extras
        let room = cabinet.pedals.isEmpty && !cabinet.rightStick ? 8 : max(0, 8 - cabinet.buttons.count - (cabinet.rightStick ? cabinet.pedals.count : 0))
        cabinet.extras = Array(small.prefix(room))
        return cabinet
    }

    /// Nom écrit sur le bouton, dans les mots du moteur : « BUTTON 1 » → « 1 », « BUTTON 3 (ROTATE) » → « ROTATE »
    private static func buttonName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespaces), note = ""
        if let open = name.firstIndex(of: "("), open != name.startIndex {
            note = name[name.index(after: open)...].trimmingCharacters(in: CharacterSet(charactersIn: ") "))
            name = name[..<open].trimmingCharacters(in: .whitespaces)
        }
        for word in ["BUTTONS ", "BUTTON ", "FIRE "] where name.hasPrefix(word) {
            let rest = String(name.dropFirst(word.count))
            if word == "BUTTONS " { return rest.replacingOccurrences(of: "3X ", with: "3 ") }
            if rest.count <= 2 { return note.isEmpty || note == "DIGITAL" ? rest : note }
        }
        if name == "BUTTON" { return "1" }
        return name.replacingOccurrences(of: "ACCELERATOR", with: "ACCEL").replacingOccurrences(of: "ACCELERATE", with: "ACCEL")
    }

    // MARK: Naomi, Atomiswave

    /// Jeux déjà reconnus (fil principal) : la manette se redessine souvent, le fichier n'est lu qu'une fois
    private static var recognized: [String: [String]] = [:]

    /// Ligne de la table pour ce jeu : nom de borne, sinon étiquette écrite dans le jeu, sinon titre du fichier
    private static func naomiFields(_ game: Game) -> [String]? {
        let url = game.launchURL ?? game.url
        if let fields = table[url.deletingPathExtension().lastPathComponent.lowercased()] { return fields }
        if let known = recognized[url.path] { return known.isEmpty ? nil : known }
        let names = [game.title, game.url.deletingPathExtension().lastPathComponent, url.deletingPathExtension().lastPathComponent]
        let fields = NaomiGame.identify(url, names: names) { table[$0] != nil }.flatMap { table[$0] }
        recognized[url.path] = fields ?? []
        return fields
    }

    private static func naomi(_ game: Game?) -> ArcadeCabinet {
        guard let game else { return unknown }
        guard let fields = naomiFields(game) else { return unknown }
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
            case ...1: return (0.12, [p(0.33, 0.29)])
            case 2: return (0.115, [p(0.50, 0.21), p(0.25, 0.34)])
            case 3: return (0.103, [p(0.53, 0.18), p(0.39, 0.37), p(0.19, 0.46)])
            case 4: return (0.098, [p(0.53, 0.22), p(0.37, 0.40), p(0.17, 0.33), p(0.33, 0.16)])
            default: return (0.088, [p(0.57, 0.41), p(0.38, 0.48), p(0.18, 0.48), p(0.57, 0.20), p(0.38, 0.27), p(0.18, 0.27), p(0.38, 0.68), p(0.18, 0.68)])
            }
        }
        switch count {
        case ...1: return (0.115, [p(0.27, 0.55)])
        case 2: return (0.108, [p(0.39, 0.467), p(0.165, 0.597)])
        case 3: return (0.096, [p(0.425, 0.437), p(0.30, 0.617), p(0.12, 0.697)])
        case 4: return (0.089, [p(0.435, 0.480), p(0.275, 0.640), p(0.105, 0.560), p(0.265, 0.395)])
        default: return (0.083, [p(0.455, 0.667), p(0.28, 0.727), p(0.10, 0.727), p(0.455, 0.477), p(0.28, 0.537), p(0.10, 0.537), p(0.28, 0.917), p(0.10, 0.917)])
        }
    }

    /// A, B, C, D en arc sous le pouce
    private static func arc(landscape: Bool) -> (radius: CGFloat, points: [CGPoint]) {
        landscape ? (0.092, [CGPoint(x: 0.56, y: 0.17), CGPoint(x: 0.45, y: 0.345), CGPoint(x: 0.27, y: 0.44), CGPoint(x: 0.145, y: 0.27)])
                  : (0.085, [CGPoint(x: 0.450, y: 0.420), CGPoint(x: 0.345, y: 0.585), CGPoint(x: 0.185, y: 0.685), CGPoint(x: 0.100, y: 0.500)])
    }

    func overlay(size: CGSize, stick: Bool) -> ControlSkin.Overlay {
        let landscape = size.width > size.height
        let ballStick = stick || steering
        // Unité bornée : sur iPad, la manette garde une taille de téléphone au lieu de grandir avec l'écran
        let unit = landscape ? min(size.height, size.width * 0.47) : min(size.width, size.height * 0.47)
        var descs: [ControlSkin.Desc] = []
        /// x et y en unités depuis un coin du bas (gauche ou droit) ou le milieu
        enum Edge { case left, right, middle }
        func add(_ names: [String], _ edge: Edge, _ x: CGFloat, _ y: CGFloat, _ hw: CGFloat, _ hh: CGFloat, round: Bool, image: String?,
                 range: CGFloat = 1.15, analog: Bool = false, floats: Bool = false, label: String? = nil, role: String? = nil, dark: Bool = false, labelY: CGFloat = 0) {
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
                                          label: label, role: role?.isEmpty == false ? role : nil, darkLabel: dark, labelY: labelY, floats: floats))
        }
        /// Croix : une image, huit zones tactiles
        func addCross(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
            let step = r * 0.66, q = r * 0.34
            add([], .left, x, y, r, r, round: false, image: "ps1-dpad.png")
            for (name, dx, dy) in [("up", 0, 1), ("down", 0, -1), ("left", -1, 0), ("right", 1, 0)] as [(String, CGFloat, CGFloat)] {
                add([name], .left, x + dx * step, y + dy * step, q, q, round: false, image: nil)
            }
            for (h, dx) in [("left", -1), ("right", 1)] as [(String, CGFloat)] {
                for (v, dy) in [("up", 1), ("down", -1)] as [(String, CGFloat)] {
                    add([h, v], .left, x + dx * step, y + dy * step, q * 0.8, q * 0.8, round: false, image: nil)
                }
            }
        }

        if isPad {
            // Manette de la console : stick au-dessus de la croix, comme sur l'original
            let x: CGFloat = landscape ? 0.32 : 0.25
            if ballStick {
                let y: CGFloat = landscape ? 0.60 : 0.63, r: CGFloat = landscape ? 0.17 : 0.18
                add([], .left, x, y, r, r, round: true, image: "ps1-stick-base.png", floats: true)
                add(["analog_left"], .left, x, y, r, r, round: true, image: "ps1-stick.png", range: 1.15, analog: true, floats: true)
                addCross(x, 0.21, 0.145)
            } else {
                addCross(x, landscape ? 0.34 : 0.50, 0.20)
            }
            let cx: CGFloat = landscape ? 0.32 : 0.265, cy: CGFloat = landscape ? 0.36 : 0.56, gap: CGFloat = 0.135
            let places: [String: (CGFloat, CGFloat)] = ["b": (0, -gap), "a": (-gap, 0), "y": (gap, 0), "x": (0, gap)]
            for button in buttons {
                let color = button.color ?? "red"
                if let (dx, dy) = places[button.key] {
                    add([button.key], .right, cx + dx, cy + dy, 0.088, 0.088, round: true, image: "arcade-\(color).png",
                        label: button.label, dark: Self.darkText.contains(color))
                } else {
                    add([button.key], button.key == "l2" ? .left : .right, landscape ? 0.20 : 0.165, landscape ? 0.90 : 0.93, 0.13, 0.052,
                        round: false, image: "arcade-pill.png", label: button.label)
                }
            }
            if landscape {
                add(["start"], .right, 0.32, 0.73, 0.105, 0.042, round: false, image: "arcade-pill.png", label: "START")
            } else {
                add(["start"], .right, 0.265, 0.21, 0.105, 0.042, round: false, image: "arcade-pill.png", label: "START")
            }
            return ControlSkin.Overlay(alpha: 1, descs: descs, stickPressesDpad: false)
        }

        // Boule d'arcade, ou croix si le joueur a coupé le joystick
        if isGun {
            // La main droite tire dans l'image : RELOAD et la croix sous le pouce gauche, les autres boutons au bord droit
            let left: CGFloat = landscape ? 0.21 : 0.24
            if steering {
                let y: CGFloat = landscape ? 0.33 : 0.62, r: CGFloat = landscape ? 0.17 : 0.18
                add([], .left, left, y, r, r, round: true, image: "arcade-base.png", floats: true)
                add(["analog_left"], .left, left, y, r, r, round: true, image: "arcade-ball.png", range: 1.3, analog: true, floats: true)
            } else if hasReload {
                let r: CGFloat = hasCross ? (landscape ? 0.115 : 0.14) : (landscape ? 0.155 : 0.17)
                let y: CGFloat = hasCross ? (landscape ? 0.53 : 0.72) : (landscape ? 0.36 : 0.56)
                add(["r"], .left, left, y, r, r, round: true, image: "arcade-red.png", label: "RELOAD")
            }
            if hasCross {
                let y: CGFloat = landscape ? 0.21 : 0.40, r: CGFloat = landscape ? 0.17 : 0.155
                addCross(left, hasReload ? y : (landscape ? 0.33 : 0.55), hasReload ? r : 0.19)
            }
            let (radius, points) = Self.slots(buttons.count, landscape: false)
            for (index, control) in buttons.prefix(landscape ? 3 : 4).enumerated() {
                let color = control.color ?? Self.colors[index + 1]
                add([control.key], .right, landscape ? 0.21 : points[index].x, landscape ? 0.20 + 0.215 * CGFloat(index) : points[index].y,
                    landscape ? 0.095 : radius, landscape ? 0.095 : radius, round: true, image: "arcade-\(color).png",
                    label: control.label, dark: Self.darkText.contains(color))
            }
            // MENU toujours là : toucher l'image tire, au lieu de faire revenir la barre du haut
            let small: [(String, String, Edge, CGFloat, CGFloat)] = landscape
                ? [("menu", "MENU", .left, 0.21, 0.88), ("select", coinLabel, .left, 0.21, 0.76), ("start", "START", .right, 0.21, 0.88)]
                : [("select", coinLabel, .middle, -0.23, 0.15), ("menu", "MENU", .middle, 0, 0.15), ("start", "START", .middle, 0.23, 0.15)]
            for (key, label, edge, x, y) in small where key != "select" || hasCoin {
                add([key], edge, x, y, 0.105, 0.042, round: false, image: "arcade-pill.png", label: label)
            }
            return ControlSkin.Overlay(alpha: 1, descs: descs, stickPressesDpad: false, sharesScreen: true)
        }

        let ball: (x: CGFloat, y: CGFloat, r: CGFloat) = landscape ? (0.32, 0.31, 0.21) : (0.25, 0.567, 0.205)
        if ballStick {
            add([], .left, ball.x, ball.y, ball.r, ball.r, round: true, image: "arcade-base.png", floats: true)
            add(["analog_left"], .left, ball.x, ball.y, ball.r, ball.r, round: true, image: "arcade-ball.png", range: 1.4, analog: true, floats: true)
        } else {
            addCross(ball.x, ball.y, ball.r)
        }

        // Jeu à pédales : elles prennent la place des gros boutons, qui passent en rangée au-dessus
        var row = extras
        if rightStick {
            row = buttons + pedals + extras
            add([], .right, ball.x, ball.y, ball.r, ball.r, round: true, image: "arcade-base.png")
            add(["analog_right"], .right, ball.x, ball.y, ball.r, ball.r, round: true, image: "arcade-ball.png", range: 1.2, analog: true)
        } else if pedals.isEmpty {
            let (radius, points) = inArc ? Self.arc(landscape: landscape) : Self.slots(buttons.count, landscape: landscape)
            for (index, control) in buttons.prefix(points.count).enumerated() {
                let color = control.color ?? Self.colors[index]
                add([control.key], .right, points[index].x, points[index].y, radius, radius, round: true, image: "arcade-\(color).png",
                    label: control.label, role: control.role, dark: Self.darkText.contains(color))
            }
        } else {
            row = buttons + extras
            let gasKey = (pedals.first { $0.key == "r2" } ?? pedals.first { !$0.label.contains("BRAKE") } ?? pedals.last)?.key
            for control in pedals {
                let gas = control.key == gasKey
                add([control.key], .right, gas ? 0.16 : 0.385, landscape ? (gas ? 0.31 : 0.27) : (gas ? 0.587 : 0.547),
                    gas ? 0.095 : 0.085, gas ? 0.155 : 0.12, round: false, image: "arcade-pedal.png", label: control.label, labelY: -0.34)
            }
        }
        // Petits boutons en rangées de quatre, alignées à droite. Six boutons ronds montent plus haut : la rangée aussi
        let rowTop: CGFloat = landscape ? (pedals.isEmpty ? 0.655 : 0.60) : (pedals.isEmpty && !rightStick && buttons.count > 4 ? 0.95 : 0.90)
        for (index, control) in row.enumerated() {
            let line = index / 4, inLine = min(4, row.count - line * 4)
            add([control.key], .right, 0.13 + 0.245 * CGFloat(inLine - 1 - index % 4), rowTop + 0.10 * CGFloat(line), 0.112, 0.043,
                round: false, image: "arcade-pill.png",
                label: control.role.isEmpty ? control.label : "\(control.label) · \(control.role)")
        }

        // Pièce et départ : petits, loin des pouces
        if !hasCoin {
            add(["start"], landscape ? .right : .middle, landscape ? 0.27 : 0, landscape ? 0.84 : 0.167, 0.105, 0.042,
                round: false, image: "arcade-pill.png", label: "START")
        } else if landscape {
            add(["select"], .left, 0.27, 0.72, 0.105, 0.042, round: false, image: "arcade-pill.png", label: "COIN")
            add(["start"], .right, 0.27, 0.87, 0.105, 0.042, round: false, image: "arcade-pill.png", label: "START")
        } else {
            add(["select"], .middle, -0.115, 0.167, 0.095, 0.038, round: false, image: "arcade-pill.png", label: "COIN")
            add(["start"], .middle, 0.115, 0.167, 0.095, 0.038, round: false, image: "arcade-pill.png", label: "START")
        }
        return ControlSkin.Overlay(alpha: 1, descs: descs, stickPressesDpad: !steering)
    }
}
