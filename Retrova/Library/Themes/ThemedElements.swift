import SwiftUI

// Dessin des éléments d'un thème ES-DE (image, text, datetime, rating, video, helpsystem…) dans un écran de
// largeur W et hauteur H, avec les règles d'ES-DE : positions et tailles en fraction de l'écran, origin,
// tailles de police en fraction de la hauteur (ou de la largeur debout), zIndex.

/// Écran sur lequel se dessine un thème
struct ThemeCanvas {
    let size: CGSize
    var W: CGFloat { size.width }
    var H: CGFloat { size.height }
    /// Base des tailles de police : hauteur de l'écran couché, largeur debout (comme ES-DE)
    var fontBase: CGFloat { min(W, H) }

    func point(_ pair: (Double, Double)) -> CGPoint { CGPoint(x: CGFloat(pair.0) * W, y: CGFloat(pair.1) * H) }
    func size(_ pair: (Double, Double)) -> CGSize { CGSize(width: CGFloat(pair.0) * W, height: CGFloat(pair.1) * H) }

    /// Cadre d'un élément de taille connue : pos est le point « origin » de l'élément
    func frame(_ element: ThemeElement, size: CGSize, defaultPos: (Double, Double) = (0, 0)) -> CGRect {
        let pos = point(element.pair("pos", defaultPos))
        let origin = element.pair("origin", (0, 0))
        return CGRect(x: pos.x - CGFloat(origin.0) * size.width, y: pos.y - CGFloat(origin.1) * size.height,
                      width: size.width, height: size.height)
    }

    func fontSize(_ element: ThemeElement, _ fallback: Double) -> CGFloat { CGFloat(element.float("fontSize", fallback)) * fontBase }
}

extension ThemeColor {
    var swiftUI: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
}

enum ThemeText {
    static func letterCase(_ text: String, _ mode: String?) -> String {
        switch mode {
        case "uppercase": return text.uppercased()
        case "lowercase": return text.lowercased()
        case "capitalize": return text.capitalized
        default: return text
        }
    }

    static func alignment(_ value: String?) -> Alignment {
        switch value {
        case "center": return .center
        case "right": return .trailing
        default: return .leading
        }
    }

    static func textAlignment(_ value: String?) -> TextAlignment {
        switch value {
        case "center": return .center
        case "right": return .trailing
        default: return .leading
        }
    }

    static func vertical(_ value: String?) -> VerticalAlignment {
        switch value {
        case "top": return .top
        case "bottom": return .bottom
        default: return .center
        }
    }
}

/// Décalage et rotation d'un élément, puis placement dans l'écran
private struct ThemePlacement: ViewModifier {
    let element: ThemeElement
    let frame: CGRect

    func body(content: Content) -> some View {
        let rotation = element.float("rotation", 0)
        let origin = element.pair("rotationOrigin", (0.5, 0.5))
        content
            .frame(width: max(0, frame.width), height: max(0, frame.height))
            .rotationEffect(.degrees(rotation), anchor: UnitPoint(x: origin.0, y: origin.1))
            .opacity(element.float("opacity", 1))
            .position(x: frame.midX, y: frame.midY)
    }
}

extension View {
    func themePlaced(_ element: ThemeElement, _ frame: CGRect) -> some View {
        modifier(ThemePlacement(element: element, frame: frame))
    }
}

// MARK: - Image

/// Image d'un thème : chemin fixe, ou média du jeu choisi ; taille size / maxSize / cropSize comme ES-DE
struct ThemeImageView: View {
    let element: ThemeElement
    let canvas: ThemeCanvas
    /// Fichier à afficher (déjà choisi : média du jeu, chemin du thème ou image par défaut)
    let path: String?
    @State private var image: UIImage?
    @State private var loaded: String?

