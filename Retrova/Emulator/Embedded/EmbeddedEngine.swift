import UIKit

/// Moteur intégré hors libretro (ARMSX2 pour la PS2, Dolphin pour la GameCube / Wii), chargé à la demande
/// depuis son framework. L'écran de jeu de Rétrova (menu pause, états, tactile, manette, réglages) est le
/// même pour tous : seul ce qui diffère d'un moteur à l'autre passe par ce protocole.
protocol EmbeddedEngine: AnyObject {
    /// Nom affiché dans les statistiques (« ARMSX2 », « Dolphin »)
    var name: String { get }
    var settings: EngineSettings { get }

    /// Charge et prépare le moteur ; nil si tout va bien, sinon le message à montrer
    func prepare(scene: UIWindowScene?) -> String?
    /// Même chose sans retenir l'écran ; `done` est appelé une seule fois, sur le fil principal
    func prepare(scene: UIWindowScene?, done: @escaping (String?) -> Void)
    /// Vérifications juste avant le démarrage (BIOS…) ; nil si tout va bien
    func checkBeforeBoot() -> String?
    /// Vue où le moteur dessine (Metal)
    var gameView: UIView? { get }

    /// Format de l'image, téléphone debout
    var portraitAspect: CGFloat { get }

    /// Au-delà, le jeu n'a pas démarré : on le dit au lieu de rester sur un écran noir
    var bootTimeout: TimeInterval { get }
    /// Étape longue du démarrage à montrer au joueur (nil = rien à dire)
    var bootStatus: String? { get }
    /// Le jeu s'est arrêté sur une erreur pendant la partie
    var runtimeError: String? { get }

    func boot(path: String)
    func stop()
    func setPaused(_ paused: Bool)
    /// En jeu (lancé ou en pause)
    var isRunning: Bool { get }
    /// Entièrement arrêté : un nouveau jeu peut démarrer
    var isIdle: Bool { get }
    /// Erreur du moteur pendant le démarrage, s'il y en a une
    var bootError: String? { get }
    /// Le moteur peut contourner cette erreur de démarrage (vrai : il relance lui-même, on attend de nouveau)
    func recoverBoot(path: String) -> Bool
    /// Repère d'images affichées, pour savoir quand la première image du jeu est à l'écran
    var frameMarker: UInt64 { get }
    func hasShownFrame(since marker: UInt64) -> Bool

    /// 1 = normale, 2 ou 3 = avance rapide
    func setSpeed(_ multiplier: Int)
    var statsText: String { get }

    /// Écrit une valeur de configuration (sans l'appliquer)
    func write(_ value: EngineValue)
    /// Enregistre et applique les réglages (au jeu en cours s'il y en a un)
    func commitSettings()

    func saveState(path: String, done: @escaping (Bool) -> Void)
    func loadState(path: String, done: @escaping (Bool) -> Void)
    /// Image du jeu pour la vignette d'un état
    func captureThumbnail(done: @escaping (UIImage?) -> Void)

    /// Branche (ou débranche) le tactile et la manette de Rétrova sur le moteur
    func connectInput(_ connected: Bool)
}

extension EmbeddedEngine {
    func prepare(scene: UIWindowScene?, done: @escaping (String?) -> Void) { done(prepare(scene: scene)) }
    func checkBeforeBoot() -> String? { nil }
    var bootTimeout: TimeInterval { 60 }
    var portraitAspect: CGFloat { 4.0 / 3.0 }
    var bootStatus: String? { nil }
    var runtimeError: String? { nil }

    /// Envoie tous les réglages du moteur puis les applique
    func applySettings() {
        settings.values.forEach(write)
        commitSettings()
    }
}

/// Fonctions C appelées par un moteur intégré quand il a fini (sauvegarde, chargement, capture) : la
/// closure Swift voyage dans le contexte et n'est appelée qu'une fois.
final class EngineCompletion<T> {
    let done: (T) -> Void
    init(_ done: @escaping (T) -> Void) { self.done = done }

    /// Contexte à passer à la fonction C (retenu jusqu'à l'appel)
    static func context(_ done: @escaping (T) -> Void) -> UnsafeMutableRawPointer {
        Unmanaged.passRetained(EngineCompletion(done)).toOpaque()
    }

    /// Appelée une seule fois avec le contexte reçu de la fonction C
    static func finish(_ context: UnsafeMutableRawPointer?, _ value: T) {
        guard let context else { return }
        Unmanaged<EngineCompletion<T>>.fromOpaque(context).takeRetainedValue().done(value)
    }
}

extension EmbeddedEngine {
    func recoverBoot(path: String) -> Bool { false }
}
