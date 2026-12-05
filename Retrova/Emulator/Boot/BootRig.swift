import SwiftUI
import UIKit

// MARK: - Séquence de démarrage : la console réelle

/// Visuels et géométrie d'une console pour sa séquence de démarrage.
/// Les calques sont des PNG transparents de même taille (même toile, vue de trois quarts), rangés dans
/// assets/boot/<id>/ : ils se superposent donc sans réglage. Seules les positions du mouvement (course du tiroir,
/// place du disque) sont décrites ici, en fractions de la toile (0…1).
struct BootRig {
    let console: Console
    /// Rapport largeur / hauteur de la toile (lu sur console.png quand il existe)
    let canvasAspect: CGFloat
    /// Déplacement du tiroir complètement sorti (fractions de la toile)
    let trayTravel: CGSize
    /// Centre du disque posé dans le tiroir fermé (fractions de la toile) ; il suit ensuite le tiroir
    let discCenter: CGPoint
    /// Diamètre du disque, en fraction de la largeur de la toile
    let discDiameter: CGFloat
    /// Aplatissement du disque vu en plongée (1 = vu de dessus, 0 = vu de profil)
    let discPerspective: CGFloat
    /// Couleur du dessous du disque (DVD PS2 : bleu)
    let discUnderside: Color
    /// Calques fournis (console.png, tray.png, eject_pressed.png, reset_pressed.png, led_red.png,
    /// led_green.png, led_blue.png) et sons facultatifs (eject, tray_open, tray_close, disc, power : .wav / .caf / .m4a)
    let layers: [String: UIImage]
    let sounds: [String: URL]

    static let layerNames = ["console", "tray", "eject_pressed", "reset_pressed", "led_red", "led_green", "led_blue"]
    static let soundNames = ["eject", "tray_open", "tray_close", "disc", "power"]
    /// Calques sans lesquels la séquence n'est pas jouée : la vraie console et son tiroir
    static let requiredLayers = ["console", "tray"]

    /// Réglage par console : séquence de démarrage jouée ou non (activée par défaut)
    static func settingKey(_ console: Console) -> String { "retrova.boot.\(console.rawValue)" }

    static func isEnabled(_ console: Console) -> Bool {
        UserDefaults.standard.object(forKey: settingKey(console)) as? Bool ?? true
    }

    /// Consoles qui ont leur séquence (la PS2 sert de modèle aux suivantes)
    static func supports(_ console: Console) -> Bool { console == .ps2 }

    /// Séquence à jouer pour ce lancement : console prise en charge, réglage activé, et un vrai disque à insérer
    static func shouldPlay(for game: Game) -> Bool {
        supports(game.console) && isEnabled(game.console) && !game.isPS2SystemMenu
    }

    static func load(for console: Console) -> BootRig? {
        guard supports(console) else { return nil }
        let folder = Bundle.main.resourceURL?.appendingPathComponent("assets/boot/\(console.rawValue)")
        var layers: [String: UIImage] = [:]
        for name in layerNames {
            if let url = folder?.appendingPathComponent("\(name).png"), let image = UIImage(contentsOfFile: url.path) {
                layers[name] = image
            }
        }
        // Pas de visuels de la vraie machine : pas de séquence (jamais de console générique), lancement direct
        guard requiredLayers.allSatisfy({ layers[$0] != nil }), let body = layers["console"] else { return nil }
        var sounds: [String: URL] = [:]
        for name in soundNames {
            for ext in ["wav", "caf", "m4a"] {
                if let url = folder?.appendingPathComponent("\(name).\(ext)"), FileManager.default.fileExists(atPath: url.path) {
                    sounds[name] = url
                    break
                }
            }
        }
        let aspect = body.size.width / max(body.size.height, 1)
        switch console {
        case .ps2:
            // PS2 d'origine, à plat, vue de trois quarts face, caméra environ 20° au-dessus
            return BootRig(console: console, canvasAspect: aspect,
                           trayTravel: CGSize(width: -0.03, height: 0.17),
                           discCenter: CGPoint(x: 0.42, y: 0.37),
                           discDiameter: 0.30, discPerspective: 0.42,
                           discUnderside: Color(red: 0.16, green: 0.30, blue: 0.78),
                           layers: layers, sounds: sounds)
        default:
            return nil
        }
    }
}
