import SwiftUI

/// Couleurs du thème Linear (d'après colors.xml de « Linear for ES-DE », licence MIT)
struct LinearPalette {
    let background: Color
    let primary: Color
    let secondary: Color
    let helpPanel: Color

    static func named(_ name: String) -> LinearPalette {
        switch name {
        case "light":
            return LinearPalette(background: Color(hex: 0x838383), primary: Color(hex: 0xFFFFFF),
                                 secondary: Color(hex: 0xD2D2D2), helpPanel: .black)
        case "oled":
            return LinearPalette(background: .black, primary: Color(hex: 0xFAFAFA),
                                 secondary: Color(hex: 0xC2C2C2), helpPanel: .black)
        default:
            return LinearPalette(background: Color(hex: 0x373737), primary: Color(hex: 0xFAFAFA),
                                 secondary: Color(hex: 0xC2C2C2), helpPanel: .black)
        }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Accueil façon ES-DE, thème Linear (variante Liste) : la console au centre en grand (sa manette ou sa borne),
/// son logo et son année dessous ; les consoles voisines en petit de chaque côté, sur une bande entre deux fines
/// lignes ; le nombre de jeux en haut à droite ; les aides de la manette sur un bandeau noir en bas.
/// Mise en page reprise des proportions du thème (system view : lignes à 36,5 % et 63,5 % de la hauteur,
/// compteur à 32 %), adaptée au téléphone debout. Les images des manettes viennent de Rétrova (assets/systemart)
/// ou de l'utilisateur (Thèmes/manettes) ; à défaut, le logo de la console tient leur place.
struct LinearHomeView: View {
    @ObservedObject var model: HomeViewModel
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var art = ConsoleArt.shared
    @AppStorage(InterfacePreference.linearScheme) private var schemeName = "dark"
    @AppStorage(InterfacePreference.landscapeFullWidth) private var fullWidth = true
    @ObservedObject private var touch = MenuTouchController.shared
    @AppStorage(InterfacePreference.systemArtStyle) private var artStyle = "esde"
    @AppStorage(InterfacePreference.transition) private var transition = "slide"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: CGFloat = 0

    private var palette: LinearPalette { .named(schemeName) }

    /// Proportions du thème (fractions de la hauteur de l'écran, paysage)
    private enum Layout {
        static let lineUpper: CGFloat = 0.365
        static let lineLower: CGFloat = 0.635
        static let lineWidth: CGFloat = 0.324       // part de la largeur occupée par chaque ligne
        static let fadeWidth: CGFloat = 0.09        // fondu des lignes vers le centre
        static let counterY: CGFloat = 0.32
        static let centerArtY: CGFloat = 0.45
        static let centerArtHeight: CGFloat = 0.30
        static let centerLogoY: CGFloat = 0.70
        static let centerLogoHeight: CGFloat = 0.075
        static let neighborArtHeight: CGFloat = 0.11
        static let neighborLogoHeight: CGFloat = 0.032
        static let neighborsLandscape = 3
        static let neighborsPortrait = 1
        static let firstNeighborGap: CGFloat = 0.20  // distance du centre à la première voisine (part de la largeur)
        static let neighborSpacing: CGFloat = 0.09
        static let helpPanelHeight: CGFloat = 0.06
        static let swipeThreshold: CGFloat = 50
    }

    var body: some View {
        let _ = HangDetector.mark("Accueil Linear : affichage")
        GeometryReader { geo in
            let size = geo.size
            let landscape = size.width > size.height
            ZStack {
                // Plein écran : le fond passe sous l'heure, la batterie et l'île (debout) et sous les bords (paysage) ;
                // les lignes vont d'un bord à l'autre de l'écran, le contenu reste dans la zone sûre
                palette.background.ignoresSafeArea()
                GeometryReader { full in lines(full.size, edge: islandInset) }
                    .ignoresSafeArea(edges: .horizontal)
                counter(size)
                carousel(size, landscape: landscape)
                centerTitle(size, landscape: landscape)
                if !landscape { portraitInfo(size) }
                // Boutons à toucher : inutiles quand le doigt est réservé à la manette tactile (ou à la manette)
                if !touch.touchBlocked {
                    topButtons
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, DS.Spacing.xs)
                        .padding(.horizontal, DS.Spacing.lg)
                }
                if let text = library.progressText {
                    Text(text).font(.caption.weight(.semibold)).foregroundStyle(palette.secondary).lineLimit(1)
                        .position(x: size.width / 2, y: size.height * 0.88)
                }
                helpBar(size)
            }
            .contentShape(Rectangle())
            .gesture(swipe)
        }
        .ignoresSafeArea(edges: fullWidth ? [.bottom, .horizontal] : .bottom)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { model.recentEnabled = false; model.collectionsEnabled = true }
        .onChange(of: artStyle) { _ in
            art.reloadSystemArt()
            for console in model.consoles { art.loadSystemArt(console) }
        }
        .onDisappear { model.recentEnabled = true }
        .accessibilityElement(children: .contain)
    }

    // MARK: Décor

    /// Largeur réservée par iOS à l'île en paysage (0 debout), lue sur la fenêtre : même quand l'accueil
    /// s'étale sous l'île, les traits s'effacent à cet endroit
    private var islandInset: CGFloat {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }
        let insets = window?.safeAreaInsets ?? .zero
        return max(insets.left, insets.right)
    }

