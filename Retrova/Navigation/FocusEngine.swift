import SwiftUI
import UIKit
import AudioToolbox

/// Clés des préférences d'interface, déclarées une seule fois
enum InterfacePreference {
    /// Son et vibration légère à chaque déplacement du focus
    static let focusFeedback = "retrova.ui.focusFeedback"
    /// Paysage : l'accueil s'étale sur toute la largeur de l'écran, jusque sous l'île (comme ES-DE sur Android)
    static let landscapeFullWidth = "retrova.ui.landscapeFullWidth"
    /// Dernière console affichée sur l'accueil
    static let homeConsole = "retrova.homeConsole"
    /// Affichage des jeux : liste ou grille
    static let layout = "retrova.layout2"
    /// Parcours : par dossiers ou tous les jeux
    static let scope = "retrova.scope"
    /// Thème de l'interface : « linear » (façon ES-DE, par défaut) ou « classic » (cartes Rétrova)
    static let theme = "retrova.ui.theme"
    /// Couleur d'accent du thème Rétrova classique (voir `AccentChoice`) : « orange » par défaut
    static let accent = "retrova.ui.accent"
    /// Animation d'ouverture de l'appli (le mot « Rétrova » qui s'écrit) : activée par défaut
    static let startAnimation = "retrova.ui.startAnimation"
    /// Son d'ouverture (jeu de sons créé pour Rétrova) : activé par défaut, coupé par le commutateur silencieux de l'iPhone
    static let startSound = "retrova.ui.startSound"
    static let startSoundName = "retrova.ui.startSoundName"
    /// Jouer le son d'ouverture même quand l'iPhone est en mode silencieux
    static let startSoundLoud = "retrova.ui.startSoundLoud"
    /// Couleurs du thème Linear : « dark » (foncé, par défaut), « light » (clair) ou « oled » (noir)
    static let linearScheme = "retrova.ui.linearScheme"
    /// Images des consoles sur l'accueil Linear : « esde » (illustrations du thème Linear, par défaut) ou « photos »
    /// (photos de manettes de Rétrova) ; chacune complète l'autre quand une image manque
    static let systemArtStyle = "retrova.ui.systemArtStyle"
    /// Passage d'une case à l'autre sur l'accueil Linear : « slide » (glisser), « fade » (fondu), « instant »
    static let transition = "retrova.ui.transition"
    /// Écran de veille : délai en minutes (« 0 » = jamais) et type (« slideshow » ou « dim »)
    static let screensaverDelay = "retrova.ui.screensaverDelay"
    static let screensaverType = "retrova.ui.screensaverType"
}

/// Déplacement du focus dans une liste ou une grille, à la manette : une seule règle pour tous les
/// écrans (UX_UI_RULES.md § 1). La liste fait des sauts de `pageStep` avec gauche / droite.
struct FocusGrid {
    let count: Int
    /// 1 pour une liste, le nombre de colonnes pour une grille
    let columns: Int
    /// Saut de gauche / droite dans une liste (défilement rapide)
    static let pageStep = 10

    /// Nouvel index après une commande de direction ; nil si la commande n'est pas une direction
    func move(from index: Int, _ command: NavCommand) -> Int? {
        guard count > 0 else { return nil }
        let last = count - 1
        let current = min(max(index, 0), last)
        let isGrid = columns > 1
        switch command {
        case .up: return max(0, current - columns)
        case .down: return min(last, current + columns)
        case .left: return max(0, current - (isGrid ? 1 : Self.pageStep))
        case .right: return min(last, current + (isGrid ? 1 : Self.pageStep))
        default: return nil
        }
    }
}

/// Retour sensoriel du focus : petite vibration de sélection et léger « tic », désactivables
/// dans Réglages › Commandes.
@MainActor
final class FocusFeedback {
    static let shared = FocusFeedback()
    private let selection = UISelectionFeedbackGenerator()
    private let impact = UIImpactFeedbackGenerator(style: .light)
    /// Son système discret (clic du clavier iOS)
    private static let tickSound: SystemSoundID = 1104

    private var enabled: Bool {
        UserDefaults.standard.object(forKey: InterfacePreference.focusFeedback) as? Bool ?? true
    }

    /// Le focus a bougé
    func moved() {
        guard enabled else { return }
        selection.selectionChanged()
        selection.prepare()
        AudioServicesPlaySystemSound(Self.tickSound)
    }

    /// Une action a été validée (ouvrir, lancer)
    func confirmed() {
        guard enabled else { return }
        impact.impactOccurred()
        impact.prepare()
    }
}
