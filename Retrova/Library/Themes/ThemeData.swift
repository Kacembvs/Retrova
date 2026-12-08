import Foundation

// Moteur de thèmes ES-DE pour Rétrova : lecture des thèmes au format d'ES-DE (theme.xml, capabilities.xml),
// avec les mêmes règles qu'ES-DE (es-core/src/ThemeData.cpp, licence MIT) : variables ${…}, <include>,
// variantes, palettes de couleurs, tailles de police, langues, formats d'écran, et l'ordre de lecture
// d'ES-DE (variables → palettes → tailles → langues → inclusions → vues → variantes → formats d'écran).

// MARK: - XML

/// Nœud XML minimal (iOS n'a pas XMLDocument)
final class ThemeXMLNode {
    let name: String
    var attributes: [String: String]
    var children: [ThemeXMLNode] = []
    var text = ""

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    func children(_ name: String) -> [ThemeXMLNode] { children.filter { $0.name == name } }
    func child(_ name: String) -> ThemeXMLNode? { children.first { $0.name == name } }
    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func parse(_ url: URL) -> ThemeXMLNode? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let builder = ThemeXMLBuilder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        parser.shouldProcessNamespaces = false
        _ = parser.parse()
        return builder.root
    }
}

private final class ThemeXMLBuilder: NSObject, XMLParserDelegate {
    var root: ThemeXMLNode?
    private var stack: [ThemeXMLNode] = []

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let node = ThemeXMLNode(name: name, attributes: attributes)
        if let parent = stack.last { parent.children.append(node) } else if root == nil { root = node }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        stack.last?.text += String(data: CDATABlock, encoding: .utf8) ?? ""
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        _ = stack.popLast()
    }
}

// MARK: - Capacités du thème (capabilities.xml)

struct ThemeChoice: Hashable, Codable {
    var name: String
    var label: String
}

struct ThemeCapabilities: Codable {
    var themeName: String
    var variants: [ThemeChoice] = []
    var colorSchemes: [ThemeChoice] = []
    var fontSizes: [String] = []
    var aspectRatios: [String] = []
    var languages: [String] = []

    /// Libellé dans la langue de l'appli (français, sinon anglais, sinon le premier)
    private static func label(_ node: ThemeXMLNode, fallback: String) -> String {
        let labels = node.children("label")
        let french = labels.first { ($0.attributes["language"] ?? "").hasPrefix("fr") }
        let english = labels.first { $0.attributes["language"] == nil || ($0.attributes["language"] ?? "").hasPrefix("en") }
        let text = (french ?? english ?? labels.first)?.trimmedText ?? ""
        return text.isEmpty ? fallback : text
    }

    static func read(_ folder: URL) -> ThemeCapabilities {
        var caps = ThemeCapabilities(themeName: folder.lastPathComponent)
        guard let root = ThemeXMLNode.parse(folder.appendingPathComponent("capabilities.xml")),
              root.name == "themeCapabilities" else { return caps }
        if let name = root.child("themeName")?.trimmedText, !name.isEmpty { caps.themeName = name }
        caps.aspectRatios = root.children("aspectRatio").map(\.trimmedText).filter { !$0.isEmpty }
        caps.fontSizes = root.children("fontSize").map(\.trimmedText).filter { !$0.isEmpty }
        caps.languages = root.children("language").map(\.trimmedText).filter { !$0.isEmpty }
        for node in root.children("variant") {
            guard let name = node.attributes["name"], !name.isEmpty else { continue }
            // Variantes masquées par l'auteur (<selectable>false</selectable>) : non proposées
            if node.child("selectable")?.trimmedText == "false" { continue }
            caps.variants.append(ThemeChoice(name: name, label: label(node, fallback: name)))
        }
        for node in root.children("colorScheme") {
            guard let name = node.attributes["name"], !name.isEmpty else { continue }
            caps.colorSchemes.append(ThemeChoice(name: name, label: label(node, fallback: name)))
        }
        return caps
    }
}

// MARK: - Éléments

/// Un élément de thème (image, text, carousel…) et ses propriétés, valeurs déjà résolues (${…} remplacés,
/// chemins rendus absolus)
struct ThemeElement {
    let type: String
    let name: String
    var props: [String: String] = [:]

