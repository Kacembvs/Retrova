import SwiftUI
import UIKit
import WebKit

// MARK: - Logos des consoles

/// Logo de chaque console, livré avec l'app : assets/logos/consoles/<id>.svg (ou .png), où <id> est
/// l'identifiant de la console (ps1, ps2, psp, dreamcast, gamecube, n64, snes, nes, gba, megadrive…).
/// Affiché en badge et en filigrane sur les cartes ; sans fichier, la carte garde son emblème actuel.
@MainActor
final class ConsoleArt: ObservableObject {
    static let shared = ConsoleArt()

    @Published private(set) var logos: [Console: UIImage] = [:]
    /// Grande image de la console pour l'accueil Linear (manette, borne…), si elle existe
    @Published private(set) var systemArt: [Console: UIImage] = [:]
    /// Consoles dont l'image vient des illustrations ES-DE : le logo et l'année y sont déjà dessinés
    @Published private(set) var systemArtLabeled: Set<Console> = []
    private var requested: Set<Console> = []
    private var artRequested: Set<Console> = []

    /// Charge (une fois) l'image de la manette : d'abord celle de l'utilisateur (Thèmes/manettes), sinon celle
    /// livrée avec l'app (assets/systemart). Lue hors du fil principal.
    /// Le style d'images a changé (Réglages › Interface) : tout est relu
    func reloadSystemArt() {
        systemArt = [:]
        systemArtLabeled = []
        artRequested = []
        pendingArt.removeAll()
    }

    /// Images arrivées, publiées ensemble : une seule mise à jour des écrans pour toute une série
    /// (35 consoles qui arrivent une par une redessinaient tout 70 fois : c'était la lenteur des réglages)
    private var pendingArt: [Console: (UIImage, Bool)] = [:]
    private var flushScheduled = false

    private func enqueue(_ console: Console, _ image: UIImage, labeled: Bool) {
        pendingArt[console] = (image, labeled)
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            Task { @MainActor in self?.flushArt() }
        }
    }

    private func flushArt() {
        HangDetector.mark("Images des consoles : mise à jour")
        flushScheduled = false
        guard !pendingArt.isEmpty else { return }
        var art = systemArt
        var labeledSet = systemArtLabeled
        for (console, value) in pendingArt {
            art[console] = value.0
            if value.1 { labeledSet.insert(console) } else { labeledSet.remove(console) }
        }
        pendingArt.removeAll()
        if labeledSet != systemArtLabeled { systemArtLabeled = labeledSet }
        systemArt = art
    }

    func loadSystemArt(_ console: Console) {
        guard !artRequested.contains(console) else { return }
        artRequested.insert(console)
        var names = [console.folderName, console.rawValue]
        names += console.folderAliases.sorted().filter { !names.contains($0) }
        var candidates: [URL] = []
        let bundled = Bundle.main.resourceURL
        let photos = bundled?.appendingPathComponent("assets/systemart")
        let esde = bundled?.appendingPathComponent("assets/systemart-esde")
        let style = UserDefaults.standard.string(forKey: InterfacePreference.systemArtStyle) ?? "esde"
        let order = style == "photos" ? [photos, esde] : [esde, photos]
        for folder in ([Storage.systemArt] + order).compactMap({ $0 }) {
            for name in names {
                for ext in ["png", "webp", "jpg", "jpeg"] { candidates.append(folder.appendingPathComponent("\(name).\(ext)")) }
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            for url in candidates {
                guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { continue }
                // Photo sur fond blanc (Gemini…) : le fond est retiré, l'ombre douce gardée
                let cut = WhiteBackgroundRemover.cutout(image) ?? image
                let ready = cut.preparingForDisplay() ?? cut
                let labeled = esde.map { url.deletingLastPathComponent().standardizedFileURL == $0.standardizedFileURL } ?? false
                Task { @MainActor in self.enqueue(console, ready, labeled: labeled) }
                return
            }
        }
    }
    /// Hauteur en points du rendu d'un SVG (assez pour le filigrane plein cadre)
    private static let svgRenderHeight: CGFloat = 400

    /// Charge (une fois) le logo de la console ; la carte se redessine quand il arrive
    func load(_ console: Console) {
        guard !requested.contains(console) else { return }
        requested.insert(console)
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("assets/logos/consoles") else { return }
        let svg = folder.appendingPathComponent("\(console.rawValue).svg")
        let png = folder.appendingPathComponent("\(console.rawValue).png")
        if FileManager.default.fileExists(atPath: svg.path) {
            SVGRasterizer.shared.render(svg, height: Self.svgRenderHeight) { [weak self] image in
                if let image { self?.logos[console] = image }
            }
        } else if let image = UIImage(contentsOfFile: png.path) {
            logos[console] = image
        }
    }
}

