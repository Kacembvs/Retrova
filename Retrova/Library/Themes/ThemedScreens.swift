import SwiftUI

// Accueil (vue « system ») et liste des jeux (vue « gamelist ») dessinés par un thème ES-DE téléchargé.
// Les modèles de Rétrova (HomeViewModel, ConsoleBrowserViewModel) restent ceux de toujours : manette,
// favoris, recherche, visionneuse et lancement marchent comme avec Linear.

/// Média ES-DE (imageType) → fichier du jeu dans downloaded_media
@MainActor
enum ThemeMedia {
    static func kinds(_ imageType: String) -> [ScrapedMedia.Kind] {
        var result: [ScrapedMedia.Kind] = []
        for raw in imageType.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" || $0 == "\t" }) {
            switch raw {
            case "image": result += [.screenshot, .titleScreen, .cover]
            case "marquee": result.append(.logo)
            case "screenshot": result.append(.screenshot)
            case "titlescreen": result.append(.titleScreen)
            case "cover": result.append(.cover)
            case "backcover": result.append(.backCover)
            case "3dbox": result.append(.box3D)
            case "physicalmedia": result.append(.physicalMedia)
            case "miximage": result.append(.mixImage)
            case "fanart": result.append(.fanArt)
            case "video": result.append(.video)
            default: break
            }
        }
        return result
    }

    /// Image principale d'un jeu (capture, écran titre, jaquette…) : si le jeu n'a aucun des types demandés par
    /// le thème, une autre de ses images plutôt qu'un cadre vide (Kacem, 8 déc. : écran gris avant la vidéo
    /// quand le jeu n'a pas de capture)
    private static let pictures: [ScrapedMedia.Kind] = [.screenshot, .titleScreen, .cover, .box3D, .mixImage, .physicalMedia, .fanArt, .backCover]

    static func path(_ imageType: String?, for game: Game?) -> String? {
        guard let imageType, let game, let meta = GameMetadataStore.shared.metadata(for: game) else { return nil }
        let wanted = kinds(imageType)
        for kind in wanted {
            if let url = GameMetadataStore.shared.mediaURL(meta.file(kind), console: game.console) { return url.path }
        }
        let asksPicture = wanted.contains { pictures.contains($0) } || imageType.contains("miximage")
        guard asksPicture else { return nil }
        for kind in pictures {
            if let url = GameMetadataStore.shared.mediaURL(meta.file(kind), console: game.console) { return url.path }
        }
        return nil
    }

    static func video(for game: Game?) -> URL? {
        guard let game, let meta = GameMetadataStore.shared.metadata(for: game) else { return nil }
        return GameMetadataStore.shared.mediaURL(meta.video, console: game.console)
    }
}

/// Fond affiché tant que le thème se lit
private struct ThemeLoadingView: View {
    var body: some View {
        ZStack {
            DS.Theme.linear.background.ignoresSafeArea()
            ProgressView().tint(DS.Theme.linear.primary)
        }
    }
}

// MARK: - Accueil

struct ThemedSystemView: View {
    @ObservedObject var model: HomeViewModel
    let folder: String
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var library: GameLibrary
    @ObservedObject private var engine = ThemeEngine.shared
    @ObservedObject private var stats = GameStatsStore.shared
    @State private var cam: Double = 0
    @State private var shown: Int?

    var body: some View {
        GeometryReader { geo in
            let canvas = ThemeCanvas(size: geo.size)
            let slots = model.slots
            let index = slots.firstIndex(of: model.currentSlot) ?? 0
            let ratio = Double(geo.size.width / max(1, geo.size.height))
            if let set = engine.theme(folder, system: ThemeEngine.system(for: model.currentSlot), screenRatio: ratio) {
                screen(set.system, canvas: canvas, slots: slots, ratio: ratio)
                    .onAppear { follow(index, count: slots.count, animated: false) }
                    .onChange(of: index) { follow($0, count: slots.count, animated: true) }
            } else {
                ThemeLoadingView()
            }
        }
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { model.recentEnabled = false; model.collectionsEnabled = true }
        .onDisappear { model.recentEnabled = true; model.themeNavigation = nil }
    }

