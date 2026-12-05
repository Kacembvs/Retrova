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
    private var requested: Set<Console> = []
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
