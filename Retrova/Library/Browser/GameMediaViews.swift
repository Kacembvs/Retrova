import SwiftUI
import AVFoundation
import PDFKit

/// Affichage des médias d'un jeu dans la liste, comme ES-DE : une image au choix, puis la vidéo du jeu après
/// un délai réglable (3 s par défaut), avec ou sans son, en boucle ou une seule fois.
/// Réglages › Affichage des jeux (aussi dans le menu ☰ et le menu ••• de la liste).
enum GameMediaSettings {
    static let listImageKey = "retrova.media.listImage"
    static let videoKey = "retrova.media.video"
    static let videoDelayKey = "retrova.media.videoDelay"
    static let videoSoundKey = "retrova.media.videoSound"
    static let videoLoopKey = "retrova.media.videoLoop"
    static let marqueeKey = "retrova.media.marquee"
    static let summaryKey = "retrova.media.summary"
    static let panelsKey = "retrova.media.panels"

    static let defaultDelay: Double = 3

    /// Images possibles à côté de la liste, dans l'ordre du menu
    static let imageChoices: [(ScrapedMedia.Kind, String)] = [
        (.cover, "Jaquette"), (.screenshot, "Capture d'écran"), (.titleScreen, "Écran titre"),
        (.box3D, "Boîte 3D"), (.mixImage, "Image « mix »"), (.physicalMedia, "Disque ou cartouche"), (.backCover, "Dos de la boîte"),
        (.fanArt, "Fan art")
    ]

    static func label(_ kind: ScrapedMedia.Kind) -> String {
        switch kind {
        case .cover: return "Jaquette"
        case .screenshot: return "Capture d'écran"
        case .logo: return "Logo"
        case .video: return "Vidéo"
        case .titleScreen: return "Écran titre"
        case .backCover: return "Dos de la boîte"
        case .box3D: return "Boîte 3D"
        case .mixImage: return "Image « mix »"
        case .physicalMedia: return "Disque ou cartouche"
        case .fanArt: return "Fan art"
        case .manual: return "Manuel"
        }
    }

    static var summary: String {
        let defaults = UserDefaults.standard
        let kind = ScrapedMedia.Kind(rawValue: defaults.string(forKey: listImageKey) ?? "cover") ?? .cover
        let video = defaults.object(forKey: videoKey) as? Bool ?? true
        let delay = defaults.object(forKey: videoDelayKey) as? Double ?? defaultDelay
        return label(kind) + (video ? ", puis vidéo après \(LaunchSettings.seconds(delay))" : ", sans vidéo")
    }

    static func resetToDefaults() {
        for key in [listImageKey, videoKey, videoDelayKey, videoSoundKey, videoLoopKey, marqueeKey, summaryKey, panelsKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// Médias du jeu pour la visionneuse, dans l'ordre d'ES-DE : vidéo, captures, jaquettes, puis le manuel
    @MainActor
    static func viewerItems(for game: Game) -> [(kind: ScrapedMedia.Kind, url: URL)] {
        let store = GameMetadataStore.shared
        guard let meta = store.metadata(for: game) else { return [] }
        let order: [ScrapedMedia.Kind] = [.video, .screenshot, .titleScreen, .cover, .backCover, .box3D, .mixImage,
                                          .physicalMedia, .fanArt, .logo, .manual]
        return order.compactMap { kind in
            guard let url = store.mediaURL(meta.file(kind), console: game.console),
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            return (kind, url)
        }
    }
}

// MARK: - Images

/// Images des médias, décodées hors du fil principal et gardées en mémoire
@MainActor
final class MediaImageCache {
    static let shared = MediaImageCache()
    private let memory = NSCache<NSString, UIImage>()

    init() { memory.countLimit = 60 }

    func image(_ url: URL, maxPixel: CGFloat = 1280) async -> UIImage? {
        let key = ("\(Int(maxPixel))|" + url.path) as NSString
        if let image = memory.object(forKey: key) { return image }
        let image = await Task.detached(priority: .userInitiated) { CoverLoader.decode(url, maxPixel: maxPixel) }.value
        if let image { memory.setObject(image, forKey: key) }
        return image
    }
}

/// Une image de downloaded_media (capture, logo, boîte 3D…)
struct MediaFileImage: View {
    let url: URL
    var maxPixel: CGFloat = 1280
    var cornerRadius: CGFloat = 0
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            } else {
                Color.clear
            }
        }
        .task(id: url) { image = await MediaImageCache.shared.image(url, maxPixel: maxPixel) }
    }
}

