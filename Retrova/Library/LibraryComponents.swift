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

struct FolderCard: View {
    let node: FolderNode
    let console: Console

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .font(.title2)
                .foregroundStyle(LinearGradient(colors: console.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(node.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text("\(node.gameCount) jeu\(node.gameCount > 1 ? "x" : "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Liste de titres

struct GameRow: View {
    let game: Game
    var stat = GameStat()
    var selected = false
    @State private var cover: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(LinearGradient(colors: game.console.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                if let cover {
                    Image(uiImage: cover).resizable().scaledToFill()
                } else {
                    Image(systemName: game.console.symbol).font(.caption).foregroundStyle(.white.opacity(0.3))
                }
            }
            .frame(width: 42, height: 42)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(game.title)
                    .font(.subheadline.weight(selected ? .bold : .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(game.format).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    if game.inCloud { Image(systemName: "icloud").font(.caption2).foregroundStyle(.secondary) }
                    if stat.playSeconds > 0 {
                        Text(GameStatsStore.format(stat.playSeconds)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if stat.favorite { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow) }
            if selected { Image(systemName: "play.circle.fill").font(.title3).foregroundStyle(Theme.accent) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(selected ? Theme.accent.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .task(id: game.key) { cover = await CoverLoader.shared.cover(for: game) }
    }
}

/// Jaquette du jeu choisi dans la liste : sur le côté en paysage, en haut en portrait
struct CoverPanel: View {
    let game: Game?
    var compact = false
    let onPlay: (Game) -> Void
    @ObservedObject private var stats = GameStatsStore.shared
    @State private var cover: UIImage?

    var body: some View {
        if let game {
            let stat = stats.stat(game)
            Group {
                if compact {
                    HStack(spacing: 14) {
                        artwork(game).frame(width: 112, height: 112)
                        VStack(alignment: .leading, spacing: 6) {
                            info(game, stat: stat)
                            playButton(game)
                        }
                        Spacer(minLength: 0)
                    }
                } else {
                    VStack(spacing: 16) {
                        Spacer(minLength: 0)
                        artwork(game)
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: 360)
                            .shadow(color: game.console.colors[0].opacity(0.45), radius: 30)
                        VStack(spacing: 6) { info(game, stat: stat) }.multilineTextAlignment(.center)
                        playButton(game)
                        Spacer(minLength: 0)
                    }
                    .padding(18)
                }
            }
            .task(id: game.key) { cover = await CoverLoader.shared.cover(for: game) }
        }
    }

    private func artwork(_ game: Game) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18)
                .fill(LinearGradient(colors: game.console.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            if let cover {
                Image(uiImage: cover).resizable().scaledToFill()
            } else {
                ConsoleEmblem(console: game.console, height: 30).opacity(0.5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .animation(.easeOut(duration: 0.2), value: cover)
    }

    @ViewBuilder
    private func info(_ game: Game, stat: GameStat) -> some View {
        Text(game.title)
            .font(compact ? .headline : .title2.weight(.bold))
            .foregroundStyle(.white)
            .lineLimit(compact ? 2 : 3)
        HStack(spacing: 8) {
            Text(game.format).font(.caption.weight(.bold))
            if game.size > 0 { Text(ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file)).font(.caption) }
            if game.inCloud { Label("iCloud", systemImage: "icloud").font(.caption) }
        }
        .foregroundStyle(.secondary)
        if stat.playSeconds > 0 {
            Text("Joué \(GameStatsStore.format(stat.playSeconds))").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func playButton(_ game: Game) -> some View {
        Button { onPlay(game) } label: {
            Label(game.inCloud ? "Télécharger et jouer" : "Jouer", systemImage: "play.fill")
                .font(.headline)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Theme.accent, in: Capsule())
                .foregroundStyle(.white)
        }
    }
}

// MARK: - Consoles : emblèmes et bannière

extension Console {
    var maker: String {
        switch self {
        case .dreamcast, .megadrive, .mastersystem, .gamegear: return "Sega"
        case .ps1, .ps2: return "Sony"
        case .snes, .gba, .gbc, .gb, .n64: return "Nintendo"
        case .neogeo: return "SNK"
        case .cps1, .cps2, .cps3: return "Capcom"
        case .arcade: return "Arcade"
        }
    }

    var year: String {
        switch self {
        case .dreamcast: return "1998"
        case .ps1: return "1994"
        case .ps2: return "2000"
        case .snes: return "1990"
        case .megadrive: return "1988"
        case .gba: return "2001"
        case .neogeo: return "1990"
        case .n64: return "1996"
        case .mastersystem: return "1985"
        case .gamegear: return "1990"
        case .gbc: return "1998"
        case .gb: return "1989"
        case .cps1: return "1988"
        case .cps2: return "1993"
        case .cps3: return "1996"
        case .arcade: return "FinalBurn Neo"
        }
    }

    /// Nom court affiché dans l'emblème
    var shortName: String {
        switch self {
        case .dreamcast: return "Dreamcast"
        case .ps1: return "PS one"
        case .ps2: return "PS2"
        case .snes: return "Super NES"
        case .megadrive: return "Mega Drive"
        case .gba: return "GBA"
        case .neogeo: return "Neo Geo"
        case .n64: return "N64"
        case .mastersystem: return "Master System"
        case .gamegear: return "Game Gear"
        case .gbc: return "GB Color"
        case .gb: return "Game Boy"
        case .cps1: return "CPS-1"
        case .cps2: return "CPS-2"
        case .cps3: return "CPS-3"
        case .arcade: return "Arcade"
        }
    }
}

/// Emblème de console : ton propre logo s'il est dans Fichiers › Rétrova › Thèmes › logos
/// (psx.png, snes.png…), sinon un emblème typographique aux couleurs de la console.
struct ConsoleEmblem: View {
    let console: Console
    var height: CGFloat = 24

    var body: some View {
        if let image = Storage.customLogo(for: console) {
            Image(uiImage: image).resizable().scaledToFit().frame(height: height)
        } else {
            HStack(spacing: height * 0.22) {
                Image(systemName: console.symbol)
                    .font(.system(size: height * 0.62, weight: .bold))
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
}

struct ConsoleChip: View {
    let console: Console
    let selected: Bool
    var count = 0

    var body: some View {
        HStack(spacing: 8) {
            ConsoleEmblem(console: console, height: 20)
            if count > 0 {
                Text("\(count)")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.black.opacity(0.3), in: Capsule())
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            if selected {
                Capsule().fill(LinearGradient(colors: console.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                Capsule().fill(Theme.card)
            }
        }
        .opacity(console.available || selected ? 1 : 0.45)
    }
}

/// Bannière de la console choisie
struct ConsoleHero: View {
    let console: Console
    let count: Int

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 22)
                .fill(LinearGradient(colors: console.colors + [Color.black.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: console.symbol)
                .font(.system(size: 120, weight: .bold))
                .foregroundStyle(.white.opacity(0.08))
                .rotationEffect(.degrees(-12))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .offset(x: 20, y: -10)
                .clipped()
            VStack(alignment: .leading, spacing: 6) {
                ConsoleEmblem(console: console, height: 34)
                Text("\(console.maker) · \(console.year) · \(count) jeu\(count > 1 ? "x" : "")")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .padding(18)
        }
        .frame(height: 130)
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }
}
