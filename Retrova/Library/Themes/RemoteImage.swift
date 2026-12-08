import SwiftUI
import CryptoKit

/// Images téléchargées (aperçus des thèmes ES-DE) : trois à la fois au plus, gardées en mémoire et dans le
/// cache de l'appli, un nouvel essai en cas d'échec. AsyncImage lançait toutes les vignettes d'un coup :
/// le serveur en refusait une partie et l'aperçu tournait sans fin.
@MainActor
final class RemoteImageLoader {
    static let shared = RemoteImageLoader()
    private let memory = NSCache<NSURL, UIImage>()
    private var waiting: [URL: [(UIImage?) -> Void]] = [:]
    private var queue: [URL] = []
    private var running = 0
    private let maxRunning = 3

    private nonisolated static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("theme-previews", isDirectory: true)
    }

    private nonisolated static func diskURL(_ url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(String(digest.prefix(32)))
    }

    init() { memory.countLimit = 120 }

    func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    func load(_ url: URL, completion: @escaping (UIImage?) -> Void) {
        if let image = cached(url) { completion(image); return }
        if waiting[url] != nil { waiting[url]?.append(completion); return }
        waiting[url] = [completion]
        // Priorité à la dernière demande (l'aperçu sous le curseur)
        queue.insert(url, at: 0)
        next()
    }

    private func next() {
        while running < maxRunning, !queue.isEmpty {
            let url = queue.removeFirst()
            running += 1
            Task {
                let image = await Self.fetch(url)
                running -= 1
                if let image { memory.setObject(image, forKey: url as NSURL) }
                let callbacks = waiting.removeValue(forKey: url) ?? []
                callbacks.forEach { $0(image) }
                next()
            }
        }
    }

    private nonisolated static func fetch(_ url: URL) async -> UIImage? {
        let disk = diskURL(url)
        if let data = try? Data(contentsOf: disk), let image = UIImage(data: data) { return image }
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_200_000_000) }
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
                  let image = UIImage(data: data) else { continue }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: disk, options: .atomic)
            return image
        }
        return nil
    }
}

/// Image téléchargée, affichée dès qu'elle arrive
struct RemoteImage: View {
    let url: URL?
    var fill = false
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else if failed {
                Image(systemName: "photo").foregroundStyle(DS.Palette.textSecondary)
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            failed = false
            guard let url else { image = nil; failed = true; return }
            if let known = RemoteImageLoader.shared.cached(url) { image = known; return }
            image = nil
            RemoteImageLoader.shared.load(url) { result in
                image = result
                failed = result == nil
            }
        }
    }
}
