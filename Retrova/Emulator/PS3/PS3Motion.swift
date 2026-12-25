import CoreMotion
import GameController
import UIKit

/// Détecteur de mouvement de la manette PS3 (SIXAXIS), envoyé au moteur 60 fois par seconde.
///
/// Source : la manette si elle a ses propres capteurs (DualSense, DualShock 4…), sinon l'iPhone — il est tenu
/// en main en tactile et bouge avec la Kishi. L3 + R3 ensemble jouent une série de gestes vifs, pour une manette sans
/// capteur quand le téléphone est posé, ou un jeu qui ne reconnaît pas le geste. Repères et échelles repris d'ARMSX3 (MotionMath.swift, GPL-2.0).
final class PS3Motion {
    typealias Send = (_ x: UInt16, _ y: UInt16, _ z: UInt16, _ yaw: UInt16) -> Void
    private typealias Vector = (x: Double, y: Double, z: Double)

    private enum Tuning {
        static let interval = 1.0 / 60
        /// Mouvement plus faible que cela (en g) : tremblement de la main, ignoré sur l'iPhone
        static let tremor = 0.15
        /// Geste joué par L3 + R3 : durée de chaque geste de la série
        static let gestureStep = 0.4
        /// Unités du moteur : 0 à 1023, repos à 512
        static let perG = 113.0
        static let perRadian = 78.31
    }

    private let send: Send
    private let phone = CMMotionManager()
    private var timer: Timer?
    private var activated: [GCController] = []
    private var last: [UInt16] = []
    /// Inclinaison de l'iPhone tenu normalement, lue comme « à plat » ; nil = à relever à la prochaine mesure
    private var grip: Double?
    private var gripOrientation: UIInterfaceOrientation?
    private var sticksHeld: Set<Int> = []
    private var gestureStart: TimeInterval?

    /// Série de gestes vifs (accélérations en g, rotation en rad/s) : torsions et coups dans chaque sens, puis
    /// manette couchée d'un côté et de l'autre. Le jeu y trouve celui qu'il attend.
    private static let gestures: [(x: Double, z: Double, yaw: Double)] = [
        (3.5, 0, 6), (-3.5, 0, -6), (3.5, 0, -6), (-3.5, 0, 6), (0, 0, 6), (0, 0, -6),
        (3.5, 0, 0), (-3.5, 0, 0), (0, 3.5, 0), (0, -3.5, 0)
    ]

    /// Pour le journal : d'où viennent les mesures et l'étendue des valeurs envoyées au jeu
    private var source = "aucune"
    private var range: [(low: UInt16, high: UInt16)] = []
    private var gesturesPlayed = 0

    init(send: @escaping Send) { self.send = send }