    var body: some View {
        // Le ZStack garde une vue réelle même sans image : sur une vue vide, SwiftUI ne lance jamais .task,
        // et l'image n'était donc jamais chargée (jaquette absente avant la vidéo, images des thèmes vides)
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
            if let image, loaded == path, let rect = frame(for: image.size) {
                content(image, rect)
            }
        }
        .allowsHitTesting(false)
        .task(id: path) { load() }
    }

    private func load() {
        guard let requested = path else { image = nil; loaded = nil; return }
        let target = max(canvas.H, canvas.W) * UIScreen.main.scale
        ThemeAssets.shared.image(requested, height: target) { result in
            image = result
            loaded = requested
        }
    }

    private func frame(for natural: CGSize) -> CGRect? {
        guard natural.width > 0, natural.height > 0 else { return nil }
        let aspect = natural.width / natural.height
        var size: CGSize
        if let raw = element.pair("size") {
            let s = canvas.size(raw)
            if s.width > 0 && s.height > 0 { size = s }
            else if s.width > 0 { size = CGSize(width: s.width, height: s.width / aspect) }
            else if s.height > 0 { size = CGSize(width: s.height * aspect, height: s.height) }
            else { size = CGSize(width: canvas.W * 0.01, height: canvas.H * 0.01) }
        } else if let raw = element.pair("maxSize") ?? element.pair("cropSize") {
            let box = canvas.size(raw)
            if element.has("cropSize") {
                size = box
            } else {
                let scale = min(box.width / natural.width, box.height / natural.height)
                size = CGSize(width: natural.width * scale, height: natural.height * scale)
            }
        } else {
            // Sans taille : taille naturelle, ramenée à un écran de 1080 pixels de haut comme référence
            let scale = canvas.H / 1080 * UIScreen.main.scale
            size = CGSize(width: natural.width * scale, height: natural.height * scale)
        }
        return canvas.frame(element, size: size)
    }

    @ViewBuilder
    private func content(_ image: UIImage, _ rect: CGRect) -> some View {
        let color = element.color("color") ?? .white
        let radius = CGFloat(element.float("cornerRadius", 0)) * canvas.W
        let flipX: CGFloat = element.bool("flipHorizontal", false) ? -1 : 1
        let flipY: CGFloat = element.bool("flipVertical", false) ? -1 : 1
        let tiny = image.size.width * image.scale <= 8 && image.size.height * image.scale <= 8
        Group {
            if element.bool("tile", false) && tiny {
                // Image d'un pixel répétée (fond uni) : un simple aplat de la couleur
                Rectangle().fill(Color(.sRGB, red: color.r, green: color.g, blue: color.b, opacity: 1))
            } else if element.bool("tile", false) {
                Image(uiImage: image).resizable(resizingMode: .tile)
                    .colorMultiply(Color(.sRGB, red: color.r, green: color.g, blue: color.b, opacity: 1))
            } else {
                Image(uiImage: image).resizable()
                    .aspectRatio(contentMode: element.has("cropSize") ? .fill : .fit)
                    .colorMultiply(Color(.sRGB, red: color.r, green: color.g, blue: color.b, opacity: 1))
            }
        }
        .frame(width: rect.width, height: rect.height)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .scaleEffect(x: flipX, y: flipY)
        .saturation(element.float("saturation", 1))
        .brightness(element.float("brightness", 0) * 0.5)
        .opacity(color.a)
        .themePlaced(element, rect)
    }
}

// MARK: - Texte

/// Texte d'un thème (text, datetime, gamelistinfo) : police du thème, alignements, casse, fond, défilement
/// automatique des longs textes (« container » d'ES-DE)
struct ThemeTextView: View {
    let element: ThemeElement
    let canvas: ThemeCanvas
    let text: String
    var defaultFontSize = 0.045

