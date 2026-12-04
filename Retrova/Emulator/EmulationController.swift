import UIKit

/// Ce que l'écran de jeu attend d'un émulateur, quel qu'il soit (cœur libretro ou moteur PS2 intégré).
/// Les sauvegardes d'état sont asynchrones : le moteur PS2 les écrit sur son propre fil.
protocol EmulationController: AnyObject {
    var onError: ((String) -> Void)? { get set }
    var onStarted: (() -> Void)? { get set }
    var onFirstFrame: (() -> Void)? { get set }
    /// 1 = normale, 2 ou 3 = avance rapide
    var speed: Int { get set }
    var statsText: String { get }
    func pauseEmulation()
    func resumeEmulation()
    func stopEmulation()
    /// `done(réussi, vignette)` sur le fil principal
    func saveState(to path: String, done: @escaping (Bool, UIImage?) -> Void)
    func loadState(from path: String, done: @escaping (Bool) -> Void)
    /// Réglages modifiés pendant la partie qui s'appliquent sans relancer (aucun par défaut)
    func applyLiveSettings()
}

extension EmulationController {
    func applyLiveSettings() {}
}

extension RetrovaEmulatorViewController: EmulationController {
    func saveState(to path: String, done: @escaping (Bool, UIImage?) -> Void) {
        let ok = saveState(toPath: path)
        done(ok, ok ? snapshot() : nil)
    }

    func loadState(from path: String, done: @escaping (Bool) -> Void) {
        done(loadState(fromPath: path))
    }
}