    func start() {
        guard timer == nil else { return }
        grip = nil
        phone.deviceMotionUpdateInterval = Tuning.interval
        let timer = Timer(timeInterval: Tuning.interval, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        if timer != nil { report() }
        timer?.invalidate()
        timer = nil
        phone.stopDeviceMotionUpdates()
        activated.forEach { $0.motion?.sensorsActive = false }
        activated = []
        sticksHeld = []
        gestureStart = nil
        last = []
        emit((0, -1, 0), yaw: 0)
        last = []
    }

    /// La position actuelle de l'iPhone devient la position de repos (début et reprise du jeu)
    func recentre() { grip = nil }

    /// L3 (0) et R3 (1) : enfoncés ensemble, ils jouent le mouvement
    func stickButton(_ index: Int, pressed: Bool) {
        DispatchQueue.main.async { [self] in
            guard timer != nil else { return }
            if pressed { sticksHeld.insert(index) } else { sticksHeld.remove(index) }
            if sticksHeld.count == 2, gestureStart == nil {
                gestureStart = CACurrentMediaTime()
                gesturesPlayed += 1
            }
        }
    }

    private func tick() {
        // Les capteurs de l'iPhone restent la solution de secours : une manette peut annoncer des capteurs sans rien mesurer
        var reading: (a: Vector, yaw: Double)?
        for controller in GCController.controllers() where reading == nil && controller.extendedGamepad != nil {
            if let sensors = controller.motion { reading = self.reading(sensors, of: controller) }
        }
        if !phone.isDeviceMotionActive, phone.isDeviceMotionAvailable, reading == nil { phone.startDeviceMotionUpdates() }
        if playGesture() { return }
        if let reading {
            source = "manette"
            emit(reading.a, yaw: reading.yaw)
        } else if let sample = phone.deviceMotion {
            source = "iPhone"
            read(sample)
        }
    }

    private func playGesture() -> Bool {
        guard let start = gestureStart else { return false }
        let t = CACurrentMediaTime() - start
        let step = Int(t / Tuning.gestureStep)
        // Un appui joue la série entière ; boutons maintenus, elle recommence
        if step >= Self.gestures.count {
            gestureStart = sticksHeld.count == 2 ? CACurrentMediaTime() : nil
            return gestureStart != nil
        }
        let gesture = Self.gestures[step]
        let push = sin(Double.pi * (t / Tuning.gestureStep - Double(step)))
        emit((gesture.x * push, -1, gesture.z * push), yaw: gesture.yaw * push)
        return true
    }

    /// Mesure des capteurs de la manette ; nil si elle n'en a pas ou s'ils ne renvoient rien
    private func reading(_ sensors: GCMotion, of controller: GCController) -> (a: Vector, yaw: Double)? {
        if sensors.sensorsRequireManualActivation && !sensors.sensorsActive {
            sensors.sensorsActive = true
            if !activated.contains(where: { $0 === controller }) { activated.append(controller) }
        }
        let a: Vector
        if sensors.hasGravityAndUserAcceleration {
            let g = sensors.gravity, m = sensors.userAcceleration
            a = (g.x + m.x, g.y + m.y, g.z + m.z)
        } else {
            a = (sensors.acceleration.x, sensors.acceleration.y, sensors.acceleration.z)
        }
        guard a.x != 0 || a.y != 0 || a.z != 0 else { return nil }
        return (a, -sensors.rotationRate.y)
    }

    private func report() {
        let names = ["X", "Y", "Z", "rotation"]
        let text = zip(names, range).map { "\($0) \($1.low)-\($1.high)" }.joined(separator: ", ")
        BuiltInJIT.trace("Mouvements PS3 : source \(source), \(text.isEmpty ? "rien envoyé" : text), L3 + R3 : \(gesturesPlayed) fois")
        range = []
        gesturesPlayed = 0
        source = "aucune"
    }

    private func read(_ sample: CMDeviceMotion) {
        let orientation = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.interfaceOrientation }.first ?? .portrait
        if orientation != gripOrientation {
            gripOrientation = orientation
            grip = nil
        }
        let gravity = Self.onScreen(sample.gravity.x, sample.gravity.y, sample.gravity.z, orientation)
        let move = Self.onScreen(sample.userAcceleration.x, sample.userAcceleration.y, sample.userAcceleration.z, orientation)
        let rest = grip ?? atan2(-gravity.z, -gravity.y)
        grip = rest
        var a = Self.pitched(gravity, by: -rest)
        if (move.x * move.x + move.y * move.y + move.z * move.z).squareRoot() >= Tuning.tremor {
            let m = Self.pitched(move, by: -rest)
            a = (a.x + m.x, a.y + m.y, a.z + m.z)
        }
        // Rotation autour de la verticale, quelle que soit la façon de tenir le téléphone
        let g = sample.gravity, r = sample.rotationRate
        let length = (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot()
        emit(a, yaw: length > 0 ? (r.x * g.x + r.y * g.y + r.z * g.z) / length : 0)
    }

    private func emit(_ a: Vector, yaw: Double) {
        func value(_ v: Double, _ scale: Double) -> UInt16 {
            v.isFinite ? UInt16(max(0, min(1023, (512 + v * scale).rounded()))) : 512
        }
        let values = [value(a.x, Tuning.perG), value(a.y, Tuning.perG), value(a.z, Tuning.perG), value(yaw, Tuning.perRadian)]
        guard values != last else { return }
        last = values
        if range.isEmpty { range = values.map { ($0, $0) } }
        for (i, value) in values.enumerated() { range[i] = (min(range[i].low, value), max(range[i].high, value)) }
        send(values[0], values[1], values[2], values[3])
    }

    /// Axes du téléphone vers ceux de l'écran tel qu'il est tourné
    private static func onScreen(_ x: Double, _ y: Double, _ z: Double, _ orientation: UIInterfaceOrientation) -> Vector {
        switch orientation {
        case .landscapeRight: return (-y, x, z)
        case .landscapeLeft: return (y, -x, z)
        case .portraitUpsideDown: return (-x, -y, z)
        default: return (x, y, z)
        }
    }

    private static func pitched(_ v: Vector, by angle: Double) -> Vector {
        (v.x, v.y * cos(angle) - v.z * sin(angle), v.y * sin(angle) + v.z * cos(angle))
    }
}
