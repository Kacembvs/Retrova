import SwiftUI

/// Menu principal façon ES-DE (thème Linear) : ouvert par le bouton Menu de la manette ou du bandeau d'aides.
/// Une liste centrée sur un panneau sombre, la ligne choisie en blanc ; ↑ ↓ pour choisir, A pour valider,
/// B ou Menu pour fermer. Chaque entrée mène vers ce qui existe déjà (réglages, dossiers, BIOS…).
@MainActor
final class LinearMainMenuModel: ObservableObject {
    struct Item: Identifiable {
        let id: String
        let title: String
        let symbol: String
        /// Trait de séparation au-dessus de l'entrée (groupes, comme ES-DE)
        var separated = false
        let action: () -> Void
    }

    @Published var focus = 0
    /// Console concernée par les entrées « de la console » (celle de l'accueil ou de la liste ouverte)
    let console: Console
    private weak var router: AppRouter?

    init(console: Console, router: AppRouter) {
        self.console = console
        self.router = router
    }

    var items: [Item] {
        guard let router else { return [] }
        let console = self.console
        let library = router.library
        var list: [Item] = []
        if ESDEBridge.available {
            list.append(Item(id: "esde", title: "Ouvrir ES-DE (moteur d'origine, essai)", symbol: "tv") {
                ESDEBridge.open()
            })
        }
        return list + [
            Item(id: "system", title: "Fiche de la \(console.shortName)", symbol: "info.circle", separated: ESDEBridge.available) {
                router.systemSheet = console
            },
            Item(id: "consoleSettings", title: "Réglages de la \(console.shortName)", symbol: "slider.horizontal.3") {
                router.openSettings(.console(console))
            },
            Item(id: "addGames", title: "Ajouter des jeux \(console.shortName)", symbol: "plus.circle", separated: true) {
                router.importRequest = .init(console: console, folder: false)
            },
            Item(id: "linkFolder", title: "Relier un dossier de jeux", symbol: "folder.badge.plus") {
                router.showLinker = true
            },
            Item(id: "sources", title: "Mes dossiers de jeux", symbol: "folder") {
                router.openSettings(.sources)
            },
            Item(id: "refresh", title: "Actualiser la bibliothèque", symbol: "arrow.clockwise") {
                library.refresh(full: true)
            },
            Item(id: "bios", title: "Ajouter des BIOS", symbol: "cpu", separated: true) {
                router.showBIOSPicker = true
            },
            Item(id: "scraper", title: "Scraper (fiches et images)", symbol: "square.and.arrow.down.on.square") {
                router.openSettings(.scraper)
            },
            Item(id: "gameMedia", title: "Affichage des jeux (image, vidéo)", symbol: "play.rectangle") {
                router.openSettings(.gameMedia)
            },
            Item(id: "menuTouch", title: MenuTouchSettings.overlayMode ? "Toucher l'écran (masquer la manette tactile)" : "Manette tactile à l'écran",
                 symbol: "gamecontroller") {
                UserDefaults.standard.set(MenuTouchSettings.overlayMode ? "direct" : "overlay", forKey: MenuTouchSettings.modeKey)
            },
            Item(id: "esdeThemes", title: "Thèmes ES-DE", symbol: "paintbrush") {
                router.openSettings(.esdeThemes)
            },
            Item(id: "launch", title: "Écran de lancement", symbol: "opticaldisc") {
                router.openSettings(.launchScreen)
            },
            Item(id: "jit", title: "JIT (consoles 3D)", symbol: "bolt") {
                router.openSettings(.jit)
            },
            Item(id: "settings", title: "Tous les réglages", symbol: "gearshape", separated: true) {
                router.openSettings()
            }
        ]
    }

    func handle(_ command: NavCommand) {
        let count = items.count
        switch command {
        case .up: move(to: (focus - 1 + count) % count)
        case .down: move(to: (focus + 1) % count)
        case .confirm: activate(focus)
        case .back, .options: router?.closeMenu()
        default: break
        }
    }

    func activate(_ index: Int) {
        let list = items
        guard index < list.count else { return }
        FocusFeedback.shared.confirmed()
        router?.closeMenu()
        list[index].action()
    }

    private func move(to index: Int) {
        guard index != focus else { return }
        focus = index
        FocusFeedback.shared.moved()
    }
}

struct LinearMainMenuView: View {
    @ObservedObject var model: LinearMainMenuModel
    let onClose: () -> Void
    @AppStorage(InterfacePreference.linearScheme) private var schemeName = "dark"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var palette: LinearPalette { .named(schemeName) }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let rowHeight: CGFloat = landscape ? max(30, geo.size.height * 0.054) : 50
            ZStack {
                Color.black.opacity(0.6).ignoresSafeArea()
                    .onTapGesture(perform: onClose)
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    Text("MENU PRINCIPAL")
                        .font(.system(size: landscape ? max(17, geo.size.height * 0.036) : 20, weight: .light))
                        .tracking(2)
                        .foregroundStyle(palette.primary)
                        .frame(height: rowHeight * (landscape ? 1.1 : 1.3))
                        .accessibilityAddTraits(.isHeader)
                    Rectangle().fill(palette.primary.opacity(0.85)).frame(height: 1.5)
                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 0) {
                                ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                                    if item.separated {
                                        Rectangle().fill(Color(white: 0x54 / 255)).frame(height: 1)
                                            .padding(.horizontal, DS.Spacing.md)
                                    }
                                    row(item, index: index, height: rowHeight, landscape: landscape)
                                        .id(item.id)
                                }
                            }
                        }
                        .frame(height: min(CGFloat(model.items.count) * rowHeight + 6, geo.size.height * (landscape ? 0.66 : 0.6)))
                        .onChange(of: model.focus) { index in
                            let list = model.items
                            guard index < list.count else { return }
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { proxy.scrollTo(list[index].id, anchor: .center) }
                        }
                    }
                    Rectangle().fill(palette.primary.opacity(0.85)).frame(height: 1.5)
                    HStack(spacing: DS.Spacing.lg) {
                        Label("Choisir", systemImage: "a.circle.fill")
                        Button(action: onClose) { Label("Fermer", systemImage: "b.circle.fill") }.buttonStyle(.plain)
                    }
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(palette.secondary)
                    .frame(height: rowHeight)
                }
                .frame(width: min(geo.size.width * (landscape ? 0.46 : 0.9), 560))
                .background(Color(white: 0x2A / 255), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(white: 0x54 / 255), lineWidth: 1))
                .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
            }
        }
        .accessibilityAddTraits(.isModal)
    }

    private func row(_ item: LinearMainMenuModel.Item, index: Int, height: CGFloat, landscape: Bool) -> some View {
        let focused = index == model.focus
        return Button { model.activate(index) } label: {
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: item.symbol)
                    .frame(width: 26)
                    .foregroundStyle(focused ? palette.primary : Color(white: 0x99 / 255))
                Text(item.title).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: DS.Spacing.sm)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .light))
                    .opacity(focused ? 1 : 0.4)
            }
            .font(.system(size: landscape ? max(15, height * 0.4) : 17, weight: focused ? .regular : .light))
            .foregroundStyle(focused ? palette.primary : Color(white: 0xC2 / 255))
            .padding(.horizontal, DS.Spacing.md)
            .frame(height: height)
            .background(focused ? Color.white.opacity(0.12) : .clear)
            .overlay(alignment: .leading) {
                Rectangle().fill(focused ? palette.primary : .clear).frame(width: 3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(focused ? .isSelected : [])
    }
}