    /// La caméra du carrousel avance d'une case dans le sens le plus court, comme ES-DE
    private func follow(_ index: Int, count: Int, animated: Bool) {
        guard count > 0 else { return }
        guard let previous = shown, animated else { shown = index; cam = Double(index); return }
        var delta = index - previous
        if delta > count / 2 { delta -= count }
        if delta < -count / 2 { delta += count }
        shown = index
        withAnimation(.easeOut(duration: 0.22)) { cam += Double(delta) }
    }

    private func screen(_ view: ThemeViewData, canvas: ThemeCanvas, slots: [HomeSlot], ratio: Double) -> some View {
        let elements = view.order.compactMap { view.elements[$0] }.filter { !$0.hidden }
            .sorted { ThemeZ.index($0) < ThemeZ.index($1) }
        return ZStack(alignment: .topLeading) {
            DS.Theme.linear.background
            ForEach(elements, id: \.type_name) { element in
                draw(element, canvas: canvas, slots: slots, ratio: ratio)
            }
        }
        .frame(width: canvas.W, height: canvas.H)
        .contentShape(Rectangle())
        // Au doigt (manette tactile désactivée) : glisser pour changer de console, toucher une case pour la
        // choisir puis l'ouvrir
        .gesture(DragGesture(minimumDistance: 24).onEnded { drag in
            let vertical = model.themeNavigation?.vertical == true
            let distance = vertical ? drag.translation.height : drag.translation.width
            guard abs(distance) > 24 else { return }
            let steps = max(1, min(5, Int(abs(distance) / 90) + 1))
            model.step(distance < 0 ? steps : -steps)
        })
        .onAppear { configureNavigation(view.primary, canvas: canvas) }
    }

    private func configureNavigation(_ primary: ThemeElement?, canvas: ThemeCanvas) {
        guard let primary else { model.themeNavigation = nil; return }
        switch primary.type {
        case "textlist": model.themeNavigation = .init(vertical: true, columns: 1)
        case "grid": model.themeNavigation = .init(vertical: false, columns: ThemeGridView.columns(primary, canvas))
        default: model.themeNavigation = .init(vertical: ThemeCarouselView.isVertical(primary), columns: 1)
        }
    }

    @ViewBuilder
    private func draw(_ element: ThemeElement, canvas: ThemeCanvas, slots: [HomeSlot], ratio: Double) -> some View {
        switch element.type {
        case "image":
            ThemeImageView(element: element, canvas: canvas, path: element.string("path") ?? element.string("default"))
        case "text":
            ThemeTextView(element: element, canvas: canvas, text: text(element))
        case "carousel":
            ThemeCarouselView(element: element, canvas: canvas, items: items(element, slots: slots, ratio: ratio),
                              camOffset: cam, onTap: tap)
        case "textlist":
            ThemeTextListView(element: element, canvas: canvas, items: items(element, slots: slots, ratio: ratio),
                              selected: shown ?? 0, onTap: tap)
        case "grid":
            ThemeGridView(element: element, canvas: canvas, items: items(element, slots: slots, ratio: ratio),
                          selected: shown ?? 0, onTap: tap)
        case "helpsystem":
            ThemeHelpView(element: element, canvas: canvas, entries: [
                ThemeHelpEntry(id: "menu", symbol: "line.3.horizontal.circle.fill", label: "Menu") { router.openMenu() },
                ThemeHelpEntry(id: "select", symbol: "a.circle.fill", label: "Sélectionner") { model.openCurrent() },
                ThemeHelpEntry(id: "choose", symbol: "dpad.fill", label: "Choisir") { model.step(1) }
            ])
        default:
            EmptyView()
        }
    }

    private func tap(_ index: Int) {
        let slots = model.slots
        guard index < slots.count else { return }
        if slots[index] == model.currentSlot { model.openCurrent() } else { model.select(slots[index]) }
    }

    /// Cases de l'accueil : image prise dans le thème de chaque console (staticImage), sinon son nom
    private func items(_ element: ThemeElement, slots: [HomeSlot], ratio: Double) -> [ThemedItem] {
        slots.map { slot -> ThemedItem in
            let info = ThemeEngine.system(for: slot)
            let own = engine.theme(folder, system: info, screenRatio: ratio)?.system.element(element.type, element.name)
            let image = own?.string("staticImage") ?? own?.string("defaultImage") ?? element.string("defaultImage")
            return ThemedItem(id: slot.id, title: info.fullName, image: image)
        }
    }

