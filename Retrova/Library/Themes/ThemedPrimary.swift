import SwiftUI

// Éléments principaux des thèmes ES-DE : carousel, textlist et grid, avec les calculs d'ES-DE
// (es-core/src/components/primary/CarouselComponent.h, licence MIT) pour placer et grossir les cases.

/// Une case d'un élément principal : une console ou une collection (accueil), un jeu ou un dossier (liste)
struct ThemedItem: Identifiable {
    let id: String
    let title: String
    let image: String?
    var secondary = false
    var favorite = false
}

enum ThemeZ {
    static func index(_ element: ThemeElement) -> Double {
        if let z = element.float("zIndex") { return z }
        switch element.type {
        case "image", "video": return 30
        case "animation": return 35
        case "text", "datetime": return 40
        case "rating", "gamelistinfo", "badges": return 45
        case "helpsystem": return 100
        default: return 50
        }
    }
}

// MARK: - Carousel

/// Carrousel d'ES-DE (horizontal ou vertical ; les roues sont dessinées en ligne). `camOffset` suit la case
/// choisie en continu : la position change en douceur, comme dans ES-DE.
struct ThemeCarouselView: View, Animatable {
    let element: ThemeElement
    let canvas: ThemeCanvas
    let items: [ThemedItem]
    var camOffset: Double
    let onTap: (Int) -> Void

    var animatableData: Double {
        get { camOffset }
        set { camOffset = newValue }
    }

    var vertical: Bool { Self.isVertical(element) }

    static func isVertical(_ element: ThemeElement) -> Bool {
        let type = element.string("type") ?? "horizontal"
        return type == "vertical" || type == "verticalWheel"
    }

    private struct Slot: Identifiable {
        let id: Int
        let index: Int
        let center: CGPoint
        let box: CGSize
        let opacity: Double
        let saturation: Double
        let distance: Double
    }

    var body: some View {
        let rect = canvas.frame(element, size: canvas.size(element.pair("size", (1, 0.2324))), defaultPos: (0, 0.38378))
        let slots = layout(in: rect.size)
        let background = element.color("color") ?? ThemeColor(r: 1, g: 1, b: 1, a: 0.847)
        ZStack(alignment: .topLeading) {
            Rectangle().fill(background.swiftUI)
            ForEach(slots) { slot in
                CarouselCell(element: element, canvas: canvas, item: items[slot.index], box: slot.box,
                             selected: abs(slot.distance) < 0.5)
                    .saturation(slot.saturation)
                    .opacity(slot.opacity)
                    .position(slot.center)
                    .zIndex(-abs(slot.distance))
                    .onTapGesture { onTap(slot.index) }
            }
        }
        .frame(width: rect.width, height: rect.height)
        .clipped()
        .position(x: rect.midX, y: rect.midY)
    }

    private func layout(in size: CGSize) -> [Slot] {
        let count = items.count
        guard count > 0 else { return [] }
        let itemSize = canvas.size(element.pair("itemSize", (0.25, 0.155)))
        let maxCount = max(0.5, element.float("maxItemCount", 3))
        let itemScale = max(0.2, element.float("itemScale", 1.2))
        let margins = element.pair("selectedItemMargins", (0, 0))
        let marginScale = vertical ? canvas.H : canvas.W
        let unfocusedOpacity = element.float("unfocusedItemOpacity", 0.5)
        let imageSaturation = element.float("imageSaturation", 1)
        let unfocusedSaturation = element.float("unfocusedItemSaturation", imageSaturation)
        let spacing: CGFloat
        var xOff: CGFloat, yOff: CGFloat
        if vertical {
            spacing = ((size.height - itemSize.height * CGFloat(maxCount)) / CGFloat(maxCount)) + itemSize.height
            yOff = (size.height - itemSize.height) / 2 - CGFloat(camOffset) * spacing
            switch element.string("itemHorizontalAlignment") {
            case "left": xOff = 0
            case "right": xOff = size.width - itemSize.width
            default: xOff = (size.width - itemSize.width) / 2
            }
        } else {
            spacing = ((size.width - itemSize.width * CGFloat(maxCount)) / CGFloat(maxCount)) + itemSize.width
            xOff = (size.width - itemSize.width) / 2 - CGFloat(camOffset) * spacing
            switch element.string("itemVerticalAlignment") {
            case "top": yOff = 0
            case "bottom": yOff = size.height - itemSize.height
            default: yOff = (size.height - itemSize.height) / 2
            }
        }
        xOff += size.width * CGFloat(element.float("horizontalOffset", 0))
        yOff += size.height * CGFloat(element.float("verticalOffset", 0))
        let center = Int(camOffset.rounded(.down))
        let inclusion = Int((maxCount / 2).rounded(.up)) + 1
        var slots: [Slot] = []
        for i in (center - inclusion)..<(center + inclusion + 2) {
            if count == 1 && i != center { continue }
            var index = i % count
            if index < 0 { index += count }
            let distance = count == 1 ? 0 : Double(i) - camOffset
            var scale: Double
            if itemScale >= 1 {
                scale = 1 + (itemScale - 1) * (1 - abs(distance))
                scale = min(itemScale, max(1, scale)) / itemScale
            } else {
                scale = 1 + (1 - itemScale) * (abs(distance) - 1)
                scale = max(itemScale, min(1, scale))
            }
            var margin: CGFloat = 0
            if Double(i) < camOffset { margin = -CGFloat(margins.0) * marginScale }
            else if Double(i) > camOffset { margin = CGFloat(margins.1) * marginScale }
            if abs(distance) < 1 { margin *= CGFloat(abs(distance)) }
            let full = CGSize(width: itemSize.width * CGFloat(max(1, itemScale)), height: itemSize.height * CGFloat(max(1, itemScale)))
            let box = CGSize(width: full.width * CGFloat(scale), height: full.height * CGFloat(scale))
            let origin: CGPoint
            if vertical {
                origin = CGPoint(x: xOff, y: CGFloat(i) * spacing + yOff + margin)
            } else {
                origin = CGPoint(x: CGFloat(i) * spacing + xOff + margin, y: yOff)
            }
            let opacity = abs(distance) >= 1 ? unfocusedOpacity : unfocusedOpacity + (1 - unfocusedOpacity) * (1 - abs(distance))
            let saturation = abs(distance) >= 1 ? unfocusedSaturation
                : unfocusedSaturation + (imageSaturation - unfocusedSaturation) * (1 - abs(distance))
            slots.append(Slot(id: i, index: index,
                              center: CGPoint(x: origin.x + itemSize.width / 2, y: origin.y + itemSize.height / 2),
                              box: box, opacity: opacity, saturation: saturation, distance: distance))
        }
        return slots
    }
}

