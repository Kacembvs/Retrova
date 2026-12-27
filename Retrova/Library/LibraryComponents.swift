import SwiftUI

// MARK: - Dossiers (ton rangement, affiché tel quel)

struct FolderNode: Identifiable, Hashable {
    let path: String
    let name: String
    let gameCount: Int
    var isFolderOnDisk = true
    var id: String { path }
    var displayName: String { FolderName.display(name) }

    /// Sous-dossiers et jeux d'un dossier ; path = nil pour la racine de la console
    static func contents(of path: String?, games: [Game], internalName: String) -> (folders: [FolderNode], games: [Game]) {
        let roots = Dictionary(grouping: games) { $0.consoleRoot.standardizedFileURL.path }
        guard let path = path ?? (roots.count == 1 ? roots.keys.first : nil) else {
            // Plusieurs sources : une entrée par source (dossier iCloud, jeux copiés dans l'app…)
            let nodes = roots.map { root, list -> FolderNode in
                let isInternal = !(list.first?.isLinked ?? true)
                return FolderNode(path: root, name: isInternal ? internalName : URL(fileURLWithPath: root).lastPathComponent,
                                  gameCount: list.count)
            }
            return (nodes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, [])
        }
        let prefix = path.hasSuffix("/") ? path : path + "/"
        var direct: [Game] = []
        var counts: [String: Int] = [:]
        for game in games {
            let full = game.url.standardizedFileURL.path
            guard full.hasPrefix(prefix) else { continue }
            let rest = full.dropFirst(prefix.count)
            if let slash = rest.firstIndex(of: "/") {
                counts[String(rest[..<slash]), default: 0] += 1
            } else {
                direct.append(game)
            }
        }
        let nodes = counts.map { FolderNode(path: prefix + $0.key, name: $0.key, gameCount: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (nodes, direct.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
    }

    /// Dossiers traversés depuis la racine de la console jusqu'au dossier ouvert (fil d'Ariane)
    static func trail(to path: String, games: [Game], internalName: String) -> [FolderNode] {
        let roots = Set(games.map { $0.consoleRoot.standardizedFileURL.path })
        guard let root = roots.filter({ path == $0 || path.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) else { return [] }
        var nodes: [FolderNode] = []
        if roots.count > 1 {
            let isInternal = !(games.first { $0.consoleRoot.standardizedFileURL.path == root }?.isLinked ?? true)
            nodes.append(FolderNode(path: root, name: isInternal ? internalName : URL(fileURLWithPath: root).lastPathComponent, gameCount: 0))
        }
        var current = root
        for component in path.dropFirst(root.count).split(separator: "/") {
            current += "/" + component
            nodes.append(FolderNode(path: current, name: String(component), gameCount: 0))
        }
        return nodes
    }
}

enum FolderName {
    /// « # METAL SLUG # » → « Metal Slug », « downloaded_images » → « Downloaded images », « 0101-0200 » → « 0101 – 0200 »
    static func display(_ raw: String) -> String {
        var name = raw.replacingOccurrences(of: "#", with: " ").replacingOccurrences(of: "_", with: " ")
        name = name.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if name.range(of: "^\\d+-\\d+$", options: .regularExpression) != nil {
            return name.replacingOccurrences(of: "-", with: " – ")
        }
        let letters = name.filter(\.isLetter)
        if letters.count > 3 && letters == letters.uppercased() {
            name = name.capitalized
        } else if let first = name.first, first.isLowercase {
            name = first.uppercased() + name.dropFirst()
        }
        return name.isEmpty ? raw : name
    }
}

// MARK: - Consoles : emblèmes et bannière

extension Console {
    var maker: String {
        switch self {
        case .dreamcast, .naomi, .megadrive, .genesis, .segacd, .megacd, .sega32x, .mastersystem, .gamegear: return "Sega"
        case .atomiswave: return "Sammy"
        case .ps1, .ps2, .ps3, .psp, .psvita: return "Sony"
        case .xbox, .xbox360: return "Microsoft"
        case .snes, .sfc, .nes, .famicom, .fds, .gba, .gbc, .gb, .n64, .nds, .gamecube, .wii: return "Nintendo"
        case .pcengine, .tg16, .supergrafx, .pcenginecd, .tgcd: return "NEC"
        case .neogeo, .ngp, .ngpc: return "SNK"
        case .cps1, .cps2, .cps3: return "Capcom"
        case .arcade: return "Arcade"
        }
    }

    var year: String {
        switch self {
        case .dreamcast: return "1998"
        case .ps1: return "1994"
        case .ps2: return "2000"
        case .ps3: return "2006"
        case .psvita: return "2011"
        case .xbox: return "2001"
        case .xbox360: return "2005"
        case .snes: return "1990"
        case .megadrive: return "1988"
        case .gba: return "2001"
        case .neogeo: return "1990"
        case .n64: return "1996"
        case .gamecube: return "2001"
        case .wii: return "2006"
        case .mastersystem: return "1985"
        case .gamegear: return "1990"
        case .gbc: return "1998"
        case .gb: return "1989"
        case .ngp: return "1998"
        case .ngpc: return "1999"
        case .cps1: return "1988"
        case .cps2: return "1993"
        case .cps3: return "1996"
        case .naomi: return "1998"
        case .arcade: return "FinalBurn Neo"
        case .psp: return "2004"
        case .nds: return "2004"
        case .nes: return "1985"
        case .famicom: return "1983"
        case .fds: return "1986"
        case .sfc: return "1990"
        case .genesis: return "1989"
        case .segacd: return "1992"
        case .megacd: return "1991"
        case .sega32x: return "1994"
        case .pcengine: return "1987"
        case .tg16: return "1989"
        case .supergrafx: return "1989"
        case .pcenginecd: return "1988"
        case .tgcd: return "1989"
        case .atomiswave: return "2003"
        }
    }

    /// Nom court affiché dans l'emblème
    var shortName: String {
        switch self {
        case .dreamcast: return "Dreamcast"
        case .ps1: return "PS one"
        case .ps2: return "PS2"
        case .ps3: return "PS3"
        case .psvita: return "PS Vita"
        case .xbox: return "Xbox"
        case .xbox360: return "Xbox 360"
        case .snes: return "Super NES"
        case .megadrive: return "Mega Drive"
        case .gba: return "GBA"
        case .neogeo: return "Neo Geo"
        case .n64: return "N64"
        case .gamecube: return "GameCube"
        case .wii: return "Wii"
        case .mastersystem: return "Master System"
        case .gamegear: return "Game Gear"
        case .gbc: return "GB Color"
        case .gb: return "Game Boy"
        case .ngp: return "NGP"
        case .ngpc: return "NGP Color"
        case .cps1: return "CPS-1"
        case .cps2: return "CPS-2"
        case .cps3: return "CPS-3"
        case .naomi: return "Naomi"
        case .arcade: return "Arcade"
        case .psp: return "PSP"
        case .nds: return "DS"
        case .nes: return "NES"
        case .segacd: return "Sega CD"
        case .megacd: return "Mega-CD"
        case .sega32x: return "32X"
        case .pcengine: return "PC Engine"
        case .pcenginecd: return "PCE CD"
        case .famicom: return "Famicom"
        case .fds: return "FDS"
        case .sfc: return "Super Famicom"
        case .genesis: return "Genesis"
        case .tg16: return "TG-16"
        case .supergrafx: return "SuperGrafx"
        case .tgcd: return "TG-CD"
        case .atomiswave: return "Atomiswave"
        }
    }
}

/// Emblème de console : le logo livré avec l'app (assets/logos/consoles), proportions d'origine.
/// Sans logo seulement, l'emblème actuel aux couleurs de la console.
struct ConsoleEmblem: View {
    let console: Console
    var height: CGFloat = 24
    /// Position du logo dans la largeur disponible (à gauche par défaut, centré sur l'accueil Linear)
    var alignment: Alignment = .leading
    @ObservedObject private var art = ConsoleArt.shared
    /// Largeur maximale d'un logo, en multiple de sa hauteur
    private static let maxLogoAspect: CGFloat = 5.5

    var body: some View {
        Group {
            if let image = art.logos[console] {
                // Logos très larges (« GAME BOY ADVANCE »…) : limités en largeur, proportions gardées
                Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(maxWidth: height * Self.maxLogoAspect, maxHeight: height, alignment: alignment)
                    .accessibilityLabel(console.name)
            } else if let image = Storage.customLogo(for: console) {
                Image(uiImage: image).resizable().scaledToFit().frame(height: height)
            } else {
                HStack(spacing: height * 0.22) {
                    ConsoleArtIcon(console: console, size: height * 0.95)
                    Text(console.shortName)
                        .font(.system(size: height * 0.68, weight: .black, design: .rounded))
                        .tracking(height * 0.02)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .foregroundStyle(LinearGradient(colors: [.white, console.colors[0].opacity(0.95)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(height: height)
            }
        }
        .onAppear { art.load(console) }
    }
}
