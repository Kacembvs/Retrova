import SwiftUI

/// Identité visuelle de chaque console : sa palette (deux tons, du plus clair au plus sombre) et son
/// pictogramme. Fait partie du système de design : aucune autre vue ne définit de couleur de console.
extension Console {
    /// Palette de la console : [ton principal, ton secondaire]
    var colors: [Color] {
        switch self {
        case .dreamcast: return [Color(red: 0.95, green: 0.45, blue: 0.10), Color(red: 0.80, green: 0.15, blue: 0.20)]
        case .ps1: return [Color(white: 0.55), Color(white: 0.30)]
        case .ps2: return [Color(red: 0.10, green: 0.20, blue: 0.60), Color(red: 0.05, green: 0.08, blue: 0.30)]
        // PS3 : noir piano et bleu de l'interface XMB
        case .ps3: return [Color(red: 0.19, green: 0.48, blue: 0.88), Color(red: 0.04, green: 0.06, blue: 0.14)]
        // PS Vita : bleu de son interface à bulles ; Xbox 360 : vert de la bague lumineuse et gris sombre
        case .psvita: return [Color(red: 0.02, green: 0.38, blue: 0.76), Color(red: 0.03, green: 0.10, blue: 0.24)]
        // Première Xbox : noir de la coque et vert du joyau
        case .xbox: return [Color(red: 0.30, green: 0.62, blue: 0.16), Color(red: 0.05, green: 0.07, blue: 0.05)]
        case .xbox360: return [Color(red: 0.45, green: 0.68, blue: 0.12), Color(red: 0.09, green: 0.14, blue: 0.06)]
        case .snes: return [Color(red: 0.55, green: 0.50, blue: 0.80), Color(red: 0.30, green: 0.25, blue: 0.55)]
        case .megadrive: return [Color(red: 0.15, green: 0.15, blue: 0.18), Color(red: 0.75, green: 0.10, blue: 0.12)]
        case .mastersystem: return [Color(red: 0.75, green: 0.12, blue: 0.12), Color(red: 0.12, green: 0.12, blue: 0.14)]
        case .gamegear: return [Color(red: 0.20, green: 0.20, blue: 0.24), Color(red: 0.10, green: 0.35, blue: 0.70)]
        case .gba: return [Color(red: 0.40, green: 0.25, blue: 0.75), Color(red: 0.20, green: 0.10, blue: 0.45)]
        case .gbc: return [Color(red: 0.85, green: 0.20, blue: 0.45), Color(red: 0.25, green: 0.55, blue: 0.85)]
        case .gb: return [Color(red: 0.55, green: 0.65, blue: 0.25), Color(red: 0.25, green: 0.35, blue: 0.15)]
        case .neogeo: return [Color(red: 0.85, green: 0.70, blue: 0.20), Color(red: 0.15, green: 0.12, blue: 0.10)]
        // Neo Geo Pocket : gris anthracite et rouge ; Pocket Color : bleu nuit et or
        case .ngp: return [Color(white: 0.40), Color(red: 0.55, green: 0.10, blue: 0.12)]
        case .ngpc: return [Color(red: 0.20, green: 0.35, blue: 0.70), Color(red: 0.55, green: 0.45, blue: 0.12)]
        case .cps1: return [Color(red: 0.20, green: 0.45, blue: 0.90), Color(red: 0.08, green: 0.12, blue: 0.35)]
        case .cps2: return [Color(red: 0.10, green: 0.65, blue: 0.55), Color(red: 0.05, green: 0.20, blue: 0.25)]
        case .cps3: return [Color(red: 0.90, green: 0.35, blue: 0.15), Color(red: 0.30, green: 0.08, blue: 0.08)]
        case .naomi: return [Color(red: 0.15, green: 0.55, blue: 0.95), Color(red: 0.85, green: 0.45, blue: 0.10)]
        case .arcade: return [Color(red: 0.60, green: 0.20, blue: 0.80), Color(red: 0.10, green: 0.05, blue: 0.25)]
        case .n64: return [Color(red: 0.15, green: 0.55, blue: 0.25), Color(red: 0.70, green: 0.15, blue: 0.15)]
        // GameCube : indigo du boîtier ; Wii : blanc bleuté de l'interface
        case .gamecube: return [Color(red: 0.36, green: 0.30, blue: 0.70), Color(red: 0.12, green: 0.10, blue: 0.30)]
        case .wii: return [Color(red: 0.25, green: 0.70, blue: 0.90), Color(red: 0.10, green: 0.22, blue: 0.35)]
        // PSP : noir piano et bleu de l'interface XMB ; DS : argent et bleu nuit
        case .psp: return [Color(red: 0.20, green: 0.30, blue: 0.55), Color(red: 0.05, green: 0.05, blue: 0.08)]
        case .nds: return [Color(white: 0.62), Color(red: 0.12, green: 0.16, blue: 0.30)]
        // NES : gris de la console et rouge du logo
        case .nes: return [Color(white: 0.55), Color(red: 0.75, green: 0.10, blue: 0.12)]
        case .segacd: return [Color(red: 0.12, green: 0.30, blue: 0.75), Color(red: 0.08, green: 0.08, blue: 0.10)]
        case .sega32x: return [Color(red: 0.85, green: 0.20, blue: 0.15), Color(red: 0.10, green: 0.10, blue: 0.12)]
        // PC Engine : blanc ivoire et orange du logo ; CD : bleu de la CD-ROM²
        case .pcengine: return [Color(red: 0.92, green: 0.50, blue: 0.15), Color(red: 0.35, green: 0.12, blue: 0.08)]
        case .pcenginecd: return [Color(red: 0.25, green: 0.45, blue: 0.85), Color(red: 0.08, green: 0.12, blue: 0.30)]
        // Consoles sœurs : Famicom rouge et blanc, Super Famicom aux boutons colorés, Genesis noir et rouge,
        // TurboGrafx noir et orange, SuperGrafx gris, Atomiswave bleu de Sammy
        case .famicom: return [Color(red: 0.72, green: 0.10, blue: 0.12), Color(red: 0.88, green: 0.85, blue: 0.78)]
        case .fds: return [Color(red: 0.80, green: 0.62, blue: 0.10), Color(red: 0.55, green: 0.10, blue: 0.10)]
        case .sfc: return [Color(red: 0.45, green: 0.40, blue: 0.75), Color(red: 0.75, green: 0.20, blue: 0.25)]
        case .genesis: return [Color(red: 0.12, green: 0.12, blue: 0.14), Color(red: 0.80, green: 0.12, blue: 0.12)]
        case .megacd: return [Color(red: 0.15, green: 0.35, blue: 0.80), Color(red: 0.08, green: 0.08, blue: 0.10)]
        case .tg16: return [Color(red: 0.15, green: 0.15, blue: 0.17), Color(red: 0.92, green: 0.45, blue: 0.10)]
        case .supergrafx: return [Color(white: 0.50), Color(red: 0.20, green: 0.22, blue: 0.45)]
        case .tgcd: return [Color(red: 0.20, green: 0.40, blue: 0.80), Color(red: 0.12, green: 0.12, blue: 0.14)]
        case .atomiswave: return [Color(red: 0.10, green: 0.45, blue: 0.85), Color(red: 0.05, green: 0.12, blue: 0.30)]
        }
    }

