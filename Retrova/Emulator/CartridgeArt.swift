import SwiftUI
import UIKit

/// Vraies cartouches de l'écran de lancement : une image de face par console (assets/cartridges/<nom>.png), dont
/// l'étiquette est transparente. La jaquette du jeu est posée derrière : les coins arrondis de la coque restent donc
/// nets, sans rien détecter à l'exécution. Une console sans image garde l'ancienne cartouche dessinée par le code.
enum CartridgeArt {
    /// Proportions de l'image (largeur / hauteur) et zone de l'étiquette (x0, y0, x1, y1) en fractions de l'image
    struct Zone {
        let aspect: CGFloat
        let label: CGRect
    }

    private static func z(_ aspect: CGFloat, _ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> Zone {
        Zone(aspect: aspect, label: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
    }

    private static let zones: [String: Zone] = [
        "famicom": z(1.7021, 0.0770, 0.1933, 0.9230, 0.7158),
        "gamegear": z(1.0667, 0.1132, 0.2416, 0.8851, 0.7099),
        "gb": z(0.8812, 0.1227, 0.2852, 0.8754, 0.7770),
        "gba": z(1.6427, 0.1381, 0.2773, 0.8627, 0.8053),
        "gbc": z(0.8550, 0.1100, 0.2731, 0.8929, 0.7748),
        "mastersystem": z(1.4519, 0.0373, 0.0421, 0.9619, 0.2752),
        "megadrive": z(1.3536, 0.1078, 0.0741, 0.8914, 0.7217),
        "n64": z(1.2987, 0.2277, 0.1265, 0.7723, 0.8446),
        "nds": z(0.9463, 0.0881, 0.0714, 0.9119, 0.8112),
        "nes": z(0.9925, 0.0917, 0.2720, 0.9074, 0.6635),
        "ngp": z(1.1994, 0.1054, 0.2360, 0.8919, 0.7155),
        "pcengine": z(0.7500, 0.0328, 0.0401, 0.9683, 0.6964),
        "psvita": z(0.7347, 0.0778, 0.1306, 0.9222, 0.8857),
        "sfc": z(1.5414, 0.0934, 0.0852, 0.9052, 0.4753),
        "snes": z(1.2698, 0.1060, 0.0632, 0.8940, 0.4811),
    ]

    /// Nom de l'image d'une console, ou nil quand on n'en a pas (disquette FDS, Neo Geo, arcade…)
    static func name(for console: Console) -> String? {
        switch console {
        case .nes: return "nes"
        case .famicom: return "famicom"
        case .snes: return "snes"
        case .sfc: return "sfc"
        case .megadrive, .genesis, .sega32x: return "megadrive"
        case .mastersystem: return "mastersystem"
        case .gamegear: return "gamegear"
        case .gb: return "gb"
        case .gbc: return "gbc"
        case .gba: return "gba"
        case .n64: return "n64"
        case .nds: return "nds"
        case .pcengine, .tg16, .supergrafx: return "pcengine"
        case .ngp, .ngpc: return "ngp"
        case .psvita: return "psvita"
        default: return nil
        }
    }

    private static var cache: [String: UIImage] = [:]

    static func art(for console: Console) -> (image: UIImage, zone: Zone)? {
        guard let name = name(for: console), let zone = zones[name] else { return nil }
        if let hit = cache[name] { return (hit, zone) }
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("assets/cartridges/\(name).png"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        cache[name] = image
        return (image, zone)
    }
}

/// Cartouche de face avec la jaquette dans l'étiquette : la jaquette entière (rien n'est rogné, les étiquettes sont
/// larges) sur une copie floue d'elle-même qui remplit le reste
struct ArtCartridgeView: View {
    let image: UIImage
    let zone: CartridgeArt.Zone
    let cover: UIImage?
    let title: String
    let accent: Color
    /// Position du reflet qui balaie l'étiquette (-1 à 1)
    let sheen: CGFloat
    /// Taille de référence : l'image tient dans ce carré, un peu plus large pour les cartouches basses
    let size: CGFloat

    var body: some View {
        let maxW = size * 1.12
        let maxH = size * 1.0
        let w = min(maxW, maxH * zone.aspect)
        let h = w / zone.aspect
        let label = CGRect(x: zone.label.minX * w, y: zone.label.minY * h,
                           width: zone.label.width * w, height: zone.label.height * h)
        ZStack(alignment: .topLeading) {
            labelLayer(label)
                .overlay(
                    // Reflet qui balaie l'étiquette, sous la coque
                    LinearGradient(colors: [.clear, .white.opacity(0.30), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: label.width * 0.22)
                        .offset(x: sheen * label.width * 0.55)
                        .blendMode(.screen)
                )
                .frame(width: label.width, height: label.height)
                .clipped()
                .offset(x: label.minX, y: label.minY)
            Image(uiImage: image).resizable().frame(width: w, height: h)
        }
        .frame(width: w, height: h, alignment: .topLeading)
    }

    @ViewBuilder
    private func labelLayer(_ rect: CGRect) -> some View {
        if let cover {
            ZStack {
                Image(uiImage: cover).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: rect.width, height: rect.height).clipped()
                    .blur(radius: rect.height * 0.08).scaleEffect(1.15)
                Color.black.opacity(0.18)
                Image(uiImage: cover).resizable().aspectRatio(contentMode: .fit)
                    .frame(width: rect.width, height: rect.height)
            }
        } else {
            ZStack {
                accent.opacity(0.75)
                Text(title).font(.system(size: rect.height * 0.14, weight: .bold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center).padding(rect.height * 0.1).minimumScaleFactor(0.5)
            }
        }
    }
}