    var body: some View {
        let points = canvas.fontSize(element, defaultFontSize)
        let font = ThemeAssets.shared.font(element.string("fontPath"), size: points)
        let color = element.color("color") ?? ThemeColor(r: 0, g: 0, b: 0, a: 1)
        let spacing = max(0, CGFloat(element.float("lineSpacing", 1.5) - 1.0)) * points * 0.6
        let raw = canvas.size(element.pair("size", (0, 0)))
        let estimatedWidth = raw.width > 0 ? raw.width : min(canvas.W, CGFloat(text.count) * points * 0.62 + points)
        let height = raw.height > 0 ? raw.height : points * 1.35
        let rect = canvas.frame(element, size: CGSize(width: estimatedWidth, height: height))
        let shown = ThemeText.letterCase(text, element.string("letterCase"))
        let horizontal = ThemeText.alignment(element.string("horizontalAlignment"))
        let vertical = ThemeText.vertical(element.string("verticalAlignment"))
        let container = element.bool("container") ?? (raw.height > 0 && raw.height > points * 2.2)
        ZStack(alignment: Alignment(horizontal: horizontal.horizontal, vertical: vertical)) {
            if let background = element.color("backgroundColor") {
                RoundedRectangle(cornerRadius: CGFloat(element.float("backgroundCornerRadius", 0)) * canvas.W)
                    .fill(background.swiftUI)
            }
            if container {
                AutoScrollingText(text: shown, font: font, color: color.swiftUI, spacing: spacing,
                                  alignment: ThemeText.textAlignment(element.string("horizontalAlignment")),
                                  delay: element.float("containerStartDelay", 4.5),
                                  speed: element.float("containerScrollSpeed", 1))
            } else {
                Text(shown)
                    .font(font)
                    .foregroundStyle(color.swiftUI)
                    .lineSpacing(spacing)
                    .multilineTextAlignment(ThemeText.textAlignment(element.string("horizontalAlignment")))
                    .lineLimit(raw.height > points * 2.2 ? nil : 1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(raw.width > 0 ? 0.85 : 1)
            }
        }
        .frame(width: rect.width, height: rect.height, alignment: Alignment(horizontal: horizontal.horizontal, vertical: vertical))
        .clipped()
        .themePlaced(element, rect)
        .allowsHitTesting(false)
    }
}

/// Long texte qui défile tout seul vers le bas puis revient en haut (description d'un jeu)
private struct AutoScrollingText: View {
    let text: String
    let font: Font
    let color: Color
    let spacing: CGFloat
    let alignment: TextAlignment
    let delay: Double
    let speed: Double
    @State private var contentHeight: CGFloat = 0
    @State private var offset: CGFloat = 0

    var body: some View {
        GeometryReader { box in
            Text(text)
                .font(font)
                .foregroundStyle(color)
                .lineSpacing(spacing)
                .multilineTextAlignment(alignment)
                .frame(width: box.size.width, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { inner in Color.clear.preference(key: TextHeightKey.self, value: inner.size.height) })
                .offset(y: -offset)
                .onPreferenceChange(TextHeightKey.self) { contentHeight = $0 }
                .task(id: "\(text.hashValue)|\(Int(contentHeight))|\(Int(box.size.height))") {
                    offset = 0
                    let overflow = contentHeight - box.size.height
                    guard overflow > 4 else { return }
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: UInt64(max(0.5, delay) * 1_000_000_000))
                        guard !Task.isCancelled else { return }
                        let duration = Double(overflow) / (18 * max(0.1, speed))
                        withAnimation(.linear(duration: duration)) { offset = overflow }
                        try? await Task.sleep(nanoseconds: UInt64((duration + 3) * 1_000_000_000))
                        guard !Task.isCancelled else { return }
                        withAnimation(.easeInOut(duration: 0.4)) { offset = 0 }
                    }
                }
        }
        .clipped()
    }
}

private struct TextHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: - Note

struct ThemeRatingView: View {
    let element: ThemeElement
    let canvas: ThemeCanvas
    /// Note sur 5
    let rating: Double