// MARK: - Vidéo

/// Lecteur vidéo sans commandes (AVPlayerLayer), en boucle ou une seule fois
/// Un jeu est en cours : les vidéos de la bibliothèque (encore dans la hiérarchie sous l'écran de jeu) se taisent
enum GamePlayback {
    static let changed = Notification.Name("retrova.gamePlaybackChanged")
    static var active = false {
        didSet { if active != oldValue { NotificationCenter.default.post(name: changed, object: nil) } }
    }
}

struct GameVideoView: UIViewRepresentable {
    let url: URL
    var muted: Bool
    var loop: Bool
    var playing: Bool
    /// Remplir le cadre en recadrant (cropSize d'un thème ES-DE) plutôt que tenir dedans
    var fill = false
    var onEnd: () -> Void = {}

    func makeUIView(context: Context) -> VideoPlayerUIView {
        let view = VideoPlayerUIView()
        view.configure(url: url, loop: loop, fill: fill)
        return view
    }

    func updateUIView(_ view: VideoPlayerUIView, context: Context) {
        view.onEnd = onEnd
        view.setMuted(muted || GamePlayback.active)
        if playing && !GamePlayback.active { view.play() } else { view.pause() }
    }

    static func dismantleUIView(_ view: VideoPlayerUIView, coordinator: ()) {
        view.stop()
    }
}

final class VideoPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private let player = AVQueuePlayer()
    private var gameObserver: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Un jeu démarre : on coupe tout de suite le son et l'image de cette vidéo
        gameObserver = NotificationCenter.default.addObserver(forName: GamePlayback.changed, object: nil, queue: .main) { [weak self] _ in
            guard GamePlayback.active else { return }
            self?.player.isMuted = true
            self?.player.pause()
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }
    deinit { if let gameObserver { NotificationCenter.default.removeObserver(gameObserver) } }
    private var looper: AVPlayerLooper?
    private var endObserver: NSObjectProtocol?
    var onEnd: () -> Void = {}

    func configure(url: URL, loop: Bool, fill: Bool = false) {
        backgroundColor = .clear
        let item = AVPlayerItem(url: url)
        if loop {
            looper = AVPlayerLooper(player: player, templateItem: item)
        } else {
            player.insert(item, after: nil)
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item,
                                                                 queue: .main) { [weak self] _ in self?.onEnd() }
        }
        player.preventsDisplaySleepDuringVideoPlayback = false
        playerLayer.player = player
        playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    private var soundReady = false

    func setMuted(_ muted: Bool) {
        player.isMuted = muted
        guard !muted, !soundReady else { return }
        soundReady = true
        // Même session audio que les jeux : le son passe aussi en mode silencieux, comme pendant une partie
        // (avant : catégorie « ambient », muette en mode silencieux, et jamais réglée au premier affichage)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    func play() { if player.timeControlStatus != .playing { player.play() } }
    func pause() { player.pause() }

    func stop() {
        player.pause()
        player.removeAllItems()
        looper = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
    }
}

// MARK: - Image et vidéo du jeu dans la liste