    private func text(_ element: ThemeElement) -> String {
        let info = ThemeEngine.system(for: model.currentSlot)
        let games: Int
        let favorites: Int
        switch model.currentSlot {
        case .console(let console):
            let list = library.games(for: console)
            games = list.count
            favorites = list.filter { stats.stat($0).favorite }.count
        case .collection(let kind):
            favorites = stats.stats.values.filter(\.favorite).count
            switch kind {
            case .all: games = library.games.count
            case .favorites: games = favorites
            case .lastplayed: games = stats.stats.values.filter { $0.lastPlayed != nil }.count
            }
        }
        var value = element.string("text") ?? ""
        switch element.string("systemdata") {
        case "name": value = info.name
        case "fullname": value = info.fullName
        case "gamecount": value = "\(games) \(games > 1 ? "jeux" : "jeu")" + (favorites > 0 ? " (\(favorites) favori\(favorites > 1 ? "s" : ""))" : "")
        case "gamecountGames": value = "\(games) \(games > 1 ? "jeux" : "jeu")"
        case "gamecountGamesNoText": value = "\(games)"
        case "gamecountFavorites": value = favorites > 0 ? "\(favorites) favori\(favorites > 1 ? "s" : "")" : ""
        case "gamecountFavoritesNoText": value = favorites > 0 ? "\(favorites)" : ""
        default: break
        }
        if value.isEmpty { value = element.string("defaultValue") ?? "" }
        return value
    }
}

// MARK: - Liste des jeux

struct ThemedGamelistView: View {
    @ObservedObject var model: ConsoleBrowserViewModel
    let folder: String
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var engine = ThemeEngine.shared
    @ObservedObject private var sheets = GameMetadataStore.shared
    @ObservedObject private var stats = GameStatsStore.shared
    @State private var cam: Double = 0

    private var console: Console { model.console }

    /// Vidéo seulement quand la liste est vraiment à l'écran
    private var active: Bool {
        router.playing == nil && !router.showSettings && router.mainMenu == nil && router.systemSheet == nil
            && model.mediaViewer == nil && !model.keyboardOpen
    }