    func string(_ key: String) -> String? { props[key] }
    func has(_ key: String) -> Bool { props[key] != nil }

    func float(_ key: String) -> Double? {
        guard let raw = props[key] else { return nil }
        return Double(raw.trimmingCharacters(in: .whitespaces))
    }

    func float(_ key: String, _ fallback: Double) -> Double { float(key) ?? fallback }

    func pair(_ key: String) -> (Double, Double)? {
        guard let raw = props[key] else { return nil }
        let parts = raw.split(whereSeparator: { $0 == " " || $0 == "\t" }).compactMap { Double($0) }
        guard parts.count >= 2 else { return nil }
        return (parts[0], parts[1])
    }

    func pair(_ key: String, _ fallback: (Double, Double)) -> (Double, Double) { pair(key) ?? fallback }

    func bool(_ key: String) -> Bool? {
        guard let raw = props[key]?.lowercased() else { return nil }
        return raw == "true" || raw == "1"
    }

    func bool(_ key: String, _ fallback: Bool) -> Bool { bool(key) ?? fallback }

    /// Couleur RVB ou RVBA en hexadécimal (« 373737 », « FFFFFFD8 ») → composantes 0…1
    func color(_ key: String) -> ThemeColor? { props[key].flatMap(ThemeColor.init(hex:)) }

    /// Élément désactivé (visible false ou opacité 0)
    var hidden: Bool { bool("visible") == false || float("opacity") == 0 }
}

struct ThemeColor: Equatable {
    var r: Double, g: Double, b: Double, a: Double

    init(r: Double, g: Double, b: Double, a: Double) { self.r = r; self.g = g; self.b = b; self.a = a }

    init?(hex raw: String) {
        let hex = raw.trimmingCharacters(in: .whitespaces)
        guard hex.count == 6 || hex.count == 8, let value = UInt64(hex, radix: 16) else { return nil }
        let full = hex.count == 6 ? (value << 8) | 0xFF : value
        r = Double((full >> 24) & 0xFF) / 255
        g = Double((full >> 16) & 0xFF) / 255
        b = Double((full >> 8) & 0xFF) / 255
        a = Double(full & 0xFF) / 255
    }

    static let white = ThemeColor(r: 1, g: 1, b: 1, a: 1)
}

/// Une vue d'ES-DE (system ou gamelist) : ses éléments, rangés par « type_nom » comme dans ES-DE
struct ThemeViewData {
    var elements: [String: ThemeElement] = [:]
    var order: [String] = []

    func element(_ type: String, _ name: String) -> ThemeElement? { elements["\(type)_\(name)"] }

    /// Éléments d'un type, dans l'ordre de leur première apparition
    func all(_ type: String) -> [ThemeElement] { order.compactMap { elements[$0] }.filter { $0.type == type } }

    /// Élément principal de la vue : carousel, grid ou textlist (le premier défini)
    var primary: ThemeElement? {
        order.compactMap { elements[$0] }.first { ["carousel", "grid", "textlist"].contains($0.type) && !$0.hidden }
    }
}

/// Le thème chargé pour une console : vues system et gamelist
struct ThemeSet {
    var views: [String: ThemeViewData] = [:]
    var variables: [String: String] = [:]
    var system: ThemeViewData { views["system"] ?? ThemeViewData() }
    var gamelist: ThemeViewData { views["gamelist"] ?? ThemeViewData() }
}

/// Réglages du thème choisis dans Rétrova (variante, palette, taille de police, format d'écran, langue)
struct ThemeSelection: Hashable {
    var variant: String?
    var colorScheme: String?
    var fontSize: String?
    var aspectRatio: String?
    var language: String?
}

// MARK: - Lecture d'un thème

