import SwiftUI

/// Fiche complète d'un jeu, comme celle d'ES-DE : vidéo, jaquette, boîte, image « mix », captures (à faire défiler),
/// description, informations et bouton Jouer. S'ouvre en touchant la fiche du jeu dans la bibliothèque.
struct GameDetailSheet: View {
    let game: Game
    let onPlay: (Game) -> Void
    @ObservedObject private var sheets = GameMetadataStore.shared
    @ObservedObject private var stats = GameStatsStore.shared
    @AppStorage(GameMediaSettings.videoSoundKey) private var sound = true
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    /// Médias à montrer : tout sauf le manuel (PDF) et le logo ; la vidéo d'abord
    private var items: [(kind: ScrapedMedia.Kind, url: URL)] {
        GameMediaSettings.viewerItems(for: game).filter { $0.kind != .manual && $0.kind != .logo }
    }

    var body: some View {
        let meta = sheets.metadata(for: game)
        let shown = items
        return ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                gallery(shown)
                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    Text(game.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(DS.Palette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(DS.Palette.textSecondary)
                }
                PrimaryButton(title: playTitle, icon: "play.fill") {
                    dismiss()
                    onPlay(game)
                }
                description(meta)
                facts(meta)
            }
            .padding(DS.Spacing.md)
        }
        .background(ConsoleBackdrop(console: game.console).ignoresSafeArea())
        .presentationDragIndicator(.visible)
    }

    private var playTitle: String {
        game.console.core?.isExternal == true ? "Jouer dans ARMSX2" : (game.inCloud ? "Télécharger et jouer" : "Jouer")
    }

    /// « PlayStation · 356,4 Mo · PBP », plus iCloud et le temps de jeu s'il dépasse une minute
    private var subtitle: String {
        var parts = [game.console.displayName]
        if game.size > 0 { parts.append(ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file)) }
        parts.append(game.format)
        if game.inCloud { parts.append("iCloud") }
        let stat = stats.stat(game)
        if stat.playSeconds >= 60 { parts.append("Joué \(GameStatsStore.format(stat.playSeconds))") }
        return parts.joined(separator: " · ")
    }

    // MARK: Médias

    @ViewBuilder
    private func gallery(_ shown: [(kind: ScrapedMedia.Kind, url: URL)]) -> some View {
        if shown.isEmpty {
            FittedCover(game: game, radius: DS.Radius.medium)
                .frame(maxWidth: .infinity)
                .frame(height: 220)
        } else {
            VStack(spacing: DS.Spacing.xs) {
                TabView(selection: $page) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { position, item in
                        Group {
                            if item.kind == .video {
                                GameVideoView(url: item.url, muted: !sound, loop: true, playing: position == page)
                                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.medium))
                            } else {
                                MediaFileImage(url: item.url, maxPixel: 1600, cornerRadius: DS.Radius.medium)
                            }
                        }
                        .padding(.horizontal, DS.Spacing.xxs)
                        .tag(position)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 230)
                HStack(spacing: DS.Spacing.xs) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { position, item in
                        Button { withAnimation(DS.Motion.navigate) { page = position } } label: {
                            Text(GameMediaSettings.label(item.kind))
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, DS.Spacing.xs)
                                .frame(minHeight: DS.Size.touchTarget - DS.Spacing.sm)
                                .background(position == page ? DS.Palette.accent : DS.Palette.surfaceRaised, in: Capsule())
                                .foregroundStyle(position == page ? DS.Palette.onAccent : DS.Palette.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(GameMediaSettings.label(item.kind))
                        .accessibilityAddTraits(position == page ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: Texte

    @ViewBuilder
    private func description(_ meta: GameMetadata?) -> some View {
        if let summary = meta?.summary, !summary.isEmpty {
            VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                Text("Description").font(.headline).foregroundStyle(DS.Palette.textPrimary)
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(DS.Palette.textPrimary.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                if let source = meta?.summarySource {
                    Text("Source : \(source)").font(.caption2).foregroundStyle(DS.Palette.textSecondary)
                }
            }
        } else {
            Text("Pas encore de description pour ce jeu. Lance le scraper (Réglages › Scraper) pour récupérer la description, les images et la vidéo.")
                .font(.footnote)
                .foregroundStyle(DS.Palette.textSecondary)
        }
    }

    @ViewBuilder
    private func facts(_ meta: GameMetadata?) -> some View {
        let rows = factRows(meta)
        if !rows.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.0).font(.subheadline).foregroundStyle(DS.Palette.textSecondary)
                        Spacer(minLength: DS.Spacing.sm)
                        Text(row.1).font(.subheadline.weight(.semibold)).foregroundStyle(DS.Palette.textPrimary)
                            .multilineTextAlignment(.trailing)
                    }
                    .padding(.vertical, DS.Spacing.xs)
                    if index < rows.count - 1 { Divider().overlay(DS.Palette.stroke) }
                }
            }
            .padding(.horizontal, DS.Spacing.sm)
            .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.medium))
        }
    }

    private func factRows(_ meta: GameMetadata?) -> [(String, String)] {
        guard let meta else { return [] }
        var rows: [(String, String)] = []
        if let year = meta.releaseDate.flatMap({ String($0.prefix(4)) }), year.count == 4, Int(year) != nil {
            rows.append(("Sortie", year))
        }
        if let genre = meta.genre, !genre.isEmpty { rows.append(("Genre", genre)) }
        if let players = meta.players, !players.isEmpty { rows.append(("Joueurs", players)) }
        if let developer = meta.developer, !developer.isEmpty { rows.append(("Développeur", developer)) }
        if let publisher = meta.publisher, !publisher.isEmpty, publisher != meta.developer { rows.append(("Éditeur", publisher)) }
        if let rating = meta.ratingDisplay, (meta.rating ?? 0) > 0 { rows.append(("Note", rating)) }
        return rows
    }
}
