import SwiftUI

/// Téléchargeur de thèmes, comme celui d'ES-DE : la liste officielle des thèmes (themes-list d'ES-DE sur
/// GitLab), leurs aperçus, puis le thème choisi téléchargé en .zip depuis GitHub ou GitLab et rangé dans
/// Fichiers › Rétrova › themes › <nom>. ES-DE utilise git ; iOS n'en a pas, d'où l'archive .zip.
@MainActor
final class ThemeCatalog: ObservableObject {
    static let shared = ThemeCatalog()

    /// Dépôt de la liste officielle ; branche « master », sinon « main »
    static let listRepository = "https://gitlab.com/es-de/themes/themes-list/-/raw/"
    static var listBranch = "master"
    static var rawBase: String { listRepository + listBranch + "/" }

    struct Screenshot: Hashable {
        let image: String
        let caption: String
        let base: String
        var url: URL? { URL(string: base + (image.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? image)) }
    }

    struct Entry: Identifiable, Hashable {
        let name: String
        let reponame: String
        let url: String
        let author: String
        let newEntry: Bool
        let deprecated: Bool
        let variants: [String]
        let colorSchemes: [String]
        let aspectRatios: [String]
        let screenshots: [Screenshot]
        var id: String { reponame }
    }

    enum Status: Equatable {
        case idle
        case downloading
        case failed(String)
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var loading = false
    @Published private(set) var listError: String?
    @Published private(set) var status: [String: Status] = [:]

    func refresh() {
        guard !loading else { return }
        loading = true
        listError = nil
        Task {
            var found: [Entry] = []
            for branch in ["master", "main"] where found.isEmpty {
                guard let url = URL(string: Self.listRepository + branch + "/themes.json") else { continue }
                var request = URLRequest(url: url)
                request.cachePolicy = .reloadIgnoringLocalCacheData
                if let reply = try? await URLSession.shared.data(for: request),
                   (reply.1 as? HTTPURLResponse)?.statusCode ?? 200 < 400,
                   let parsed = try? Self.parse(reply.0, base: Self.listRepository + branch + "/"), !parsed.isEmpty {
                    Self.listBranch = branch
                    found = parsed
                }
            }
            if found.isEmpty {
                listError = "Liste des thèmes indisponible (vérifie la connexion)."
            } else {
                entries = found
            }
            loading = false
        }
    }

    private static func parse(_ data: Data, base: String) throws -> [Entry] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var result: [Entry] = []
        var seen: Set<String> = []
        for key in ["themes", "themesAndroid"] {
            for raw in root[key] as? [[String: Any]] ?? [] {
                guard let name = raw["name"] as? String, let repo = raw["reponame"] as? String,
                      let url = raw["url"] as? String, !seen.contains(repo) else { continue }
                seen.insert(repo)
                let shots = (raw["screenshots"] as? [[String: Any]] ?? []).compactMap { shot -> Screenshot? in
                    guard let image = shot["image"] as? String else { return nil }
                    return Screenshot(image: image, caption: shot["caption"] as? String ?? "", base: base)
                }
                result.append(Entry(name: name, reponame: repo, url: url, author: raw["author"] as? String ?? "",
                                    newEntry: raw["newEntry"] as? Bool ?? false,
                                    deprecated: raw["deprecated"] as? Bool ?? false,
                                    variants: raw["variants"] as? [String] ?? [],
                                    colorSchemes: raw["colorSchemes"] as? [String] ?? [],
                                    aspectRatios: raw["aspectRatios"] as? [String] ?? [],
                                    screenshots: shots))
            }
        }
        return result.filter { !$0.deprecated }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func entry(_ reponame: String) -> Entry? { entries.first { $0.reponame == reponame } }

    // MARK: Téléchargement

    func download(_ entry: Entry, use: Bool) {
        guard status[entry.reponame] != .downloading else { return }
        status[entry.reponame] = .downloading
        Task {
            do {
                try await Self.install(entry)
                status[entry.reponame] = .idle
                ThemeEngine.shared.reloadInstalled()
                if use { UserDefaults.standard.set(ThemeEngine.themeValue(entry.reponame), forKey: InterfacePreference.theme) }
            } catch {
                status[entry.reponame] = .failed((error as? ThemeDownloadError)?.message ?? "Téléchargement impossible.")
            }
        }
    }

    func remove(_ folder: String) {
        try? FileManager.default.removeItem(at: ThemeEngine.root.appendingPathComponent(folder, isDirectory: true))
        if ThemeEngine.selectedFolder == folder {
            UserDefaults.standard.set("linear", forKey: InterfacePreference.theme)
        }
        ThemeEngine.shared.reloadInstalled()
    }

    struct ThemeDownloadError: Error { let message: String }

    /// Adresse de l'archive .zip de la branche principale du dépôt (GitHub ou GitLab)
    private static func archiveURL(_ repository: String) async throws -> URL {
        var path = repository
        if path.hasSuffix(".git") { path.removeLast(4) }
        guard let url = URL(string: path), let host = url.host else { throw ThemeDownloadError(message: "Adresse du thème invalide.") }
        let project = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if host.contains("github.com") {
            var branch = "main"
            if let api = URL(string: "https://api.github.com/repos/\(project)"),
               let reply = try? await URLSession.shared.data(from: api),
               let json = try? JSONSerialization.jsonObject(with: reply.0) as? [String: Any],
               let value = json["default_branch"] as? String { branch = value }
            return URL(string: "https://codeload.github.com/\(project)/zip/refs/heads/\(branch)")!
        }
        if host.contains("gitlab") {
            var branch = "main"
            let encoded = project.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? project
            if let api = URL(string: "https://\(host)/api/v4/projects/\(encoded)"),
               let reply = try? await URLSession.shared.data(from: api),
               let json = try? JSONSerialization.jsonObject(with: reply.0) as? [String: Any],
               let value = json["default_branch"] as? String { branch = value }
            let repo = project.split(separator: "/").last.map(String.init) ?? project
            return URL(string: "https://\(host)/\(project)/-/archive/\(branch)/\(repo)-\(branch).zip")!
        }
        return URL(string: path + "/archive/refs/heads/main.zip")!
    }

    private static func install(_ entry: Entry) async throws {
        let source = try await archiveURL(entry.url)
        let (file, response) = try await URLSession.shared.download(from: source)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw ThemeDownloadError(message: "Le dépôt du thème ne répond pas (\(http.statusCode)).")
        }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("theme-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let zip = work.appendingPathComponent("theme.zip")
        try fm.moveItem(at: file, to: zip)
        let extracted = work.appendingPathComponent("files", isDirectory: true)
        try fm.createDirectory(at: extracted, withIntermediateDirectories: true)
        let count = await Task.detached(priority: .userInitiated) { RetrovaUnzip(zip.path, extracted.path, nil) }.value
        guard count > 0 else { throw ThemeDownloadError(message: "Archive du thème illisible.") }
        // L'archive contient un dossier « depot-branche » : le thème est dedans (theme.xml à sa racine)
        var root = extracted
        let inside = (try? fm.contentsOfDirectory(at: extracted, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        if !fm.fileExists(atPath: extracted.appendingPathComponent("theme.xml").path), inside.count == 1, let only = inside.first {
            root = only
        }
        guard fm.fileExists(atPath: root.appendingPathComponent("theme.xml").path) else {
            throw ThemeDownloadError(message: "Ce dépôt ne contient pas de thème ES-DE (theme.xml absent).")
        }
        let destination = ThemeEngine.root.appendingPathComponent(entry.reponame, isDirectory: true)
        try fm.createDirectory(at: ThemeEngine.root, withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: root, to: destination)
    }
}