/// Une case du carrousel : son image, ou son nom écrit quand elle n'en a pas
private struct CarouselCell: View {
    let element: ThemeElement
    let canvas: ThemeCanvas
    let item: ThemedItem
    let box: CGSize
    let selected: Bool
    @State private var image: UIImage?
    @State private var loaded: String?

    var body: some View {
        Group {
            if let image, loaded == item.image {
                Image(uiImage: image).resizable()
                    .aspectRatio(contentMode: element.string("imageFit") == "cover" ? .fill : .fit)
                    .frame(width: box.width, height: box.height)
                    .clipShape(RoundedRectangle(cornerRadius: CGFloat(element.float("imageCornerRadius", 0)) * canvas.W))
            } else if item.image == nil || loaded == item.image {
                label
            } else {
                Color.clear.frame(width: box.width, height: box.height)
            }
        }
        .task(id: item.image) {
            guard let path = item.image else { image = nil; loaded = nil; return }
            let height = box.height * UIScreen.main.scale * 1.5
            ThemeAssets.shared.image(path, height: height) { result in
                image = result
                loaded = path
            }
        }
    }

    private var label: some View {
        let points = canvas.fontSize(element, 0.085) * CGFloat(element.float("textRelativeScale", 1))
        let color = (selected ? element.color("textSelectedColor") : nil) ?? element.color("textColor") ?? ThemeColor(r: 0, g: 0, b: 0, a: 1)
        let background = (selected ? element.color("textSelectedBackgroundColor") : nil) ?? element.color("textBackgroundColor")
        return Text(ThemeText.letterCase(item.title, element.string("letterCase")))
            .font(ThemeAssets.shared.font(element.string("fontPath"), size: points))
            .foregroundStyle(color.swiftUI)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.6)
            .frame(width: box.width, height: box.height)
            .background((background ?? ThemeColor(r: 1, g: 1, b: 1, a: 0)).swiftUI)
    }
}

// MARK: - Textlist

struct ThemeTextListView: View {
    let element: ThemeElement
    let canvas: ThemeCanvas
    let items: [ThemedItem]
    let selected: Int
    let onTap: (Int) -> Void

