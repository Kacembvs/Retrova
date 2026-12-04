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
                        cover(game, radius: DS.Radius.large)
                            .frame(maxHeight: .infinity)
                        VStack(spacing: DS.Spacing.xs - 2) { info(game, stat: stat) }
                            .multilineTextAlignment(.center)
                        playButton(game)
                    }
                    .padding(DS.Spacing.lg)
                } else {
                    HStack(alignment: .center, spacing: DS.Spacing.md) {
                        cover(game, radius: DS.Radius.medium)
                        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                            info(game, stat: stat)
                            playButton(game)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.vertical, DS.Spacing.sm)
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

    private func cover(_ game: Game, radius: CGFloat) -> some View {
        Color.clear
            .aspectRatio(DS.Size.coverAspect, contentMode: .fit)
            .overlay { CoverArtwork(game: game, cornerRadius: radius) }
            .shadow(color: game.console.primaryColor.opacity(DS.Elevation.glowOpacity),
                    radius: DS.Elevation.glowRadius, y: DS.Elevation.glowOffset)
    }

    @ViewBuilder
    private func info(_ game: Game, stat: GameStat) -> some View {
        Text(game.title)
            .font(landscape ? .title2.weight(.bold) : .headline)
            .foregroundStyle(DS.Palette.textPrimary)
            .lineLimit(3)
            .accessibilityAddTraits(.isHeader)
        VStack(alignment: landscape ? .center : .leading, spacing: DS.Spacing.xxs) {
            HStack(spacing: DS.Spacing.xs) {
                Text(game.format).font(.caption.weight(.bold))
                if game.size > 0 { Text(ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file)).font(.caption) }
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