    var body: some View {
        let raw = canvas.size(element.pair("size", (0, 0.06)))
        let height = raw.height > 0 ? raw.height : max(raw.width / 5, canvas.H * 0.04)
        let width = raw.width > 0 ? raw.width : height * 5
        let rect = canvas.frame(element, size: CGSize(width: width, height: height))
        let color = (element.color("color") ?? .white).swiftUI
        if !(element.bool("hideIfZero", false) && rating <= 0) {
            ZStack(alignment: .leading) {
                stars(filled: false).foregroundStyle(color.opacity(0.35))
                stars(filled: true).foregroundStyle(color)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: width * CGFloat(max(0, min(5, rating)) / 5))
                    }
            }
            .frame(width: width, height: height)
            .themePlaced(element, rect)
            .allowsHitTesting(false)
        }
    }

    private func stars(filled: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { _ in
                Image(systemName: filled ? "star.fill" : "star")
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

// MARK: - Vidéo

/// Vidéo du jeu choisi (après le délai du thème), l'image du jeu en attendant
struct ThemeVideoView: View {
    let element: ThemeElement
    let canvas: ThemeCanvas
    let video: URL?
    let still: String?
    let active: Bool
    @AppStorage(GameMediaSettings.videoKey) private var videoOn = true
    @AppStorage(GameMediaSettings.videoSoundKey) private var sound = true
    @AppStorage(GameMediaSettings.videoDelayKey) private var userDelay = GameMediaSettings.defaultDelay
    @State private var playing = false

    var body: some View {
        let box = canvas.size(element.pair("cropSize") ?? element.pair("maxSize") ?? element.pair("size") ?? (0.4, 0.4))
        let rect = canvas.frame(element, size: box)
        ZStack {
            if let still {
                ThemeImageView(element: stillElement, canvas: canvas, path: still)
            }
            if let video, playing, active, videoOn {
                GameVideoView(url: video, muted: !(sound && element.bool("audio", true)), loop: true, playing: true,
                              fill: element.has("cropSize"))
                    .frame(width: rect.width, height: rect.height)
                    .clipShape(RoundedRectangle(cornerRadius: CGFloat(element.float("videoCornerRadius", 0)) * canvas.W))
                    .position(x: rect.midX, y: rect.midY)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .task(id: "\(video?.path ?? "")|\(active)") {
            playing = false
            guard video != nil, active else { return }
            // Délai réglé par Kacem (Réglages › Affichage des jeux), comme avec Linear
            let delay = userDelay
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.5)) { playing = true }
        }
    }

    /// L'image d'attente prend la place de la vidéo (imageSize / imageMaxSize du thème, sinon les siens)
    private var stillElement: ThemeElement {
        var copy = ThemeElement(type: "image", name: element.name)
        copy.props = element.props
        if let size = element.string("imageMaxSize") { copy.props["maxSize"] = size; copy.props["size"] = nil }
        if let size = element.string("imageSize") { copy.props["size"] = size; copy.props["maxSize"] = nil }
        if copy.props["size"] == nil && copy.props["maxSize"] == nil { copy.props["maxSize"] = element.string("size") }
        copy.props["cornerRadius"] = element.string("imageCornerRadius")
        return copy
    }
}

// MARK: - Aides (helpsystem)

struct ThemeHelpEntry: Identifiable {
    let id: String
    let symbol: String
    let label: String
    let action: () -> Void
}

struct ThemeHelpView: View {
    let element: ThemeElement
    let canvas: ThemeCanvas
    let entries: [ThemeHelpEntry]

    var body: some View {
        let points = canvas.fontSize(element, 0.035) * CGFloat(element.float("entryRelativeScale", 1))
        let font = ThemeAssets.shared.font(element.string("fontPath"), size: points)
        let text = (element.color("textColor") ?? ThemeColor(r: 0.47, g: 0.47, b: 0.47, a: 1)).swiftUI
        let icon = (element.color("iconColor") ?? ThemeColor(r: 0.47, g: 0.47, b: 0.47, a: 1)).swiftUI
        let spacing = CGFloat(element.float("entrySpacing", 0.00833)) * canvas.W
        let gap = CGFloat(element.float("iconTextSpacing", 0.00416)) * canvas.W
        let width = min(canvas.W, CGFloat(entries.reduce(0) { $0 + $1.label.count }) * points * 0.62
                        + CGFloat(entries.count) * (points * 1.3 + spacing + gap))
        let rect = canvas.frame(element, size: CGSize(width: width, height: points * 1.6), defaultPos: (0.012, 0.9515))
        HStack(spacing: spacing) {
            ForEach(entries) { entry in
                Button(action: entry.action) {
                    HStack(spacing: gap) {
                        Image(systemName: entry.symbol).font(.system(size: points * 1.1)).foregroundStyle(icon)
                        Text(ThemeText.letterCase(entry.label, element.string("letterCase"))).font(font).foregroundStyle(text)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .themePlaced(element, rect)
    }
}