/// Lit theme.xml pour un système, exactement dans l'ordre d'ES-DE
final class ThemeLoader {
    private static let pathProperties: Set<String> = [
        "backgroundImage", "customBadgeIcon", "customButtonIcon", "customControllerIcon", "customFolderLinkIcon",
        "customIcon", "default", "defaultFolderImage", "defaultImage", "filledPath", "fontPath", "gameOverridePath",
        "path", "selectorImage", "selectorImagePath", "staticImage", "unfilledPath"
    ]
    /// Attributs qui préfixent le nom d'une propriété (helpsystem : customButtonIcon button="a"…)
    private static let attributeProperties: [String: String] = [
        "customBadgeIcon": "badge", "customControllerIcon": "controller", "customButtonIcon": "button", "customIcon": "icon"
    ]
    private static let supportedViews: Set<String> = ["system", "gamelist"]

    private var variables: [String: String]
    private var views: [String: ThemeViewData] = [:]
    private var paths: [URL] = []
    private let selection: ThemeSelection
    private let variants: Set<String>
    private var depth = 0

    init(system variables: [String: String], selection: ThemeSelection, capabilities: ThemeCapabilities) {
        self.variables = variables
        self.selection = selection
        self.variants = Set(capabilities.variants.map(\.name))
    }

    static func load(theme folder: URL, system: [String: String], selection: ThemeSelection,
                     capabilities: ThemeCapabilities) -> ThemeSet {
        let loader = ThemeLoader(system: system, selection: selection, capabilities: capabilities)
        let file = folder.appendingPathComponent("theme.xml")
        guard let root = ThemeXMLNode.parse(file), root.name == "theme" else { return ThemeSet() }
        loader.paths = [file]
        loader.parseVariables(root)
        loader.parseColorSchemes(root)
        loader.parseFontSizes(root)
        loader.parseLanguages(root)
        loader.parseIncludes(root)
        loader.parseViews(root)
        loader.parseVariants(root)
        loader.parseAspectRatios(root)
        return ThemeSet(views: loader.views, variables: loader.variables)
    }

    // MARK: Variables

    /// ${variable} → valeur, comme ES-DE (variables inconnues : texte vide)
    func resolve(_ input: String) -> String {
        guard let start = input.range(of: "${"),
              let end = input.range(of: "}", range: start.upperBound..<input.endIndex) else { return input }
        let prefix = String(input[..<start.lowerBound])
        let key = String(input[start.upperBound..<end.lowerBound])
        let suffix = resolve(String(input[end.upperBound...]))
        return prefix + (variables[key] ?? "") + suffix
    }

    private static func names(_ attribute: String?) -> [String] {
        (attribute ?? "").split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
            .map(String.init)
    }

    private func parseVariables(_ root: ThemeXMLNode) {
        for block in root.children("variables") {
            for node in block.children {
                let value = resolve(node.trimmedText)
                if !value.isEmpty { variables[node.name] = value }
            }
        }
    }

    // MARK: Fichiers

    /// « ./images/x.png » relatif au fichier en cours de lecture
    private func absolute(_ raw: String) -> String {
        if raw.hasPrefix("./") || raw.hasPrefix("../") || !raw.hasPrefix("/") {
            let base = paths.last?.deletingLastPathComponent() ?? URL(fileURLWithPath: "/")
            var relative = raw
            if relative.hasPrefix("./") { relative.removeFirst(2) }
            return base.appendingPathComponent(relative).standardizedFileURL.path
        }
        return raw
    }

    private func parseIncludes(_ root: ThemeXMLNode) {
        for node in root.children("include") {
            let raw = resolve(node.trimmedText)
            guard !raw.isEmpty, depth < 12 else { continue }
            let url = URL(fileURLWithPath: absolute(raw))
            guard let theme = ThemeXMLNode.parse(url), theme.name == "theme" else { continue }
            paths.append(url)
            depth += 1
            parseVariables(theme)
            parseColorSchemes(theme)
            parseFontSizes(theme)
            parseLanguages(theme)
            parseIncludes(theme)
            parseViews(theme)
            parseVariants(theme)
            parseAspectRatios(theme)
            depth -= 1
            paths.removeLast()
        }
    }

    // MARK: Variantes, palettes, tailles, langues, formats

    private func parseVariants(_ root: ThemeXMLNode) {
        guard let selected = selection.variant else { return }
        for node in root.children("variant") {
            for name in Self.names(node.attributes["name"]) where name == selected || name == "all" {
                guard name == "all" || variants.contains(name) || variants.isEmpty else { continue }
                parseVariables(node)
                parseColorSchemes(node)
                parseFontSizes(node)
                parseLanguages(node)
                parseIncludes(node)
                parseViews(node)
                parseAspectRatios(node)
            }
        }
    }

