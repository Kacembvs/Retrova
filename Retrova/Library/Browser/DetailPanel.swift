import SwiftUI

/// Jeu choisi : grande jaquette, informations, bouton Jouer.
/// Paysage : colonne à droite de la liste. Portrait : bandeau au-dessus de la liste.
struct DetailPanel: View {
    let game: Game?
    let console: Console
    let landscape: Bool
    let onPlay: (Game) -> Void
    @ObservedObject private var stats = GameStatsStore.shared

    var body: some View {
        if let game {
            let stat = stats.stat(game)
            Group {
                if landscape {
                    VStack(spacing: DS.Spacing.md - 2) {
                        FittedCover(game: game, radius: DS.Radius.large)
                            .frame(maxHeight: .infinity)
                        VStack(spacing: DS.Spacing.xs - 2) { info(game, stat: stat) }
                            .multilineTextAlignment(.center)
                        playButton(game)
                    }
                    .padding(DS.Spacing.lg)
                } else {
                    GeometryReader { geo in
                        HStack(alignment: .center, spacing: DS.Spacing.md) {
                            // La jaquette garde ses proportions : une boîte de PlayStation (avec sa tranche) ou une cartouche
                            // large n'est plus posée dans un cadre vide ; elle prend au plus près de la moitié de la largeur
                            FittedCover(game: game, radius: DS.Radius.medium)
                                .frame(maxWidth: geo.size.width * 0.46)
                            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                                info(game, stat: stat)
                                playButton(game)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, DS.Spacing.md)
                        .padding(.vertical, DS.Spacing.sm)
                        .frame(width: geo.size.width, height: geo.size.height)
                    }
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

    @ViewBuilder
    private func info(_ game: Game, stat: GameStat) -> some View {
        Text(game.title)
            .font(landscape ? .title2.weight(.bold) : .title3.weight(.bold))
            .foregroundStyle(DS.Palette.textPrimary)
            .lineLimit(3)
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
        let title = external ? "Jouer dans ARMSX2" : (game.inCloud ? "Télécharger et jouer" : "Jouer")
        return PrimaryButton(title: title, icon: external ? "arrow.up.forward.app" : "play.fill") { onPlay(game) }
    }
}

/// Jaquette de la fiche : l'image entière, à ses proportions, avec un coin arrondi et une lueur aux couleurs de la console.
/// Sans jaquette, la plaque de la console ; pendant le chargement, une plaque neutre (la jaquette vient du cache, c'est bref).
struct FittedCover: View {
    let game: Game
    var radius: CGFloat = DS.Radius.medium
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
            image = await CoverLoader.shared.cover(for: game, size: .large)
            loaded = true
        }
    }
}
