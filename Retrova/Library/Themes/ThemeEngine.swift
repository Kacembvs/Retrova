import SwiftUI
import CoreText

/// Thèmes ES-DE installés (Fichiers › Rétrova › themes, comme dans ES-DE), thème choisi et ses réglages,
/// et cache des thèmes lus pour chaque console. Le thème « Linear » de Rétrova (dessiné à la main) reste
/// disponible ; un thème ES-DE se choisit dans Réglages › Thèmes ES-DE.
@MainActor
final class ThemeEngine: ObservableObject {
    static let shared = ThemeEngine()

    static let variantKey = "retrova.esde.variant"
    static let colorSchemeKey = "retrova.esde.colorScheme"
    static let fontSizeKey = "retrova.esde.fontSize"
    static let aspectRatioKey = "retrova.esde.aspectRatio"

    /// Thèmes installés : dossier → capacités
    @Published private(set) var installed: [String: ThemeCapabilities] = [:]
    /// Change à chaque thème lu (les vues se redessinent)
    @Published private(set) var revision = 0

    private var cache: [String: ThemeSet] = [:]
    private var loading: Set<String> = []

    static var root: URL { Storage.documents.appendingPathComponent("themes", isDirectory: true) }

    /// Valeur du réglage Interface › Thème pour un thème ES-DE : « esde:<dossier> »
    static func themeValue(_ folder: String) -> String { "esde:" + folder }

    /// Dossier du thème ES-DE choisi, s'il y en a un
    static var selectedFolder: String? {
        let value = UserDefaults.standard.string(forKey: InterfacePreference.theme) ?? "linear"
        guard value.hasPrefix("esde:") else { return nil }
        return String(value.dropFirst(5))
    }

    init() { reloadInstalled() }

    func reloadInstalled() {
        try? FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        var found: [String: ThemeCapabilities] = [:]
        for folder in folders where FileManager.default.fileExists(atPath: folder.appendingPathComponent("theme.xml").path) {
            found[folder.lastPathComponent] = ThemeCapabilities.read(folder)
        }
        installed = found
        invalidate()
    }

    func invalidate() {
        cache.removeAll()
        loading.removeAll()
        revision += 1
    }

    // MARK: Réglages du thème

    func selection(for folder: String, screenRatio: Double) -> ThemeSelection {
        let caps = installed[folder] ?? ThemeCapabilities(themeName: folder)
        let defaults = UserDefaults.standard
        func pick(_ key: String, _ list: [String]) -> String? {
            let wanted = defaults.string(forKey: key + "." + folder)
            return list.contains(wanted ?? "") ? wanted : list.first
        }
        var selection = ThemeSelection()
        selection.variant = pick(Self.variantKey, caps.variants.map(\.name))
        selection.colorScheme = pick(Self.colorSchemeKey, caps.colorSchemes.map(\.name))
        selection.fontSize = pick(Self.fontSizeKey, caps.fontSizes)
        let wantedRatio = defaults.string(forKey: Self.aspectRatioKey + "." + folder)
        if let wantedRatio, wantedRatio != "automatic", caps.aspectRatios.contains(wantedRatio) {
            selection.aspectRatio = wantedRatio
        } else if !caps.aspectRatios.isEmpty {
            selection.aspectRatio = ThemeAspectRatio.closest(to: screenRatio, among: caps.aspectRatios)
        }
        if !caps.languages.isEmpty {
            selection.language = caps.languages.first { $0.hasPrefix("fr") } ?? caps.languages.first { $0 == "en_US" }
                ?? caps.languages.first
        }
        return selection
    }

    // MARK: Variables système (comme es_systems.xml d'ES-DE)

    /// Système d'ES-DE d'une case de l'accueil : console, ou collection automatique
    struct SystemInfo: Hashable {
        var name: String
        var fullName: String
        var theme: String
        var isCollection: Bool
    }

    static func system(for slot: HomeSlot) -> SystemInfo {
        switch slot {
        case .console(let console):
            return SystemInfo(name: console.folderName, fullName: console.name, theme: console.folderName, isCollection: false)
        case .collection(let kind):
            let theme: String
            switch kind {
            case .all: theme = "auto-allgames"
            case .favorites: theme = "auto-favorites"
            case .lastplayed: theme = "auto-lastplayed"
            }
            return SystemInfo(name: theme.replacingOccurrences(of: "auto-", with: ""), fullName: kind.title, theme: theme, isCollection: true)
        }
    }