/// Image du jeu choisi (au choix dans les réglages, jaquette à défaut), puis sa vidéo après le délai réglé,
/// en fondu, comme ES-DE. `active` faux (partie lancée, réglages ou menu ouverts) : pas de vidéo.
struct GameMediaView: View {
    let game: Game
    let active: Bool
    var cornerRadius: CGFloat = 6
    /// Image montrée avant la vidéo ; sans valeur : le choix des réglages
    var kind: ScrapedMedia.Kind?
    @ObservedObject private var sheets = GameMetadataStore.shared
    @AppStorage(GameMediaSettings.listImageKey) private var listImage = "cover"
    @AppStorage(GameMediaSettings.videoKey) private var videoOn = true
    @AppStorage(GameMediaSettings.videoDelayKey) private var delay = GameMediaSettings.defaultDelay
    @AppStorage(GameMediaSettings.videoSoundKey) private var sound = true
    @AppStorage(GameMediaSettings.videoLoopKey) private var loop = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var showVideo = false

    var body: some View {
        let meta = sheets.metadata(for: game)
        let kind = self.kind ?? ScrapedMedia.Kind(rawValue: listImage) ?? .cover
        let imageURL = kind == .cover ? nil : sheets.mediaURL(meta?.file(kind), console: game.console)
        let videoURL = videoOn ? sheets.mediaURL(meta?.video, console: game.console) : nil
        let canPlay = active && scenePhase == .active && videoURL != nil
        return ZStack {
            if let imageURL {
                MediaFileImage(url: imageURL, cornerRadius: cornerRadius)
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 8)
            } else {
                BareCover(game: game, cornerRadius: cornerRadius)
            }
            if let videoURL, showVideo, canPlay {
                GameVideoView(url: videoURL, muted: !sound, loop: loop, playing: true) {
                    withAnimation(.easeInOut(duration: 0.4)) { showVideo = false }
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                .transition(.opacity)
                .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(game.key)|\(videoURL?.path ?? "")|\(delay)|\(canPlay)") {
            showVideo = false
            guard canPlay else { return }
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.5)) { showVideo = true }
        }
    }
}

// MARK: - Visionneuse

/// Visionneuse plein écran des médias d'un jeu (vidéo, captures, jaquettes, manuel), comme celle d'ES-DE :
/// ◀ ▶ ou un glissement pour passer d'un média à l'autre, B pour fermer
struct GameMediaViewer: View {
    let game: Game
    @Binding var index: Int
    let close: () -> Void
    @AppStorage(GameMediaSettings.videoSoundKey) private var sound = true

    var body: some View {
        let items = GameMediaSettings.viewerItems(for: game)
        let current = min(index, max(0, items.count - 1))
        return ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if items.isEmpty {
                Text("Aucun média pour ce jeu").font(.system(size: 18, weight: .light)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TabView(selection: $index) {
                    ForEach(Array(items.enumerated()), id: \.offset) { position, item in
                        page(item.kind, item.url, visible: position == current)
                            .tag(position)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
            }
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(game.title).font(.system(size: 17, weight: .regular)).lineLimit(1)
                        if !items.isEmpty {
                            Text("\(GameMediaSettings.label(items[current].kind)) · \(current + 1) / \(items.count)")
                                .font(.system(size: 13, weight: .light)).opacity(0.75)
                        }
                    }
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 28, weight: .light))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fermer")
                }
                .foregroundStyle(.white)
                .padding(.horizontal, DS.Spacing.md)
                .padding(.vertical, DS.Spacing.sm)
                .background(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom))
                Spacer()
                HStack(spacing: DS.Spacing.lg) {
                    Label("Changer", systemImage: "arrow.left.arrow.right.circle.fill")
                    Label("Fermer", systemImage: "b.circle.fill")
                }
                .font(.system(size: 14, weight: .light))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.bottom, DS.Spacing.md)
            }
        }
        .statusBarHidden()
    }

    @ViewBuilder
    private func page(_ kind: ScrapedMedia.Kind, _ url: URL, visible: Bool) -> some View {
        switch kind {
        case .video:
            if visible {
                GameVideoView(url: url, muted: !sound, loop: true, playing: true)
            } else {
                Color.black
            }
        case .manual:
            PDFPageView(url: url)
        default:
            MediaFileImage(url: url, maxPixel: 2048)
                .padding(DS.Spacing.md)
        }
    }
}

/// Manuel du jeu (PDF de ScreenScraper)
struct PDFPageView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .black
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}