    /// Les deux fines lignes de chaque côté, qui s'effacent vers le centre. En paysage, elles apparaissent aussi
    /// en fondu depuis les bords, sur la largeur de l'île (zone réservée par iOS), des deux côtés pour rester
    /// symétriques : elles ne la traversent plus
    private func lines(_ size: CGSize, edge: CGFloat) -> some View {
        let width = size.width * Layout.lineWidth
        let fade = size.width * Layout.fadeWidth
        return ZStack {
            ForEach([Layout.lineUpper, Layout.lineLower], id: \.self) { y in
                line(width: width, fade: fade, edge: edge, leading: true).position(x: width / 2, y: size.height * y)
                line(width: width, fade: fade, edge: edge, leading: false).position(x: size.width - width / 2, y: size.height * y)
            }
        }
        .accessibilityHidden(true)
    }

    private func line(width: CGFloat, fade: CGFloat, edge: CGFloat, leading: Bool) -> some View {
        let start = min(0.4, edge * 0.7 / max(width, 1))
        let full = min(0.45, edge * 1.25 / max(width, 1))
        return Rectangle()
            .fill(palette.primary)
            .frame(width: width, height: 1.5)
            .mask(LinearGradient(stops: [
                .init(color: edge > 0 ? .clear : .black, location: 0),
                .init(color: edge > 0 ? .clear : .black, location: start),
                .init(color: .black, location: full),
                .init(color: .black, location: max(0, 1 - fade / width)),
                .init(color: .clear, location: 1)
            ], startPoint: leading ? .leading : .trailing, endPoint: leading ? .trailing : .leading))
    }

    /// « 18 Jeux », en haut à droite au-dessus de la ligne
    private func counter(_ size: CGSize) -> some View {
        let count: Int = {
            switch model.currentSlot {
            case .console(let console): return library.games(for: console).count
            case .collection(.all): return library.games.count
            case .collection(let kind): return kind.games(library: library).count
            }
        }()
        return Text("\(count) \(count > 1 ? "Jeux" : "Jeu")")
            .font(.system(size: max(15, size.height * 0.032), weight: .light))
            .foregroundStyle(palette.primary)
            .frame(width: size.width * 0.4, alignment: .trailing)
            .position(x: size.width * 0.98 - size.width * 0.2, y: size.height * Layout.counterY)
            .accessibilityLabel("\(count) jeux")
    }

    // MARK: Carrousel

    private struct Slot: Identifiable {
        let offset: Int
        let slot: HomeSlot
        var id: String { slot.id }
    }

    /// Cases visibles autour de la case courante (collections et consoles) : décalage (-n…+n), sans doublon
    private func visible(_ perSide: Int) -> [Slot] {
        let list = model.slots
        guard let index = list.firstIndex(of: model.currentSlot) else { return [] }
        let left = min(perSide, (list.count - 1) / 2)
        let right = min(perSide, list.count - 1 - left)
        return (-left...right).map { offset in Slot(offset: offset, slot: list[(index + offset + list.count * 4) % list.count]) }
    }

    /// Animation du carrousel selon Réglages › Interface › Transitions
    private var carouselAnimation: Animation? {
        guard !reduceMotion else { return nil }
        switch transition {
        case "instant": return nil
        case "fade": return .easeInOut(duration: 0.3)
        default: return .spring(response: 0.38, dampingFraction: 0.86)
        }
    }

    private func carousel(_ size: CGSize, landscape: Bool) -> some View {
        let perSide = landscape ? Layout.neighborsLandscape : Layout.neighborsPortrait
        return ZStack {
            ForEach(visible(perSide)) { item in
                switch item.slot {
                case .console(let console):
                    carouselItem(console, offset: item.offset, size: size, landscape: landscape)
                case .collection(let kind):
                    collectionItem(kind, offset: item.offset, size: size, landscape: landscape)
                }
            }
        }
        // Fondu : toute la bande se fond d'une case à l'autre au lieu de glisser
        .id(transition == "fade" ? model.currentRaw : "carousel")
        .transition(.opacity)
        .animation(carouselAnimation, value: model.currentRaw)
    }

