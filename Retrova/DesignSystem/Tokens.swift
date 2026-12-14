import SwiftUI

/// Système de design de Rétrova : la SEULE source des couleurs, espacements, arrondis, tailles,
/// ombres et animations. Aucune vue ne choisit ses propres valeurs (voir UX_UI_RULES.md § 4).
enum DS {

    // MARK: Couleurs

    /// Thème choisi (Réglages › Interface) : Linear (gris et blanc, façon ES-DE) ou Rétrova classique (orange)
    enum Theme {
        /// Linear, ou un thème ES-DE téléchargé (« esde:<dossier> ») : le reste de l'appli garde l'allure Linear
        static var isLinear: Bool {
            let value = UserDefaults.standard.string(forKey: InterfacePreference.theme) ?? "linear"
            return value == "linear" || value.hasPrefix("esde:")
        }
        static var linear: LinearPalette {
            .named(UserDefaults.standard.string(forKey: InterfacePreference.linearScheme) ?? "dark")
        }
    }

    enum Palette {
        private static var classicAccent: Color { AccentChoice.current.primary }
        /// Couleur de marque (boutons principaux, focus, progression) — blanc avec Linear
        static var accent: Color { Theme.isLinear ? Theme.linear.primary : classicAccent }
        /// Interrupteur activé : gris clair avec Linear (le rond blanc reste visible), accent sinon
        static var toggleOn: Color { Theme.isLinear ? Color(white: 0x8C / 255) : classicAccent }
        /// Texte posé sur une surface couleur d'accent
        static var onAccent: Color {
            Theme.isLinear ? Color(white: 0x24 / 255) : (AccentChoice.current.needsDarkText ? Color(white: 0.10) : .white)
        }
        /// Second ton de marque (dégradé du logo)
        static var accentSecondary: Color {
            Theme.isLinear ? Theme.linear.secondary : AccentChoice.current.secondary
        }
        /// Fond profond de l'app (dark mode premium) — gris Linear avec ce thème
        static var background: Color {
            Theme.isLinear ? Theme.linear.background : Color(red: 0.03, green: 0.03, blue: 0.06)
        }
        /// Surfaces posées sur le fond (lignes, tuiles vides) — panneaux plus sombres avec Linear (303030)
        static var surface: Color { Theme.isLinear ? Color.black.opacity(0.14) : Color.white.opacity(0.06) }
        /// Surface mise en avant (élément choisi au doigt, pastille active)
        static let surfaceRaised = Color.white.opacity(0.14)
        /// Filets et contours discrets
        static let stroke = Color.white.opacity(0.12)
        /// Voile sombre sous une fenêtre ou un badge posé sur une image
        static let scrim = Color.black.opacity(0.6)
        static let textPrimary = Color.white
        static var textSecondary: Color { Theme.isLinear ? Theme.linear.secondary : Color.white.opacity(0.62) }
        static let success = Color(red: 0.30, green: 0.85, blue: 0.45)
        static let warning = Color(red: 1.0, green: 0.62, blue: 0.20)
        static let favorite = Color(red: 1.0, green: 0.82, blue: 0.20)
        /// Actions destructrices (quitter, supprimer)
        static let danger = Color(red: 1.0, green: 0.36, blue: 0.36)
        /// Dégradé du logo Rétrova
        static var brandGradient: LinearGradient {
            LinearGradient(colors: [accent, accentSecondary], startPoint: .leading, endPoint: .trailing)
        }
    }

    // MARK: Espacements (grille de 4 pt)

    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 20
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    // MARK: Arrondis

    enum Radius {
        static let small: CGFloat = 8
        static let medium: CGFloat = 14
        static let large: CGFloat = 22
        static let hero: CGFloat = 30
    }

    // MARK: Tailles

    enum Size {
        /// Cible tactile minimale (accessibilité : 44 × 44 pt)
        static let touchTarget: CGFloat = 44
        /// Vignette d'une ligne de liste
        static let rowThumbnail: CGFloat = 44
        /// Vignette d'une ligne de la bibliothèque : un cadre plus large que haut, la jaquette y tient entière
        static let rowThumbnailWidth: CGFloat = 60
        static let rowThumbnailHeight: CGFloat = 48
        /// Largeur minimale d'une tuile de la grille : le nombre de colonnes en découle (largeur réellement disponible)
        static let gridTileWidth: CGFloat = 112
        /// Largeur d'une jaquette de la rangée « Reprendre »
        static let shelfTileWidth: CGFloat = 116
        /// Proportion des jaquettes (largeur / hauteur)
        static let coverAspect: CGFloat = 0.78
        /// Fiche du jeu en portrait : hauteur au repos, puis repliée quand la liste défile
        static let detailCompactHeight: CGFloat = 112
        static let detailCollapsedHeight: CGFloat = 60
        /// Hauteur de la jaquette dans la fiche portrait (repos / repliée)
        static let detailCoverHeight: CGFloat = 92
        static let detailCoverCollapsedHeight: CGFloat = 44
        static let emblemSmall: CGFloat = 28
        static let emblemMedium: CGFloat = 40
        static let emblemLarge: CGFloat = 52
        /// Touche dessinée dans la barre d'aide manette
        static let hintKey: CGFloat = 22
        /// Largeur maximale des cartes d'information (accueil vide, console vide)
        static let messageCardMaxWidth: CGFloat = 520
    }

    // MARK: Effets

    enum Effect {
        /// Flou du fond d'une jaquette (la même image, étirée)
        static let coverBlur: CGFloat = 18
        static let coverBlurOpacity: Double = 0.5
        /// Halos de couleur du fond d'écran
        static let backdropRadius: CGFloat = 650
        static let backdropPrimaryOpacity: Double = 0.45
        static let backdropSecondaryOpacity: Double = 0.35
        /// Teinte des tuiles de dossier (couleurs de la console, adoucies)
        static let folderTintOpacity: Double = 0.6
    }

    // MARK: Ombres

    enum Elevation {
        static let glowRadius: CGFloat = 22
        static let glowOffset: CGFloat = 8
        static let glowOpacity: Double = 0.4
    }

    // MARK: Animations

    enum Motion {
        /// Déplacement du focus (manette ou toucher)
        static let focus = Animation.easeOut(duration: 0.12)
        /// Entrée / sortie d'un dossier, changement d'affichage
        static let navigate = Animation.easeOut(duration: 0.18)
        /// Carrousel des consoles
        static let carousel = Animation.spring(response: 0.35, dampingFraction: 0.86)
        /// Fond aux couleurs de la console
        static let backdrop = Animation.easeInOut(duration: 0.4)
        /// Variante « Réduire les animations » : un simple fondu, court
        static let reduced = Animation.easeInOut(duration: 0.15)

        /// Animation à utiliser selon le réglage d'accessibilité « Réduire les animations »
        static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation {
            reduceMotion ? reduced : animation
        }
    }

    // MARK: Focus

    enum Focus {
        /// Agrandissement de l'élément ciblé dans la grille
        static let scale: CGFloat = 1.04
        /// Agrandissement d'une ligne de menu ciblée
        static let rowScale: CGFloat = 1.02
        static let strokeWidth: CGFloat = 2
        static let fillOpacity: Double = 0.18
    }
}
