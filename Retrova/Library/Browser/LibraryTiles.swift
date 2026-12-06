import SwiftUI

// Tuiles (grille) et lignes (liste) de la bibliothèque. Jeux et dossiers partagent la même
// structure (`TileShell`, `RowShell`) : une seule mise en page, un seul style de focus.

// MARK: - Grille

/// Cadre commun d'une tuile : visuel aux proportions d'une jaquette, puis titre sur deux lignes
private struct TileShell<Visual: View, Badges: View>: View {
    let title: String
    @ViewBuilder let visual: Visual
    @ViewBuilder let badges: Badges

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs - 2) {
            Color.clear
                .aspectRatio(DS.Size.coverAspect, contentMode: .fit)
                .overlay { visual }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: DS.Spacing.xxs) { badges }.padding(DS.Spacing.xs - 2)
                }
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
                .foregroundStyle(DS.Palette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

struct GameTile: View {
    let game: Game
    var stat = GameStat()
    var showConsole = false
    /// Mode sélection : nil = hors sélection, sinon coché ou non
    var checked: Bool?

    var body: some View {
        TileShell(title: game.title) {
            CoverArtwork(game: game, size: .medium)
        } badges: {
            if showConsole { CoverBadge(text: game.console.shortName) }
            if !game.missingTracks.isEmpty { CoverBadge(text: "PISTES", background: DS.Palette.warning) }
            if game.inCloud { CoverBadge(icon: "icloud") }
            if stat.favorite { CoverBadge(icon: "star.fill", tint: DS.Palette.favorite) }
        }
        .overlay(alignment: .topTrailing) {
            if let checked { SelectionMark(checked: checked).padding(DS.Spacing.xs - 2) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(GameAccessibility.label(game, stat: stat))
        .accessibilityAddTraits(checked == true ? .isSelected : [])
    }
}

struct FolderTile: View {
    let node: FolderNode
    let console: Console

    var body: some View {
        TileShell(title: node.displayName) {
            RoundedRectangle(cornerRadius: DS.Radius.medium)
                .fill(console.gradient.opacity(DS.Effect.folderTintOpacity))
                .overlay {
                    VStack(spacing: DS.Spacing.xs - 2) {
                        Image(systemName: "folder.fill").font(.largeTitle).foregroundStyle(.white.opacity(0.9))
                        Text(GameAccessibility.count(node.gameCount)).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                    }
                }
        } badges: {
            EmptyView()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Dossier \(node.displayName), \(GameAccessibility.count(node.gameCount))")
    }
}

// MARK: - Liste

/// Cadre commun d'une ligne : vignette, titre, détails, accessoire à droite, et style de focus
private struct RowShell<Thumbnail: View, Details: View, Accessory: View>: View {
    let title: String
    let focused: Bool
    @ViewBuilder let thumbnail: Thumbnail
    @ViewBuilder let details: Details
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            thumbnail
                .frame(width: DS.Size.rowThumbnail, height: DS.Size.rowThumbnail)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.small))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(focused ? .bold : .medium))
                    .foregroundStyle(DS.Palette.textPrimary)
                    .lineLimit(1)
                HStack(spacing: DS.Spacing.xs - 2) { details }
                    .font(.caption2)
                    .foregroundStyle(DS.Palette.textSecondary)
            }
            Spacer(minLength: 0)
            accessory
        }
        .padding(.horizontal, DS.Spacing.sm - 2)
        .padding(.vertical, DS.Spacing.xs - 1)
        .focusHighlight(focused)
        .contentShape(Rectangle())
    }
}

struct GameRow: View {
    let game: Game
    var stat = GameStat()
    var focused = false
    /// Mode sélection : nil = hors sélection, sinon coché ou non
    var checked: Bool?
    @State private var cover: UIImage?

    var body: some View {
        RowShell(title: game.title, focused: focused) {
            ZStack {
                game.console.gradient
                if let cover {
                    Image(uiImage: cover).resizable().scaledToFill()
                } else {
                    Image(systemName: game.console.symbol).font(.caption).foregroundStyle(.white.opacity(0.3))
                }
            }
        } details: {
            Text(game.format).fontWeight(.bold)
            if game.inCloud { Image(systemName: "icloud") }
            if stat.playSeconds > 0 { Text(GameStatsStore.format(stat.playSeconds)) }
        } accessory: {
            if stat.favorite { Image(systemName: "star.fill").font(.caption).foregroundStyle(DS.Palette.favorite) }
            if let checked {
                SelectionMark(checked: checked)
            } else if focused {
                Image(systemName: "play.circle.fill").font(.title3).foregroundStyle(DS.Palette.accent)
            }
        }
        .task(id: game.key) { cover = await CoverLoader.shared.cover(for: game, size: .small) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(GameAccessibility.label(game, stat: stat))
        .accessibilityHint(checked != nil ? "Touche deux fois pour cocher ou décocher"
                           : (focused ? "Touche deux fois pour jouer" : "Touche deux fois pour choisir"))
        .accessibilityAddTraits((focused || checked == true) ? [.isButton, .isSelected] : .isButton)
    }
}

struct FolderRow: View {
    let node: FolderNode
    let console: Console
    var focused = false

    var body: some View {
        RowShell(title: node.displayName, focused: focused) {
            Image(systemName: "folder.fill")
                .font(.title3)
                .foregroundStyle(console.gradient)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DS.Palette.surface)
        } details: {
            Text(GameAccessibility.count(node.gameCount))
        } accessory: {
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(DS.Palette.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Dossier \(node.displayName), \(GameAccessibility.count(node.gameCount))")
        .accessibilityHint("Touche deux fois pour ouvrir")
        .accessibilityAddTraits(focused ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Sélection

/// Case à cocher ronde du mode sélection
struct SelectionMark: View {
    let checked: Bool

    var body: some View {
        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(checked ? DS.Palette.accent : DS.Palette.textSecondary)
            .background(Circle().fill(DS.Palette.scrim).padding(2))
            .accessibilityHidden(true)
    }
}

// MARK: - Focus

extension View {
    /// Style unique de l'élément ciblé (manette ou toucher) dans toutes les listes et grilles
    @ViewBuilder
    func focusHighlight(_ focused: Bool, cornerRadius: CGFloat = DS.Radius.medium - 2) -> some View {
        if DS.Theme.isLinear {
            // Linear : ligne choisie éclaircie, fin trait blanc à gauche (comme la liste des jeux)
            self
                .background(focused ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 3))
                .overlay(alignment: .leading) {
                    Rectangle().fill(focused ? DS.Palette.accent : .clear).frame(width: 3).padding(.vertical, 4)
                }
        } else {
            self
                .background(focused ? DS.Palette.accent.opacity(DS.Focus.fillOpacity) : .clear,
                            in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(focused ? DS.Palette.accent : .clear, lineWidth: DS.Focus.strokeWidth))
        }
    }
}

// MARK: - Textes VoiceOver

enum GameAccessibility {
    static func count(_ n: Int) -> String { "\(n) jeu\(n > 1 ? "x" : "")" }

    static func label(_ game: Game, stat: GameStat) -> String {
        var parts = [game.title, game.console.name, game.format]
        if game.inCloud { parts.append("dans iCloud") }
        if stat.favorite { parts.append("favori") }
        if !game.missingTracks.isEmpty { parts.append("pistes manquantes") }
        return parts.joined(separator: ", ")
    }
}
