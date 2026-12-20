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

    /// Le cadre garde ses proportions (16:9) et se centre ; sur un écran plus large, les bandes des côtés prolongent
    /// le bord du cadre (rien n'est déformé ni rogné)
    static func fittedRect(in size: CGSize) -> CGRect {
        let aspect: CGFloat = 16.0 / 9.0
        guard size.width > 0, size.height > 0 else { return .zero }
        if size.width / size.height > aspect {
            let w = size.height * aspect
            return CGRect(x: (size.width - w) / 2, y: 0, width: w, height: size.height)
        }
        let h = size.width / aspect
        return CGRect(x: 0, y: (size.height - h) / 2, width: size.width, height: h)
    }

    /// Zone du jeu dans la vue, en fractions de la vue
    func gameRect(in size: CGSize) -> CGRect {
        let f = Self.fittedRect(in: size)
        guard size.width > 0, size.height > 0 else { return hole }
        return CGRect(x: (f.minX + hole.minX * f.width) / size.width, y: (f.minY + hole.minY * f.height) / size.height,
                      width: hole.width * f.width / size.width, height: hole.height * f.height / size.height)
    }
}

/// Le cadre, posé au-dessus de l'image du jeu ; ne reçoit aucun toucher
struct ConsoleBezelView: View {
    let bezel: ConsoleBezel
    @State private var image: UIImage?
    @State private var sideEdges: (UIImage, UIImage)?
    @State private var bandEdges: (UIImage, UIImage)?

    var body: some View {
        GeometryReader { geo in
            let f = ConsoleBezel.fittedRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                if let image {
                    if let edges = f.minX > 0 ? sideEdges : bandEdges {
                        if f.minX > 0 {
                            Image(uiImage: edges.0).resizable()
                                .frame(width: f.minX + 1, height: geo.size.height)
                            Image(uiImage: edges.1).resizable()
                                .frame(width: f.minX + 1, height: geo.size.height)
                                .offset(x: f.maxX - 1)
                        } else if f.minY > 0 {
                            Image(uiImage: edges.0).resizable()
                                .frame(width: geo.size.width, height: f.minY + 1)
                            Image(uiImage: edges.1).resizable()
                                .frame(width: geo.size.width, height: f.minY + 1)
                                .offset(y: f.maxY - 1)
                        }
                    }
                    Image(uiImage: image).resizable()
                        .frame(width: f.width, height: f.height)
                        .offset(x: f.minX, y: f.minY)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task {
            let loaded = bezel.image
            sideEdges = loaded.flatMap { Self.edgeStrips($0, sides: true) }
            bandEdges = loaded.flatMap { Self.edgeStrips($0, sides: false) }
            image = loaded
        }
        .accessibilityHidden(true)
    }

    /// Bandes d'un pixel prises au bord du cadre (gauche/droite ou haut/bas), étirées pour combler l'écran
    static func edgeStrips(_ image: UIImage, sides: Bool) -> (UIImage, UIImage)? {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width, h = cg.height
        let r1 = sides ? CGRect(x: 1, y: 0, width: 1, height: h) : CGRect(x: 0, y: 1, width: w, height: 1)
        let r2 = sides ? CGRect(x: w - 2, y: 0, width: 1, height: h) : CGRect(x: 0, y: h - 2, width: w, height: 1)
        guard let a = cg.cropping(to: r1), let b = cg.cropping(to: r2) else { return nil }
        return (UIImage(cgImage: a), UIImage(cgImage: b))
    }
}