    private func parseColorSchemes(_ root: ThemeXMLNode) {
        guard let selected = selection.colorScheme else { return }
        for node in root.children("colorScheme") where Self.names(node.attributes["name"]).contains(selected) {
            parseVariables(node)
            parseIncludes(node)
        }
    }

    private func parseFontSizes(_ root: ThemeXMLNode) {
        guard let selected = selection.fontSize else { return }
        for node in root.children("fontSize") where Self.names(node.attributes["name"]).contains(selected) {
            parseVariables(node)
            parseIncludes(node)
        }
    }

    private func parseLanguages(_ root: ThemeXMLNode) {
        guard let selected = selection.language else { return }
        for node in root.children("language") where Self.names(node.attributes["name"]).contains(selected) {
            parseVariables(node)
            parseIncludes(node)
        }
    }

    private func parseAspectRatios(_ root: ThemeXMLNode) {
        guard let selected = selection.aspectRatio else { return }
        for node in root.children("aspectRatio") where Self.names(node.attributes["name"]).contains(selected) {
            parseVariables(node)
            parseColorSchemes(node)
            parseFontSizes(node)
            parseLanguages(node)
            parseIncludes(node)
            parseViews(node)
        }
    }

    // MARK: Vues et éléments

    private func parseViews(_ root: ThemeXMLNode) {
        for node in root.children("view") {
            for viewName in Self.names(node.attributes["name"]) where Self.supportedViews.contains(viewName) {
                var view = views[viewName] ?? ThemeViewData()
                parseView(node, into: &view)
                views[viewName] = view
            }
        }
    }

    private func parseView(_ root: ThemeXMLNode, into view: inout ThemeViewData) {
        for node in root.children {
            for name in Self.names(node.attributes["name"]) {
                let key = "\(node.name)_\(name)"
                var element = view.elements[key] ?? ThemeElement(type: node.name, name: name)
                if view.elements[key] == nil { view.order.append(key) }
                parseElement(node, into: &element)
                view.elements[key] = element
            }
        }
    }

    private func parseElement(_ root: ThemeXMLNode, into element: inout ThemeElement) {
        for node in root.children {
            let value = resolve(node.trimmedText)
            // ES-DE marque d'un « \b » les variables système qui ne s'appliquent pas : propriété ignorée
            if value == "\u{8}" || value.isEmpty { continue }
            var key = node.name
            if let attribute = Self.attributeProperties[key], let which = node.attributes[attribute] {
                key = "\(attribute)_\(which)"
            }
            if Self.pathProperties.contains(node.name) {
                element.props[key] = value.hasPrefix(":") ? value : absolute(value)
            } else {
                element.props[key] = value
            }
        }
    }
}

// MARK: - Formats d'écran

enum ThemeAspectRatio {
    static let ratios: [String: Double] = [
        "16:9": 1.7777, "16:9_vertical": 0.5625, "16:10": 1.6, "16:10_vertical": 0.625, "3:2": 1.5,
        "3:2_vertical": 0.6667, "4:3": 1.3333, "4:3_vertical": 0.75, "5:3": 1.6667, "5:3_vertical": 0.6,
        "5:4": 1.25, "5:4_vertical": 0.8, "8:7": 1.1429, "8:7_vertical": 0.875, "19.5:9": 2.1667,
        "19.5:9_vertical": 0.4615, "20:9": 2.2222, "20:9_vertical": 0.45, "21:9": 2.3703,
        "21:9_vertical": 0.4219, "32:9": 3.5555, "32:9_vertical": 0.2813, "1:1": 1.0
    ]

    /// Format du thème le plus proche de l'écran (comme le réglage « automatique » d'ES-DE)
    static func closest(to screen: Double, among available: [String]) -> String? {
        let candidates = available.filter { ratios[$0] != nil }
        guard !candidates.isEmpty else { return available.first { $0 != "automatic" } }
        return candidates.min { abs(ratios[$0]! - screen) < abs(ratios[$1]! - screen) }
    }
}
