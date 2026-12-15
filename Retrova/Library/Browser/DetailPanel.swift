import SwiftUI

/// Jeu choisi : grande jaquette, informations, bouton Jouer.
/// Paysage : colonne à droite de la liste. Portrait : bandeau au-dessus de la liste.
struct DetailPanel: View {
    let game: Game?
    let console: Console
    let landscape: Bool
    /// Portrait : fiche repliée en barre (pendant que la liste défile)
    var collapsed = false
    let onPlay: (Game) -> Void
    @ObservedObject private var stats = GameStatsStore.shared
    @ObservedObject private var sheets = GameMetadataStore.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Fiche complète du jeu (vidéo, images, description…), ouverte en touchant la fiche
    @State private var showDetails = false

    var body: some View {
        content
            .sheet(isPresented: $showDetails) {
                if let game { GameDetailSheet(game: game, onPlay: onPlay) }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let game {
            let stat = stats.stat(game)
            Group {
                if landscape {
                    VStack(spacing: DS.Spacing.xs) {
                        landscapeMedia(game)
                            .frame(maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
                            .layoutPriority(1)
                        Text(game.title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(DS.Palette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .accessibilityAddTraits(.isHeader)
                        HStack(spacing: DS.Spacing.sm) {
                            Text(landscapeMeta(game, stat: stat))
                                .font(.caption)
                                .foregroundStyle(DS.Palette.textSecondary)
                                .lineLimit(1)
                            if stat.favorite {
                                Image(systemName: "star.fill").foregroundStyle(DS.Palette.favorite).font(.caption)
                                    .accessibilityLabel("Favori")
                            }
                        }
                        HStack(spacing: DS.Spacing.sm) {
                            PrimaryButton(title: playTitle(game), icon: game.console.core?.isExternal == true ? "arrow.up.forward.app" : "play.fill",
                                          compact: true) { onPlay(game) }
                            Button { showDetails = true } label: {
                                Label("Fiche", systemImage: "info.circle")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, DS.Spacing.sm)
                                    .frame(minHeight: DS.Size.touchTarget)
                                    .background(DS.Palette.surfaceRaised, in: Capsule())
                                    .foregroundStyle(DS.Palette.textPrimary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Description, vidéo et images du jeu")
                        }
                    }
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.vertical, DS.Spacing.xs)
                } else {
                    compact(game, stat: stat)
                }
            }
            .id(game.id)
            .transition(.opacity)
        } else {
            VStack(spacing: DS.Spacing.sm - 2) {
                ConsoleEmblem(console: console, height: DS.Size.emblemSmall)
                Text("Choisis un dossier ou un jeu").font(.subheadline).foregroundStyle(DS.Palette.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Portrait compact

    /// Fiche horizontale (hauteur imposée par la vue parente) : jaquette entière à gauche ; à droite le titre, puis la ligne console · taille · format
    /// et le bouton Jouer. Repliée (liste en défilement) : mini-jaquette, titre sur une ligne, Jouer.
    private func compact(_ game: Game, stat: GameStat) -> some View {
        let coverHeight = collapsed ? DS.Size.detailCoverCollapsedHeight : DS.Size.detailCoverHeight
        let large = typeSize.isAccessibilitySize
        return HStack(alignment: .center, spacing: DS.Spacing.sm) {
            // La jaquette garde ses proportions (boîte PlayStation large, cartouche haute…) : jamais rognée ni étirée
            FittedCover(game: game, radius: collapsed ? DS.Radius.small - 3 : DS.Radius.small, size: .medium)
                .frame(maxWidth: coverHeight * 1.3, maxHeight: coverHeight)
                .contentShape(Rectangle())
                .onTapGesture { showDetails = true }
            if collapsed {
                Text(game.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(DS.Palette.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                compactPlayButton(game)
            } else {
                VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                    Text(game.title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(DS.Palette.textPrimary)
                        .lineLimit(large ? 3 : 2)
                        .minimumScaleFactor(large ? 0.7 : 0.85)
                        .multilineTextAlignment(.leading)
                        .accessibilityAddTraits(.isHeader)
                        .contentShape(Rectangle())
                        .onTapGesture { showDetails = true }
                        .accessibilityHint("Touche deux fois pour la fiche complète")
                    if large {
                        metaLine(game, stat: stat)
                        compactPlayButton(game)
                    } else {
                        HStack(spacing: DS.Spacing.xs) {
                            metaLine(game, stat: stat)
                            Spacer(minLength: 0)
                            compactPlayButton(game)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.xs)
    }

    /// Console · taille · format, puis nuage iCloud et étoile des favoris
    private func metaLine(_ game: Game, stat: GameStat) -> some View {
        var parts = [game.console.shortName]
        if game.size > 0 { parts.append(ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file)) }
        parts.append(game.format)
        return HStack(spacing: DS.Spacing.xxs) {
            Text(parts.joined(separator: " · ")).lineLimit(1).minimumScaleFactor(0.75)
            if game.inCloud { Image(systemName: "icloud").accessibilityLabel("iCloud") }
            if stat.favorite {
                Image(systemName: "star.fill").foregroundStyle(DS.Palette.favorite).accessibilityLabel("Favori")
            }
        }
        .font(.caption)
        .foregroundStyle(DS.Palette.textSecondary)
    }

    private func compactPlayButton(_ game: Game) -> some View {
        let external = game.console.core?.isExternal == true
        let icon = external ? "arrow.up.forward.app" : (game.inCloud ? "icloud.and.arrow.down" : "play.fill")
        return PrimaryButton(title: "Jouer", icon: icon, compact: true) { onPlay(game) }
            .fixedSize()
            .accessibilityLabel(playTitle(game))
    }

    /// Paysage : la plus grande place va aux médias, comme dans ES-DE — capture (puis vidéo après le délai réglé) en grand,
    /// jaquette ou boîte à côté. Sans capture ni vidéo : l'image choisie dans les réglages.
    @ViewBuilder
    private func landscapeMedia(_ game: Game) -> some View {
        let meta = sheets.metadata(for: game)
        let hasShot = sheets.mediaURL(meta?.screenshot, console: game.console) != nil
        let hasVideo = sheets.mediaURL(meta?.video, console: game.console) != nil
        if hasShot || hasVideo {
            HStack(spacing: DS.Spacing.sm) {
                GameMediaView(game: game, active: !showDetails, cornerRadius: DS.Radius.medium, kind: hasShot ? .screenshot : nil)
                    .frame(maxWidth: .infinity)
                    .layoutPriority(1)
                VStack {
                    if let box = sheets.mediaURL(meta?.box3D, console: game.console) {
                        MediaFileImage(url: box, cornerRadius: DS.Radius.small)
                    } else {
                        FittedCover(game: game, radius: DS.Radius.small)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(maxHeight: .infinity)
                .aspectRatio(0.62, contentMode: .fit)
            }
        } else {
            GameMediaView(game: game, active: !showDetails, cornerRadius: DS.Radius.medium)
        }
    }

    private func landscapeMeta(_ game: Game, stat: GameStat) -> String {
        var parts: [String] = []
        if game.size > 0 { parts.append(ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file)) }
        parts.append(game.format)
        if game.inCloud { parts.append("iCloud") }
        if stat.lastPlayed != nil, stat.playSeconds >= 60 { parts.append("Joué \(GameStatsStore.format(stat.playSeconds))") }
        return parts.joined(separator: " · ")
    }

    private func playTitle(_ game: Game) -> String {
        let external = game.console.core?.isExternal == true
        return external ? "Jouer dans ARMSX2" : (game.inCloud ? "Télécharger et jouer" : "Jouer")
    }

    @ViewBuilder
    private func info(_ game: Game, stat: GameStat) -> some View {
        Text(game.title)
            .font(.title3.weight(.bold))
            .foregroundStyle(DS.Palette.textPrimary)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .accessibilityAddTraits(.isHeader)
        VStack(alignment: landscape ? .center : .leading, spacing: DS.Spacing.xxs) {
            HStack(spacing: DS.Spacing.xs) {
                if game.size > 0 { Text(ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file)).font(.caption) }
                Text(game.format).font(.caption.weight(.semibold)).opacity(0.8)
                if game.inCloud { Label("iCloud", systemImage: "icloud").font(.caption) }
                if stat.favorite {
                    Image(systemName: "star.fill").foregroundStyle(DS.Palette.favorite).font(.caption)
                        .accessibilityLabel("Favori")
                }
            }
            if stat.lastPlayed != nil {
                Text("Joué \(GameStatsStore.format(stat.playSeconds))").font(.caption)
            }
        }
        .foregroundStyle(DS.Palette.textSecondary)
    }

    private func playButton(_ game: Game) -> some View {
        let external = game.console.core?.isExternal == true
        let title = playTitle(game)
        return PrimaryButton(title: title, icon: external ? "arrow.up.forward.app" : "play.fill") { onPlay(game) }
    }
}

/// Jaquette de la fiche : l'image entière, à ses proportions, avec un coin arrondi et une lueur aux couleurs de la console.
/// Sans jaquette, la plaque de la console ; pendant le chargement, une plaque neutre (la jaquette vient du cache, c'est bref).
struct FittedCover: View {
    let game: Game
    var radius: CGFloat = DS.Radius.medium
    var size: CoverLoader.Size = .large
    @State private var image: UIImage?
    @State private var loaded = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: radius))
            } else if loaded {
                Color.clear.aspectRatio(DS.Size.coverAspect, contentMode: .fit)
                    .overlay { CoverArtwork(game: game, cornerRadius: radius, size: .medium) }
            } else {
                Color.clear.aspectRatio(DS.Size.coverAspect, contentMode: .fit)
                    .overlay { RoundedRectangle(cornerRadius: radius).fill(DS.Palette.surface) }
            }
        }
        .shadow(color: game.console.primaryColor.opacity(DS.Elevation.glowOpacity),
                radius: DS.Elevation.glowRadius, y: DS.Elevation.glowOffset)
        .accessibilityHidden(true)
        .task(id: game.key) {
            image = await CoverLoader.shared.cover(for: game, size: size)
            loaded = true
        }
    }
}
