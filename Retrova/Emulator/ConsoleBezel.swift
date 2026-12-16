import SwiftUI
import UIKit

/// Cadre de console autour de l'image du jeu, téléphone couché (collection « Nosh01 » de libretro/overlay-borders, MIT,
/// réduite en WebP dans assets/bezels). L'image du jeu se place dans le trou du cadre ; les moteurs libretro reçoivent
/// la zone par RetrovaSetLandscapeRect.
struct ConsoleBezel: Equatable {
    let file: String
    /// Trou de l'écran, en fractions de l'image (depuis le haut à gauche)
    let hole: CGRect

    /// « controller » (automatique, par défaut) : le cadre s'affiche quand une manette est branchée (câble ou Bluetooth) et
    /// la manette tactile disparaît ; sans manette, le cadre disparaît et la manette tactile revient · « off » : jamais
    static let modeKey = "retrova.bezel.mode"
    static func mode() -> String { UserDefaults.standard.string(forKey: modeKey) ?? "controller" }

    private struct Entry: Decodable { let file: String; let x, y, w, h: Double }
    private static let index: [String: ConsoleBezel] = {
        guard let base = Bundle.main.resourceURL?.appendingPathComponent("assets/bezels"),
              let data = try? Data(contentsOf: base.appendingPathComponent("index.json")),
              let entries = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return entries.mapValues { ConsoleBezel(file: $0.file, hole: CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h)) }
    }()

    /// Cadre de la console, sauf moteurs intégrés (ils placent leur image eux-mêmes) et Nintendo DS (deux écrans)
    static func forConsole(_ console: Console) -> ConsoleBezel? {
        guard console != .nds, console.embeddedEngine == nil else { return nil }
        return index[console.rawValue]
    }

    /// Les consoles qui ont un cadre
    static var available: Set<String> { Set(index.keys) }

    var image: UIImage? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("assets/bezels/\(file)") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    /// L'image remplit l'écran (le cadre est en 16:9) ; zone du jeu dans la vue, en fractions
    func gameRect(in size: CGSize) -> CGRect {
        let aspect: CGFloat = 16.0 / 9.0
        var w = size.width, h = size.width / aspect
        if h < size.height { h = size.height; w = h * aspect }   // remplit (rogne les bords si l'écran est plus large)
        let ox = (size.width - w) / 2, oy = (size.height - h) / 2
        return CGRect(x: (ox + hole.minX * w) / size.width, y: (oy + hole.minY * h) / size.height,
                      width: hole.width * w / size.width, height: hole.height * h / size.height)
    }
}

/// Le cadre, posé au-dessus de l'image du jeu ; ne reçoit aucun toucher
struct ConsoleBezelView: View {
    let bezel: ConsoleBezel
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task { image = bezel.image }
        .accessibilityHidden(true)
    }
}
