import SwiftUI

/// Couleur d'accent du thème Rétrova classique (Réglages › Interface › Couleur d'accent).
/// Chaque choix a une teinte principale (boutons, sélection, focus) et un second ton (dégradé du logo).
enum AccentChoice: String, CaseIterable, Identifiable {
    case orange, red, pink, purple, blue, teal, green, yellow

    var id: String { rawValue }

    var label: String {
        switch self {
        case .orange: return "Orange"
        case .red: return "Rouge"
        case .pink: return "Rose"
        case .purple: return "Violet"
        case .blue: return "Bleu"
        case .teal: return "Turquoise"
        case .green: return "Vert"
        case .yellow: return "Jaune"
        }
    }

    var primary: Color {
        switch self {
        case .orange: return Color(red: 1.0, green: 0.48, blue: 0.16)
        case .red: return Color(red: 1.0, green: 0.27, blue: 0.27)
        case .pink: return Color(red: 1.0, green: 0.36, blue: 0.64)
        case .purple: return Color(red: 0.66, green: 0.45, blue: 1.0)
        case .blue: return Color(red: 0.25, green: 0.56, blue: 1.0)
        case .teal: return Color(red: 0.12, green: 0.80, blue: 0.76)
        case .green: return Color(red: 0.30, green: 0.82, blue: 0.40)
        case .yellow: return Color(red: 1.0, green: 0.80, blue: 0.14)
        }
    }

    var secondary: Color {
        switch self {
        case .orange: return Color(red: 0.96, green: 0.30, blue: 0.55)
        case .red: return Color(red: 1.0, green: 0.55, blue: 0.20)
        case .pink: return Color(red: 0.70, green: 0.35, blue: 1.0)
        case .purple: return Color(red: 0.30, green: 0.55, blue: 1.0)
        case .blue: return Color(red: 0.20, green: 0.85, blue: 0.85)
        case .teal: return Color(red: 0.30, green: 0.60, blue: 1.0)
        case .green: return Color(red: 0.12, green: 0.78, blue: 0.80)
        case .yellow: return Color(red: 1.0, green: 0.50, blue: 0.16)
        }
    }

    /// Les teintes claires (jaune, vert, turquoise) demandent un texte sombre sur le bouton
    var needsDarkText: Bool { self == .yellow || self == .green || self == .teal }

    static var current: AccentChoice {
        AccentChoice(rawValue: UserDefaults.standard.string(forKey: InterfacePreference.accent) ?? "") ?? .orange
    }
}