    /// Collection sur la bande : dossier du thème Linear, son nom en français dessous pour les voisines
    private func collectionItem(_ kind: GameCollection, offset: Int, size: CGSize, landscape: Bool) -> some View {
        let selected = offset == 0
        let h = size.height
        let artHeight = selected ? h * (landscape ? Layout.centerArtHeight : 0.22) : h * (landscape ? Layout.neighborArtHeight : 0.07)
        let maxWidth = selected ? size.width * (landscape ? 0.30 : 0.5) : size.width * (landscape ? 0.085 : 0.2)
        return VStack(spacing: h * 0.012) {
            Group {
                if let image = kind.image {
                    Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: kind.symbol).resizable().scaledToFit().foregroundStyle(palette.secondary)
                }
            }
            .frame(maxWidth: maxWidth, maxHeight: artHeight)
            .shadow(color: .black.opacity(0.35), radius: selected ? 18 : 6, y: selected ? 10 : 4)
            if !selected {
                Text(kind.title)
                    .font(.system(size: max(10, h * 0.022), weight: .regular))
                    .foregroundStyle(palette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: maxWidth * 1.3)
            }
        }
        .position(x: itemX(offset, size: size, landscape: landscape), y: selected ? h * Layout.centerArtY : h * 0.5)
        .transition(.opacity)
        .zIndex(selected ? 2 : 1)
        .onTapGesture {
            if selected { model.openCurrent() } else { model.select(.collection(kind)) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Collection \(kind.title)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func itemX(_ offset: Int, size: CGSize, landscape: Bool) -> CGFloat {
        guard offset != 0 else { return size.width / 2 + drag }
        let gap = landscape ? Layout.firstNeighborGap : 0.38
        let distance = gap + CGFloat(abs(offset) - 1) * Layout.neighborSpacing
        return size.width * (0.5 + (offset < 0 ? -distance : distance)) + drag
    }

    @ViewBuilder
    private func carouselItem(_ console: Console, offset: Int, size: CGSize, landscape: Bool) -> some View {
        let selected = offset == 0
        let h = size.height
        // Illustration ES-DE : logo et année déjà dessinés dedans, l'image prend leur place
        let labeled = art.systemArtLabeled.contains(console) && art.systemArt[console] != nil
        let grow: CGFloat = labeled ? (selected ? 1.1 : 1.7) : 1
        let artHeight = grow * (selected ? h * (landscape ? Layout.centerArtHeight : 0.22) : h * (landscape ? Layout.neighborArtHeight : 0.07))
        let maxWidth = grow * (selected ? size.width * (landscape ? 0.30 : 0.5) : size.width * (landscape ? 0.085 : 0.2))
        VStack(spacing: h * 0.012) {
            systemArt(console, height: artHeight, maxWidth: maxWidth, selected: selected)
            if !selected && !labeled {
                // Voisines : logo et année sous l'image
                ConsoleEmblem(console: console, height: h * Layout.neighborLogoHeight, alignment: .center)
                    .frame(maxWidth: maxWidth * (landscape ? 1.2 : 0.9))
                Text(console.year)
                    .font(.system(size: max(8, h * 0.016), weight: .regular))
                    .foregroundStyle(palette.secondary)
            }
        }
        .saturation(selected ? 1 : 0.8)
        .position(x: itemX(offset, size: size, landscape: landscape),
                  y: selected && !labeled ? h * Layout.centerArtY : h * 0.5)
        .transition(.opacity)
        .zIndex(selected ? 2 : 1)
        .onTapGesture {
            if selected { model.openCurrent() } else { model.select(.console(console)) }
        }
        .contextMenu {
            Button { router.systemSheet = console } label: { Label("Fiche de la console", systemImage: "info.circle") }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(console.name)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .onAppear { art.loadSystemArt(console); art.load(console) }
    }

    /// Image de la console (manette, borne…) ; à défaut son logo en grand
    @ViewBuilder
    private func systemArt(_ console: Console, height: CGFloat, maxWidth: CGFloat, selected: Bool) -> some View {
        if let image = art.systemArt[console] {
            Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(maxWidth: maxWidth, maxHeight: height)
                .shadow(color: .black.opacity(0.35), radius: selected ? 18 : 6, y: selected ? 10 : 4)
        } else {
            ConsoleEmblem(console: console, height: height * (selected ? 0.42 : 0.5), alignment: .center)
                .frame(maxWidth: maxWidth, maxHeight: height)
                .opacity(selected ? 1 : 0.9)
        }
    }

    /// Sous la console courante : son logo en grand et son année
    private func centerTitle(_ size: CGSize, landscape: Bool) -> some View {
        let h = size.height
        let collection = model.currentSlot.collection
        let labeled = collection == nil && art.systemArtLabeled.contains(model.current) && art.systemArt[model.current] != nil
        return VStack(spacing: h * 0.008) {
            if let collection {
                Text(collection.title)
                    .font(.system(size: max(22, h * (landscape ? 0.055 : 0.035)), weight: .light))
                    .foregroundStyle(palette.primary)
                Text("Collection")
                    .font(.system(size: max(13, h * (landscape ? 0.028 : 0.02)), weight: .semibold))
                    .foregroundStyle(palette.secondary)
            } else {
                ConsoleEmblem(console: model.current, height: h * (landscape ? Layout.centerLogoHeight : 0.05), alignment: .center)
                    .frame(maxWidth: size.width * (landscape ? 0.34 : 0.7))
                Text(model.current.year)
                    .font(.system(size: max(13, h * (landscape ? 0.03 : 0.022)), weight: .semibold))
                    .foregroundStyle(palette.primary)
            }
        }
        .id(model.currentRaw)
        .transition(.opacity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.currentRaw)
        .opacity(labeled ? 0 : 1)
        .position(x: size.width / 2, y: h * (landscape ? Layout.centerLogoY : 0.71))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Debout : sous la bande, le fabricant, l'année et le début de la description de la console (fiches Linear),
    /// pour ne pas laisser la moitié basse vide ; un toucher ouvre la fiche complète
    private func portraitInfo(_ size: CGSize) -> some View {
        let console = model.current
        let collection = model.currentSlot.collection
        let info = collection == nil ? SystemInfo.of(console) : nil
        let labeled = collection == nil && art.systemArtLabeled.contains(console) && art.systemArt[console] != nil
        let top = size.height * (labeled ? 0.665 : 0.765)
        let bottom = size.height - max(40, size.height * Layout.helpPanelHeight) - safeBottom - DS.Spacing.md
        return VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            if let maker = info?.manufacturer {
                Text([maker, info?.year].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(palette.primary)
            }
            if let collection {
                Text(collection.summary)
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(palette.secondary)
            }
            if let text = info?.description {
                Text(text)
                    .font(.system(size: 15, weight: .light))
                    .lineSpacing(3)
                    .foregroundStyle(palette.secondary)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: false)
            }
        }
        .padding(.horizontal, DS.Spacing.lg)
        .frame(width: size.width, height: max(0, bottom - top), alignment: .topLeading)
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.8),
                                     .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .position(x: size.width / 2, y: top + max(0, bottom - top) / 2)
        .id(model.currentRaw)
        .transition(.opacity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.currentRaw)
        .onTapGesture { if collection == nil { router.systemSheet = console } else { model.openCurrent() } }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Ouvre la fiche de la console")
    }

    // MARK: Boutons et aides

    private var topButtons: some View {
        HStack(spacing: DS.Spacing.sm) {
            if model.currentSlot.collection == nil {
                RoundIconButton(icon: "info", label: "Fiche de la console") { router.systemSheet = model.current }
            }
            AddMenu(console: model.current)
            RoundIconButton(icon: "gearshape.fill", label: "Réglages") { router.openSettings() }
        }
        .tint(palette.primary)
    }

    /// Bandeau noir du bas : Menu, Sélectionner, Choisir (touchables aussi)
    private func helpBar(_ size: CGSize) -> some View {
        let height = max(40, size.height * Layout.helpPanelHeight)
        return VStack(spacing: 0) {
            Spacer()
            HStack(spacing: DS.Spacing.lg) {
                helpEntry(symbol: "line.3.horizontal.circle.fill", label: "Menu") { router.openMenu() }
                helpEntry(symbol: "a.circle.fill", label: "Sélectionner") { model.openCurrent() }
                helpEntry(symbol: "dpad.fill", label: "Choisir", action: nil)
            }
            .font(.system(size: max(13, height * 0.36), weight: .light))
            .foregroundStyle(palette.primary)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .padding(.bottom, max(0, safeBottom))
            .background(palette.helpPanel.ignoresSafeArea(edges: .horizontal))
        }
    }

    private var safeBottom: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first?.safeAreaInsets.bottom ?? 0
    }

    private func helpEntry(symbol: String, label: String, action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(label)
            }
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
    }

    // MARK: Glissement

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                drag = value.translation.width * 0.35
            }
            .onEnded { value in
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) { drag = 0 }
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                let moved = value.translation.width + value.predictedEndTranslation.width * 0.3
                if moved < -Layout.swipeThreshold { model.step(1) } else if moved > Layout.swipeThreshold { model.step(-1) }
            }
    }
}