    var body: some View {
        GeometryReader { geo in
            let canvas = ThemeCanvas(size: geo.size)
            let ratio = Double(geo.size.width / max(1, geo.size.height))
            let info = ThemeEngine.SystemInfo(name: console.folderName, fullName: console.name, theme: console.folderName, isCollection: false)
            ZStack {
                if let set = engine.theme(folder, system: info, screenRatio: ratio) {
                    screen(set.gamelist, canvas: canvas)
                } else {
                    ThemeLoadingView()
                }
                if model.keyboardOpen {
                    ControllerKeyboardView(keyboard: model.keyboard, text: model.search,
                                           placeholder: "Rechercher un jeu \(console.name)",
                                           keyHeight: geo.size.width > geo.size.height ? 30 : 40) { model.tapKey(row: $0, column: $1) }
                        .frame(maxWidth: geo.size.width > geo.size.height ? geo.size.width * 0.55 : .infinity)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 24)
                        .padding(.horizontal, DS.Spacing.sm)
                }
                if let game = model.mediaViewer {
                    GameMediaViewer(game: game, index: $model.mediaViewerIndex) { model.mediaViewer = nil }
                }
            }
        }
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { cam = Double(model.focus) }
        .onChange(of: model.focus) { focus in withAnimation(.easeOut(duration: 0.2)) { cam = Double(focus) } }
    }

    private var focusedGame: Game? {
        let list = model.entries
        guard model.focus < list.count, case .game(let game) = list[model.focus] else { return nil }
        return game
    }

    private func screen(_ view: ThemeViewData, canvas: ThemeCanvas) -> some View {
        let elements = view.order.compactMap { view.elements[$0] }.filter { !$0.hidden }
            .sorted { ThemeZ.index($0) < ThemeZ.index($1) }
        return ZStack(alignment: .topLeading) {
            DS.Theme.linear.background
            ForEach(elements, id: \.type_name) { element in
                draw(element, canvas: canvas)
            }
        }
        .frame(width: canvas.W, height: canvas.H)
        .contentShape(Rectangle())
        // Au doigt : glisser fait défiler la liste (une ligne tous les 40 points), toucher un jeu le choisit
        // puis le lance
        .gesture(DragGesture(minimumDistance: 20).onEnded { drag in
            let count = model.entries.count
            guard count > 0 else { return }
            let horizontal = model.layout == .grid && model.gridColumns >= count
            let distance = horizontal ? drag.translation.width : drag.translation.height
            let steps = Int(distance / 40)
            guard steps != 0 else { return }
            model.setFocus(max(0, min(count - 1, model.focus - steps)))
        })
        .onAppear { configureNavigation(view.primary, canvas: canvas) }
    }

    /// La manette se déplace comme les cases à l'écran : liste (haut / bas), carrousel couché (gauche /
    /// droite) ou grille
    private func configureNavigation(_ primary: ThemeElement?, canvas: ThemeCanvas) {
        guard let primary else { return }
        switch primary.type {
        case "grid":
            model.gridColumns = ThemeGridView.columns(primary, canvas)
            if model.layout != .grid { model.layout = .grid }
        case "carousel" where !ThemeCarouselView.isVertical(primary):
            model.gridColumns = max(1, model.entries.count)
            if model.layout != .grid { model.layout = .grid }
        default:
            if model.layout != .list { model.layout = .list }
        }
    }

    @ViewBuilder
    private func draw(_ element: ThemeElement, canvas: ThemeCanvas) -> some View {
        let game = focusedGame
        switch element.type {
        case "image":
            let media = element.string("imageType").flatMap { ThemeMedia.path($0, for: game) }
            ThemeImageView(element: element, canvas: canvas,
                           path: media ?? (element.has("imageType") ? element.string("default") : (element.string("path") ?? element.string("default"))))
                .id("\(element.name)|\(game?.id ?? "")")
        case "video":
            let still = ThemeMedia.path(element.string("imageType") ?? "", for: game) ?? element.string("defaultImage")
            ThemeVideoView(element: element, canvas: canvas, video: ThemeMedia.video(for: game), still: still, active: active)
                .id("\(element.name)|\(game?.id ?? "")")
        case "text":
            ThemeTextView(element: element, canvas: canvas, text: text(element, game: game))
        case "datetime":
            ThemeTextView(element: element, canvas: canvas, text: date(element, game: game))
        case "gamelistinfo":
            ThemeTextView(element: element, canvas: canvas, text: model.entries.isEmpty ? "" : "\(model.focus + 1) / \(model.entries.count)", defaultFontSize: 0.035)
        case "rating":
            if let game, let rating = sheets.metadata(for: game)?.rating {
                ThemeRatingView(element: element, canvas: canvas, rating: Double(rating) / 20)
            } else if !element.bool("hideIfZero", false) {
                ThemeRatingView(element: element, canvas: canvas, rating: 0)
            }
        case "carousel":
            ThemeCarouselView(element: element, canvas: canvas, items: items(element), camOffset: cam, onTap: tap)
        case "textlist":
            ThemeTextListView(element: element, canvas: canvas, items: items(element), selected: model.focus, onTap: tap)
        case "grid":
            ThemeGridView(element: element, canvas: canvas, items: items(element), selected: model.focus, onTap: tap)
        case "helpsystem":
            ThemeHelpView(element: element, canvas: canvas, entries: [
                ThemeHelpEntry(id: "launch", symbol: "a.circle.fill", label: "Jouer") { activateFocused() },
                ThemeHelpEntry(id: "back", symbol: "b.circle.fill", label: "Retour") { model.handle(.back) },
                ThemeHelpEntry(id: "favorite", symbol: "x.circle.fill", label: "Favori") { if let game { model.toggleFavorite(game) } },
                ThemeHelpEntry(id: "media", symbol: "y.circle.fill", label: "Médias") { model.openMediaViewer() },
                ThemeHelpEntry(id: "menu", symbol: "line.3.horizontal.circle.fill", label: "Menu") { router.openMenu() }
            ])
        default:
            EmptyView()
        }
    }

    private func activateFocused() {
        let list = model.entries
        if model.focus < list.count { model.activate(list[model.focus]) }
    }

    private func tap(_ index: Int) {
        if index == model.focus { activateFocused() } else { model.setFocus(index) }
    }

    private func items(_ element: ThemeElement) -> [ThemedItem] {
        let imageType = element.type == "textlist" ? nil : (element.string("imageType") ?? "marquee")
        return model.entries.map { entry -> ThemedItem in
            switch entry {
            case .folder(let node):
                return ThemedItem(id: entry.id, title: node.displayName,
                                  image: element.string("defaultFolderImage") ?? (imageType == nil ? nil : element.string("defaultImage")),
                                  secondary: true)
            case .game(let game):
                let media = imageType.flatMap { ThemeMedia.path($0, for: game) }
                return ThemedItem(id: entry.id, title: game.title,
                                  image: media ?? (imageType == nil ? nil : element.string("defaultImage")),
                                  favorite: stats.stat(game).favorite)
            }
        }
    }

    private func text(_ element: ThemeElement, game: Game?) -> String {
        var value = element.string("text") ?? ""
        if let field = element.string("metadata") {
            value = metadataText(field, game: game)
        } else if let data = element.string("systemdata") {
            let count = model.entries.filter { if case .game = $0 { return true } else { return false } }.count
            switch data {
            case "name": value = console.folderName
            case "fullname": value = console.name
            case "gamecount", "gamecountGames": value = "\(count) \(count > 1 ? "jeux" : "jeu")"
            case "gamecountGamesNoText": value = "\(count)"
            default: break
            }
        }
        if value.isEmpty { value = element.string("defaultValue") ?? "" }
        return value
    }

    private func metadataText(_ field: String, game: Game?) -> String {
        guard let game else { return "" }
        let meta = sheets.metadata(for: game)
        let stat = stats.stat(game)
        switch field {
        case "name": return meta?.title ?? game.title
        case "description": return meta?.summary ?? ""
        case "rating": return meta?.rating.map { String(format: "%.1f", Double($0) / 20) } ?? ""
        case "developer": return meta?.developer ?? ""
        case "publisher": return meta?.publisher ?? ""
        case "genre": return meta?.genre ?? ""
        case "players": return meta?.players ?? ""
        case "favorite": return stat.favorite ? "oui" : "non"
        case "completed", "kidgame", "broken": return "non"
        case "manual": return meta?.manual != nil ? "oui" : "non"
        case "playcount": return stat.lastPlayed != nil ? "1" : "0"
        case "playtime":
            let minutes = Int(stat.playSeconds / 60)
            return minutes >= 60 ? "\(minutes / 60) h" : "\(minutes) min"
        case "physicalName": return game.url.deletingPathExtension().lastPathComponent
        case "physicalNameExtension": return game.url.lastPathComponent
        case "systemName", "sourceSystemName": return console.folderName
        case "systemFullname", "sourceSystemFullname", "emulator": return console.name
        default: return ""
        }
    }

    /// Date de sortie ou de dernière partie, au format du thème (%Y, %m, %d, %B…)
    private func date(_ element: ThemeElement, game: Game?) -> String {
        guard let game else { return element.string("defaultValue") ?? "" }
        var date: Date?
        var yearOnly = false
        if element.string("metadata") == "lastplayed" {
            date = stats.stat(game).lastPlayed
        } else if let raw = sheets.metadata(for: game)?.releaseDate {
            let parts = raw.split(separator: "-").compactMap { Int($0) }
            var components = DateComponents()
            components.year = parts.first
            components.month = parts.count > 1 ? parts[1] : 1
            components.day = parts.count > 2 ? parts[2] : 1
            yearOnly = parts.count == 1
            date = Calendar(identifier: .gregorian).date(from: components)
        }
        guard let date else { return element.string("defaultValue") ?? "inconnue" }
        if yearOnly { return String(Calendar(identifier: .gregorian).component(.year, from: date)) }
        let format = element.string("format") ?? "%Y-%m-%d"
        let pattern = format
            .replacingOccurrences(of: "%Y", with: "yyyy").replacingOccurrences(of: "%y", with: "yy")
            .replacingOccurrences(of: "%m", with: "MM").replacingOccurrences(of: "%d", with: "dd")
            .replacingOccurrences(of: "%B", with: "MMMM").replacingOccurrences(of: "%b", with: "MMM")
            .replacingOccurrences(of: "%A", with: "EEEE").replacingOccurrences(of: "%a", with: "EEE")
            .replacingOccurrences(of: "%H", with: "HH").replacingOccurrences(of: "%M", with: "mm")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

extension ThemeElement {
    /// Identifiant unique d'un élément dans sa vue (« type_nom », comme ES-DE)
    var type_name: String { "\(type)_\(name)" }
}