    private static func variables(_ system: SystemInfo) -> [String: String] {
        let skip = "\u{8}"
        return [
            "system.name": system.name,
            "system.fullName": system.fullName,
            "system.theme": system.theme,
            "system.name.autoCollections": system.isCollection ? system.name : skip,
            "system.name.customCollections": skip,
            "system.name.noCollections": system.isCollection ? skip : system.name,
            "system.fullName.autoCollections": system.isCollection ? system.fullName : skip,
            "system.fullName.customCollections": skip,
            "system.fullName.noCollections": system.isCollection ? skip : system.fullName,
            "system.theme.autoCollections": system.isCollection ? system.theme : skip,
            "system.theme.customCollections": skip,
            "system.theme.noCollections": system.isCollection ? skip : system.theme
        ]
    }

    // MARK: Lecture (en arrière-plan, gardée en mémoire)

    /// Thème lu pour un système ; nil tant qu'il se lit (la vue se redessine quand il est prêt)
    func theme(_ folder: String, system: SystemInfo, screenRatio: Double) -> ThemeSet? {
        let selection = self.selection(for: folder, screenRatio: screenRatio)
        let key = "\(folder)|\(system.theme)|\(selection.hashValue)"
        if let set = cache[key] { return set }
        guard !loading.contains(key) else { return nil }
        loading.insert(key)
        let caps = installed[folder] ?? ThemeCapabilities(themeName: folder)
        let url = Self.root.appendingPathComponent(folder, isDirectory: true)
        let vars = Self.variables(system)
        Task.detached(priority: .userInitiated) {
            let set = ThemeLoader.load(theme: url, system: vars, selection: selection, capabilities: caps)
            await MainActor.run {
                let engine = ThemeEngine.shared
                guard engine.loading.contains(key) else { return }
                engine.loading.remove(key)
                engine.cache[key] = set
                engine.revision += 1
            }
        }
        return nil
    }
}

// MARK: - Ressources des thèmes (images, SVG, polices)

@MainActor
final class ThemeAssets {
    static let shared = ThemeAssets()
    private let images = NSCache<NSString, UIImage>()
    private var fonts: [String: String] = [:]
    private var pending: [String: [(UIImage?) -> Void]] = [:]

    init() { images.countLimit = 300 }

    /// Image d'un thème ou d'un média (PNG, JPG, WebP, GIF ; SVG rendu une fois puis gardé)
    func image(_ path: String, height: CGFloat, completion: @escaping (UIImage?) -> Void) {
        let isSVG = path.lowercased().hasSuffix(".svg")
        let bucket = isSVG ? max(64, (height / 64).rounded(.up) * 64) : 0
        let key = "\(path)|\(Int(bucket))" as NSString
        if let image = images.object(forKey: key) { completion(image); return }
        if pending[key as String] != nil { pending[key as String]?.append(completion); return }
        pending[key as String] = [completion]
        let finish: (UIImage?) -> Void = { [weak self] image in
            guard let self else { return }
            if let image { self.images.setObject(image, forKey: key) }
            let waiting = self.pending.removeValue(forKey: key as String) ?? []
            waiting.forEach { $0(image) }
        }
        let url = URL(fileURLWithPath: path)
        if isSVG {
            SVGRasterizer.shared.render(url, height: min(1200, bucket), completion: finish)
        } else {
            Task.detached(priority: .userInitiated) {
                let image = CoverLoader.decode(url, maxPixel: 1600)
                await MainActor.run { finish(image) }
            }
        }
    }

    /// Police d'un thème (TTF / OTF), enregistrée une fois
    func fontName(_ path: String?) -> String? {
        guard let path else { return nil }
        if let known = fonts[path] { return known.isEmpty ? nil : known }
        let url = URL(fileURLWithPath: path) as CFURL
        var name = ""
        if let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url) as? [CTFontDescriptor],
           let first = descriptors.first,
           let postScript = CTFontDescriptorCopyAttribute(first, kCTFontNameAttribute) as? String {
            CTFontManagerRegisterFontsForURL(url, .process, nil)
            name = postScript
        }
        fonts[path] = name
        return name.isEmpty ? nil : name
    }

    func font(_ path: String?, size: CGFloat) -> Font {
        if let name = fontName(path) { return .custom(name, fixedSize: max(1, size)) }
        return .system(size: max(1, size), weight: .regular)
    }
}