    var body: some View {
        let rect = canvas.frame(element, size: canvas.size(element.pair("size", (1, 0.8))), defaultPos: (0, 0.1))
        let points = canvas.fontSize(element, 0.045)
        let rowHeight = max(4, points * CGFloat(element.float("lineSpacing", 1.5)))
        let visible = max(1, Int(rect.height / rowHeight))
        let first = max(0, min(selected - visible / 2, items.count - visible))
        let last = min(items.count, first + visible + 1)
        let font = ThemeAssets.shared.font(element.string("fontPath"), size: points)
        let selectorHeight = element.float("selectorHeight").map { CGFloat($0) * canvas.H } ?? points * 1.5
        let selectorWidth = element.float("selectorWidth").map { CGFloat($0) * canvas.W } ?? rect.width
        let selectorY = CGFloat(selected - first) * rowHeight + (rowHeight - selectorHeight) / 2
            + CGFloat(element.float("selectorVerticalOffset", 0)) * canvas.H
        let selectorX = CGFloat(element.float("selectorHorizontalOffset", 0)) * canvas.W
        ZStack(alignment: .topLeading) {
            if !items.isEmpty {
                selector(width: selectorWidth, height: selectorHeight)
                    .offset(x: selectorX, y: selectorY)
            }
            ForEach(first..<max(first, last), id: \.self) { index in
                row(items[index], selected: index == selected, font: font, points: points)
                    .frame(width: rect.width, height: rowHeight, alignment: ThemeText.alignment(element.string("horizontalAlignment")))
                    .contentShape(Rectangle())
                    .offset(y: CGFloat(index - first) * rowHeight)
                    .onTapGesture { onTap(index) }
            }
        }
        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
        .clipped()
        .themePlaced(element, rect)
    }

    @ViewBuilder
    private func selector(width: CGFloat, height: CGFloat) -> some View {
        if let path = element.string("selectorImagePath") {
            ThemeImageView(element: ThemeElement(type: "image", name: "selector",
                                                 props: ["size": "\(width / canvas.W) \(height / canvas.H)"]),
                           canvas: canvas, path: path)
                .frame(width: width, height: height)
        } else {
            Rectangle().fill((element.color("selectorColor") ?? ThemeColor(r: 0.2, g: 0.2, b: 0.2, a: 1)).swiftUI)
                .frame(width: width, height: height)
        }
    }

    private func row(_ item: ThemedItem, selected: Bool, font: Font, points: CGFloat) -> some View {
        let primary = element.color("primaryColor") ?? ThemeColor(r: 0, g: 0, b: 1, a: 1)
        let secondary = element.color("secondaryColor") ?? ThemeColor(r: 0, g: 1, b: 0, a: 1)
        let selectedColor = element.color("selectedColor") ?? primary
        let selectedSecondary = element.color("selectedSecondaryColor") ?? selectedColor
        let color = item.secondary ? (selected ? selectedSecondary : secondary) : (selected ? selectedColor : primary)
        let indicators = element.string("indicators") ?? "symbols"
        var prefix = ""
        if indicators != "none" {
            if item.favorite { prefix = indicators == "ascii" ? "* " : "★ " }
            if item.secondary { prefix = indicators == "ascii" ? "# " : "▸ " }
        }
        let margin = CGFloat(element.float("horizontalMargin", 0)) * canvas.W
        let background = selected ? element.color("selectedBackgroundColor") : nil
        return Text(prefix + ThemeText.letterCase(item.title, element.string("letterCase")))
            .font(font)
            .foregroundStyle(color.swiftUI)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, margin)
            .background((background ?? ThemeColor(r: 0, g: 0, b: 0, a: 0)).swiftUI)
    }
}

// MARK: - Grid

struct ThemeGridView: View {
    let element: ThemeElement
    let canvas: ThemeCanvas
    let items: [ThemedItem]
    let selected: Int
    let onTap: (Int) -> Void

    private struct Metrics {
        let rect: CGRect
        let item: CGSize
        let spacing: CGSize
        let columns: Int
        let rows: Int
    }

    private static func metrics(_ element: ThemeElement, _ canvas: ThemeCanvas) -> Metrics {
        let rect = canvas.frame(element, size: canvas.size(element.pair("size", (1, 0.8))), defaultPos: (0, 0.1))
        let item = canvas.size(element.pair("itemSize", (0.15, 0.25)))
        let spacing = canvas.size(element.pair("itemSpacing", (0.02, 0.03)))
        let columns = max(1, Int((rect.width + spacing.width) / max(1, item.width + spacing.width)))
        let rows = max(1, Int((rect.height + spacing.height) / max(1, item.height + spacing.height)))
        return Metrics(rect: rect, item: item, spacing: spacing, columns: columns, rows: rows)
    }

    /// Colonnes de la grille (pour que la manette se déplace comme à l'écran)
    static func columns(_ element: ThemeElement, _ canvas: ThemeCanvas) -> Int { metrics(element, canvas).columns }