/// Rend un SVG en image transparente avec WebKit (iOS ne lit pas le SVG directement), aux proportions de son
/// viewBox. Un rendu à la fois ; le résultat est gardé dans Caches, invalidé si le fichier change.
@MainActor
final class SVGRasterizer: NSObject, WKNavigationDelegate {
    static let shared = SVGRasterizer()

    private struct Job { let url: URL; let height: CGFloat; let completion: (UIImage?) -> Void }
    private var queue: [Job] = []
    private var current: Job?
    private var webView: WKWebView?
    private var holder: UIView?

    /// Largeur maximale d'un rendu, en points (×3 à l'écran : environ 3 600 pixels)
    private static let maxRenderWidth: CGFloat = 1200

    private static var cacheFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Logos", isDirectory: true)
    }

    private func cacheURL(for job: Job) -> URL {
        let date = (try? job.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let key = "v3|\(job.url.path)|\(Int(date))|\(Int(job.height))".data(using: .utf8)!.base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
        return Self.cacheFolder.appendingPathComponent(String(key.suffix(120)) + ".png")
    }

    func render(_ url: URL, height: CGFloat, completion: @escaping (UIImage?) -> Void) {
        let job = Job(url: url, height: height, completion: completion)
        if let cached = UIImage(contentsOfFile: cacheURL(for: job).path) {
            completion(UIImage(cgImage: cached.cgImage!, scale: UIScreen.main.scale, orientation: .up))
            return
        }
        queue.append(job)
        next()
    }

    private func next() {
        guard current == nil, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        current = job
        let view = webView ?? makeWebView(size: job.height)
        attachIfNeeded()
        guard let svg = try? Data(contentsOf: job.url) else { finish(nil); return }
        // L'image garde les proportions du SVG : on lit sa taille naturelle avant de cadrer la vue
        let html = """
        <html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;padding:0;background:transparent;overflow:hidden}img{display:block;height:100vh;width:auto}</style>
        </head><body><img id="logo" src="data:image/svg+xml;base64,\(svg.base64EncodedString())"></body></html>
        """
        view.loadHTMLString(html, baseURL: nil)
    }

    /// WebKit ne dessine que dans une fenêtre : la vue est posée hors de l'écran, dans un conteneur invisible
    private func makeWebView(size: CGFloat) -> WKWebView {
        let v = WKWebView(frame: CGRect(x: 0, y: 0, width: size, height: size))
        v.isOpaque = false
        v.backgroundColor = .clear
        v.scrollView.backgroundColor = .clear
        v.scrollView.isScrollEnabled = false
        // Sans cela, WebKit décale le contenu sous la barre d'état et coupe le bas du logo
        v.scrollView.contentInsetAdjustmentBehavior = .never
        v.navigationDelegate = self
        let box = UIView(frame: CGRect(x: -20_000, y: 0, width: 4_000, height: 4_000))
        box.isUserInteractionEnabled = false
        box.addSubview(v)
        holder = box
        webView = v
        return v
    }

    private func attachIfNeeded() {
        guard let holder, holder.window == nil else { return }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        (windows.first { $0.isKeyWindow } ?? windows.first)?.addSubview(holder)
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in self.measureAndSnapshot(webView) }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }

    private func measureAndSnapshot(_ view: WKWebView) {
        guard let job = current else { return }
        let script = "(function(){var i=document.getElementById('logo');return i&&i.complete&&i.naturalHeight>0?[i.naturalWidth,i.naturalHeight]:null})()"
        view.evaluateJavaScript(script) { [weak self] value, _ in
            guard let self else { return }
            guard let dims = value as? [Double], dims.count == 2, dims[1] > 0 else { self.finish(nil); return }
            // Logos très larges (« GAME BOY ADVANCE », « NINTENDO DS »…) : WebKit ne capture pas au-delà
            // d'environ 8 000 pixels, on réduit donc la hauteur pour rester sous la largeur maximale
            let aspect = dims[0] / dims[1]
            let height = min(job.height, (Self.maxRenderWidth / aspect).rounded(.down))
            let size = CGSize(width: (height * aspect).rounded(.up), height: height)
            view.frame = CGRect(origin: .zero, size: size)
            // Laisser WebKit reprendre la mise en page à la nouvelle taille avant la capture
            view.evaluateJavaScript("document.body.offsetHeight") { _, _ in
                let config = WKSnapshotConfiguration()
                config.rect = CGRect(origin: .zero, size: size)
                config.afterScreenUpdates = true
                view.takeSnapshot(with: config) { image, _ in
                    if let image, let data = image.pngData() {
                        try? FileManager.default.createDirectory(at: Self.cacheFolder, withIntermediateDirectories: true)
                        try? data.write(to: self.cacheURL(for: job))
                    }
                    self.finish(image)
                }
            }
        }
    }

    private func finish(_ image: UIImage?) {
        let job = current
        current = nil
        job?.completion(image)
        next()
    }
}

