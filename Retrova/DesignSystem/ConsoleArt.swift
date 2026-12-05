import SwiftUI
import UIKit
import WebKit

// MARK: - Logos et fonds des consoles

/// Description d'une console pour l'habillage (assets/consoles.json, même forme que Thèmes/consoles.json) :
/// `{ "id": "ps2", "name": "PlayStation 2", "logo": "assets/logos/consoles/ps2.svg",
///    "heroBackground": "assets/backgrounds/ps2.webp", "accentColor": "#0D2BFF" }`
struct ConsoleArtEntry: Decodable {
    let id: String
    let name: String?
    let logo: String?
    let heroBackground: String?
    let accentColor: String?
}

/// Logo réel de chaque console (badge et filigrane des cartes) et fond facultatif.
/// Ordre de recherche : Fichiers › Rétrova › Thèmes (logos / fonds du joueur), puis les fichiers livrés avec l'app
/// (dossier assets du dépôt). Un SVG est rendu une fois en image (proportions d'origine) puis gardé en cache.
/// Sans aucun fichier, rien n'est renvoyé et l'emblème générique de Rétrova prend le relais.
@MainActor
final class ConsoleArt: ObservableObject {
    static let shared = ConsoleArt()

    @Published private(set) var logos: [Console: UIImage] = [:]
    @Published private(set) var backgrounds: [Console: UIImage] = [:]
    private var requested: Set<Console> = []
    private let entries: [String: ConsoleArtEntry]

    /// Hauteur en points du rendu d'un SVG (assez pour le filigrane plein cadre, en @3x)
    private static let svgRenderHeight: CGFloat = 400
    private static let imageExtensions = ["svg", "pdf", "png", "webp", "jpg", "jpeg"]

    private init() {
        var map: [String: ConsoleArtEntry] = [:]
        let sources = [Bundle.main.url(forResource: "consoles", withExtension: "json", subdirectory: "assets"),
                       Storage.themes.appendingPathComponent("consoles.json")]
        for url in sources.compactMap({ $0 }) {
            guard let data = try? Data(contentsOf: url),
                  let list = try? JSONDecoder().decode([ConsoleArtEntry].self, from: data) else { continue }
            for entry in list { map[entry.id] = entry }   // le fichier du joueur passe après, donc l'emporte
        }
        entries = map
    }

    func entry(_ console: Console) -> ConsoleArtEntry? { entries[console.rawValue] }

    /// Couleur d'accent imposée par le manifeste (sinon celle du constructeur)
    func accent(_ console: Console) -> Color? { entry(console)?.accentColor.flatMap(Color.init(hex:)) }

    /// Charge (une fois) le logo et le fond de la console ; la vue se redessine quand ils arrivent
    func load(_ console: Console) {
        guard !requested.contains(console) else { return }
        requested.insert(console)
        if let file = logoFile(console) {
            Self.image(at: file, height: Self.svgRenderHeight) { [weak self] image in
                if let image { self?.logos[console] = image }
            }
        }
        if let file = backgroundFile(console), let image = UIImage(contentsOfFile: file.path) {
            backgrounds[console] = image
        }
    }

    // MARK: Fichiers

    private func candidates(in folder: URL, console: Console) -> [URL] {
        let names = Array(Set([console.rawValue, console.folderName]))
        return names.flatMap { name in Self.imageExtensions.map { folder.appendingPathComponent("\(name).\($0)") } }
    }

    private func bundled(_ relative: String?) -> URL? {
        guard let relative, let base = Bundle.main.resourceURL else { return nil }
        let url = base.appendingPathComponent(relative)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func logoFile(_ console: Console) -> URL? {
        let fm = FileManager.default
        if let own = candidates(in: Storage.logos, console: console).first(where: { fm.fileExists(atPath: $0.path) }) { return own }
        if let listed = bundled(entry(console)?.logo) { return listed }
        let folder = Bundle.main.resourceURL?.appendingPathComponent("assets/logos/consoles")
        return folder.flatMap { candidates(in: $0, console: console).first(where: { fm.fileExists(atPath: $0.path) }) }
    }

    private func backgroundFile(_ console: Console) -> URL? {
        let fm = FileManager.default
        let own = Storage.themes.appendingPathComponent("fonds")
        if let file = candidates(in: own, console: console).first(where: { fm.fileExists(atPath: $0.path) }) { return file }
        return bundled(entry(console)?.heroBackground)
    }

    // MARK: Rendu

    private static func image(at url: URL, height: CGFloat, completion: @escaping (UIImage?) -> Void) {
        switch url.pathExtension.lowercased() {
        case "svg": SVGRasterizer.shared.render(url, height: height, completion: completion)
        case "pdf": completion(pdfImage(url, height: height))
        default: completion(UIImage(contentsOfFile: url.path))
        }
    }

    /// Première page d'un PDF vectoriel, dessinée à la hauteur voulue sans déformer
    private static func pdfImage(_ url: URL, height: CGFloat) -> UIImage? {
        guard let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        guard box.height > 0 else { return nil }
        let size = CGSize(width: box.width * height / box.height, height: height)
        return UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: size.width / box.width, y: -size.height / box.height)
            cg.translateBy(x: -box.minX, y: -box.minY)
            cg.drawPDFPage(page)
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

    private static var cacheFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Logos", isDirectory: true)
    }

    private func cacheURL(for job: Job) -> URL {
        let date = (try? job.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let key = "\(job.url.path)|\(Int(date))|\(Int(job.height))".data(using: .utf8)!.base64EncodedString()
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
            let size = CGSize(width: (job.height * dims[0] / dims[1]).rounded(.up), height: job.height)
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