    var body: some View {
        let m = Self.metrics(element, canvas)
        let row = selected / m.columns
        let totalRows = (items.count + m.columns - 1) / m.columns
        let firstRow = max(0, min(row - (m.rows - 1) / 2, totalRows - m.rows))
        let firstIndex = firstRow * m.columns
        let lastIndex = min(items.count, (firstRow + m.rows + 1) * m.columns)
        let usedWidth = CGFloat(m.columns) * m.item.width + CGFloat(m.columns - 1) * m.spacing.width
        let left = (m.rect.width - usedWidth) / 2
        ZStack(alignment: .topLeading) {
            ForEach(firstIndex..<max(firstIndex, lastIndex), id: \.self) { index in
                let column = index % m.columns
                let line = index / m.columns - firstRow
                GridCell(element: element, canvas: canvas, item: items[index], size: m.item, selected: index == selected)
                    .position(x: left + CGFloat(column) * (m.item.width + m.spacing.width) + m.item.width / 2,
                              y: CGFloat(line) * (m.item.height + m.spacing.height) + m.item.height / 2)
                    .zIndex(index == selected ? 1 : 0)
                    .onTapGesture { onTap(index) }
            }
        }
        .frame(width: m.rect.width, height: m.rect.height, alignment: .topLeading)
        .clipped()
        .themePlaced(element, m.rect)
    }
}

private struct GridCell: View {
    let element: ThemeElement
    let canvas: ThemeCanvas
    let item: ThemedItem
    let size: CGSize
    let selected: Bool
    @State private var image: UIImage?
    @State private var loaded: String?

    private func scaled(_ key: String) -> CGSize {
        let factor = CGFloat(element.float(key, 1))
        return CGSize(width: size.width * factor, height: size.height * factor)
    }

    /// Curseur de la grille : image du thème (souvent un simple cadre) teintée, sinon un aplat de couleur
    @ViewBuilder
    private var selector: some View {
        let box = scaled("selectorRelativeScale")
        if let path = element.string("selectorImage") {
            GridDecoration(path: path, color: element.color("selectorColor"), size: box)
        } else if let color = element.color("selectorColor") {
            RoundedRectangle(cornerRadius: CGFloat(element.float("selectorCornerRadius", 0)) * canvas.W)
                .fill(color.swiftUI)
                .frame(width: box.width, height: box.height)
                .allowsHitTesting(false)
        }
    }

    var body: some View {
        let scale = selected ? CGFloat(element.float("itemScale", 1.05)) : 1
        let imageScale = CGFloat(element.float("imageRelativeScale", 1))
        let opacity = selected ? 1 : element.float("unfocusedItemOpacity", 1)
        let layer = element.string("selectorLayer") ?? "top"
        ZStack {
            if selected && layer == "bottom" { selector }
            if let path = element.string("backgroundImage") {
                GridDecoration(path: path, color: element.color("backgroundColor"), size: scaled("backgroundRelativeScale"))
            } else if let background = element.color("backgroundColor") {
                RoundedRectangle(cornerRadius: CGFloat(element.float("backgroundCornerRadius", 0)) * canvas.W)
                    .fill(background.swiftUI)
                    .frame(width: scaled("backgroundRelativeScale").width, height: scaled("backgroundRelativeScale").height)
            }
            if selected && layer == "middle" { selector }
            if let image, loaded == item.image {
                Image(uiImage: image).resizable()
                    .aspectRatio(contentMode: element.string("imageFit") == "cover" ? .fill : .fit)
                    .frame(width: size.width * imageScale, height: size.height * imageScale)
                    .clipShape(RoundedRectangle(cornerRadius: CGFloat(element.float("imageCornerRadius", 0)) * canvas.W))
            } else if item.image == nil || loaded == item.image {
                Text(ThemeText.letterCase(item.title, element.string("letterCase")))
                    .font(ThemeAssets.shared.font(element.string("fontPath"), size: canvas.fontSize(element, 0.045) * CGFloat(element.float("textRelativeScale", 1))))
                    .foregroundStyle((element.color("textColor") ?? ThemeColor(r: 0, g: 0, b: 0, a: 1)).swiftUI)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
                    .padding(4)
            }
            if selected && layer == "top" { selector }
        }
        .frame(width: size.width, height: size.height)
        .scaleEffect(scale)
        .opacity(opacity)
        .task(id: item.image) {
            guard let path = item.image else { image = nil; loaded = nil; return }
            ThemeAssets.shared.image(path, height: size.height * UIScreen.main.scale * 1.5) { result in
                image = result
                loaded = path
            }
        }
    }
}

/// Image décorative d'une case de grille (curseur, fond), teintée par la couleur du thème
private struct GridDecoration: View {
    let path: String
    let color: ThemeColor?
    let size: CGSize
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.clear.frame(width: 1, height: 1)
            if let image {
                let tint = color ?? .white
                Image(uiImage: image).resizable()
                    .colorMultiply(Color(.sRGB, red: tint.r, green: tint.g, blue: tint.b, opacity: 1))
                    .opacity(tint.a)
                    .frame(width: size.width, height: size.height)
            }
        }
        .allowsHitTesting(false)
        .task(id: path) {
            ThemeAssets.shared.image(path, height: size.height * UIScreen.main.scale) { result in image = result }
        }
    }
}