extension Color {
    /// « #0D2BFF » ou « 0D2BFF »
    init?(hex: String) {
        let clean = hex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard clean.count == 6, let value = UInt32(clean, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}


/// Retire le fond blanc d'une photo opaque (photo de manette générée sur fond blanc) : seuls les pixels presque
/// blancs reliés au bord deviennent transparents. Seuil haut volontairement : une manette grise claire (Dreamcast,
/// lum. ≈ 200-235) touche directement le fond ; un seuil plus bas la rongeait (essai sur l'image de Kacem, 6 déc.).
/// Une image qui a déjà de la transparence (PNG à fond transparent) est laissée telle quelle.
enum WhiteBackgroundRemover {
    /// Au-dessus : fond ou ombre (si relié au bord et presque sans couleur)
    private static let lightThreshold = 244
    private static let neutralSpread = 20

    static func cutout(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        switch cg.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast: return nil
        default: break
        }
        let width = cg.width, height = cg.height
        guard width > 2, height > 2, width * height <= 16_000_000 else { return nil }
        let space = CGColorSpaceCreateDeviceRGB()
        // Le contexte garde lui-même sa mémoire : on y travaille directement, puis on en tire l'image
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let base = context.data else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = base.bindMemory(to: UInt8.self, capacity: width * height * 4)

        func lum(_ i: Int) -> Int { (Int(pixels[i]) * 299 + Int(pixels[i + 1]) * 587 + Int(pixels[i + 2]) * 114) / 1000 }
        func isBackground(_ p: Int) -> Bool {
            let i = p * 4
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            return lum(i) >= lightThreshold && max(r, g, b) - min(r, g, b) <= neutralSpread
        }
        var visited = [Bool](repeating: false, count: width * height)
        var stack: [Int] = []
        stack.reserveCapacity(4096)
        for x in 0..<width { stack.append(x); stack.append((height - 1) * width + x) }
        for y in 0..<height { stack.append(y * width); stack.append(y * width + width - 1) }
        var backgroundCount = 0
        while let p = stack.popLast() {
            if visited[p] || !isBackground(p) { continue }
            visited[p] = true
            backgroundCount += 1
            let x = p % width, y = p / width
            if x > 0 { stack.append(p - 1) }
            if x < width - 1 { stack.append(p + 1) }
            if y > 0 { stack.append(p - width) }
            if y < height - 1 { stack.append(p + width) }
        }
        // Pas de vrai fond clair autour : on n'y touche pas
        guard backgroundCount > width * height / 10 else { return nil }
        for p in 0..<(width * height) where visited[p] {
            let i = p * 4
            pixels[i] = 0; pixels[i + 1] = 0; pixels[i + 2] = 0; pixels[i + 3] = 0
        }
        guard let output = context.makeImage() else { return nil }
        return UIImage(cgImage: output, scale: image.scale, orientation: image.imageOrientation)
    }
}

// MARK: - Icône d'une console (illustration d'ES-DE)

/// Petite illustration de la console, reprise du thème Linear d'ES-DE (licence MIT), à la place d'un symbole générique.
/// Sans image disponible (ou le temps qu'elle charge), le symbole de la console reste affiché.
struct ConsoleArtIcon: View {
    let console: Console
    var size: CGFloat = 28
    var opacity: Double = 1
    @ObservedObject private var art = ConsoleArt.shared

    var body: some View {
        Group {
            if let image = art.systemArt[console] {
                Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: console.symbol).resizable().scaledToFit().padding(size * 0.2)
            }
        }
        .frame(width: size, height: size)
        .opacity(opacity)
        .accessibilityHidden(true)
        .onAppear { art.loadSystemArt(console) }
    }
}