    var symbol: String {
        switch self {
        case .dreamcast: return "circle.hexagongrid.fill"
        case .ps1, .ps2, .ps3, .xbox, .xbox360, .gamecube, .segacd, .megacd, .pcenginecd, .tgcd: return "opticaldisc.fill"
        case .fds: return "square.fill"
        case .psp, .psvita: return "rectangle.fill"
        case .nds: return "rectangle.split.1x2.fill"
        case .wii: return "wand.and.rays"
        case .snes, .sfc, .nes, .famicom, .megadrive, .genesis, .sega32x, .mastersystem, .pcengine, .tg16, .supergrafx, .n64:
            return "gamecontroller.fill"
        case .gba, .gbc, .gb, .gamegear, .ngp, .ngpc: return "rectangle.portrait.fill"
        case .neogeo, .cps1, .cps2, .cps3, .naomi, .atomiswave, .arcade: return "arcade.stick"
        }
    }

    /// Ton principal de la console (lueurs, focus de la page console)
    var primaryColor: Color { colors[0] }

    /// Couleur dominante des cartes du carrousel, d'après le constructeur : Sony bleu nuit, Sega bleu électrique,
    /// Nintendo gris, violet ou rouge selon la console, Atari orange foncé
    var cardColors: [Color] {
        switch self {
        case .xbox, .xbox360:
            return [Color(red: 0.24, green: 0.42, blue: 0.06), Color(red: 0.05, green: 0.10, blue: 0.02)]
        case .ps1, .ps2, .ps3, .psp, .psvita:
            return [Color(red: 0.07, green: 0.13, blue: 0.40), Color(red: 0.02, green: 0.03, blue: 0.12)]
        case .dreamcast, .naomi, .megadrive, .genesis, .segacd, .megacd, .sega32x, .mastersystem, .gamegear:
            return [Color(red: 0.00, green: 0.40, blue: 1.00), Color(red: 0.00, green: 0.09, blue: 0.30)]
        case .gamecube, .gba, .snes, .sfc:
            return [Color(red: 0.36, green: 0.25, blue: 0.68), Color(red: 0.10, green: 0.06, blue: 0.22)]
        case .nes, .famicom, .fds, .n64:
            return [Color(red: 0.76, green: 0.09, blue: 0.12), Color(red: 0.17, green: 0.03, blue: 0.04)]
        case .gb, .gbc, .nds, .wii:
            return [Color(white: 0.56), Color(white: 0.16)]
        default:
            if maker == "Atari" { return [Color(red: 0.77, green: 0.32, blue: 0.04), Color(red: 0.23, green: 0.08, blue: 0.01)] }
            return colors
        }
    }

    /// Dégradé de la console (cartes, vignettes sans jaquette)
    var gradient: LinearGradient {
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
