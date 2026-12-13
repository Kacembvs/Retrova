import SwiftUI

// Tuiles (grille) et lignes (liste) de la bibliothèque. Jeux et dossiers partagent la même
// structure (`TileShell`, `RowShell`) : une seule mise en page, un seul style de focus.

// MARK: - Grille

/// Cadre commun d'une tuile : visuel aux proportions d'une jaquette, puis titre sur deux lignes
private struct TileShell<Visual: View, Badges: View>: View {
    let title: String
    /// Proportion (largeur / hauteur) du visuel : celle des jaquettes de la console, pour que rien ne soit rogné
    var aspect: CGFloat = DS.Size.coverAspect
    /// Lignes réservées au titre (2 par défaut, comme sur l'accueil ; 1 dans la grille de la bibliothèque)
    var titleLines = 2
    @ViewBuilder let visual: Visual
    @ViewBuilder let badges: Badges

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs - 2) {
            Color.clear
                .aspectRatio(aspect, contentMode: .fit)
                .overlay { visual }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: DS.Spacing.xxs) { badges }.padding(DS.Spacing.xs - 2)
                }
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(titleLines, reservesSpace: true)
                .minimumScaleFactor(titleLines == 1 ? 0.85 : 1)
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
    /// Proportion des jaquettes de la console (voir `CoverAspect`)
    var aspect: CGFloat = DS.Size.coverAspect
    var titleLines = 2
    /// Mode sélection : nil = hors sélection, sinon coché ou non
    var checked: Bool?

    var body: some View {
        TileShell(title: game.title, aspect: aspect, titleLines: titleLines) {
            CoverArtwork(game: game, size: .medium) { CoverAspect.note($0, for: game.console) }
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
    var aspect: CGFloat = DS.Size.coverAspect
    var titleLines = 2

    var body: some View {
        TileShell(title: node.displayName, aspect: aspect, titleLines: titleLines) {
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
    /// La vignette suit la taille du texte (Dynamic Type) ; les titres s'étendent sur plus de lignes aux grandes tailles
    @ScaledMetric(relativeTo: .subheadline) private var thumbWidth = DS.Size.rowThumbnailWidth
    @ScaledMetric(relativeTo: .subheadline) private var thumbHeight = DS.Size.rowThumbnailHeight
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            thumbnail
                .frame(width: thumbWidth, height: thumbHeight)
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.small - 2))
                .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DS.Palette.textPrimary)
                    .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: DS.Spacing.xs - 2) { details }
                    .font(.caption)
                    .foregroundStyle(DS.Palette.textSecondary.opacity(0.85))
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            }
            Spacer(minLength: 0)
            accessory
        }
        .padding(.horizontal, DS.Spacing.xs + 2)
        .padding(.vertical, DS.Spacing.xs - 2)
        .frame(minHeight: thumbHeight + DS.Spacing.md)
        .rowCard(focused, separatorInset: DS.Spacing.xs + 2 + thumbWidth + DS.Spacing.sm)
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

    /// Ligne discrète sous le titre : temps de jeu, taille, format (le format n'est plus mis en avant)
    private var subtitle: String {
        var parts: [String] = []
        if stat.playSeconds >= 60 { parts.append(GameStatsStore.format(stat.playSeconds)) }
        if game.size > 0 { parts.append(ByteCountFormatter.string(fromByteCount: game.size, countStyle: .file)) }
        parts.append(game.format)
        return parts.joined(separator: " · ")
    }

    var body: some View {
        RowShell(title: game.title, focused: focused) {
            // La jaquette entière dans le cadre, sur une copie floue d'elle-même : rien n'est rogné
            ZStack {
                game.console.gradient
                if let cover {
                    Color.clear.overlay {
                        Image(uiImage: cover).resizable().scaledToFill().blur(radius: 8).opacity(0.55)
                    }
                    .clipped()
                    Image(uiImage: cover).resizable().scaledToFit()
                } else {
                    ConsoleArtIcon(console: game.console, size: 28, opacity: 0.9)
                }
            }
        } details: {
            Text(subtitle)
            if game.inCloud { Image(systemName: "icloud") }
        } accessory: {
            if stat.favorite { Image(systemName: "star.fill").font(.caption).foregroundStyle(DS.Palette.favorite) }
            if let checked {
                SelectionMark(checked: checked)
            } else if focused {
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(DS.Palette.accent)
            }
        }
        .task(id: game.key) { cover = await CoverLoader.shared.cover(for: game, size: .row) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(GameAccessibility.label(game, stat: stat))
        .accessibilityHint(checked != nil ? "Touche deux fois pour cocher ou décocher"
                           : (focused ? "Touche deux fois pour jouer" : "Touche deux fois pour choisir"))
        .accessibilityAddTraits((focused || checked == true) ? [.isButton, .isSelected] : .isButton)
    }
}

/// Lettre de section de la liste (A, B, C… ; « # » pour un titre qui ne commence pas par une lettre) : un repère discret, suivi d'un filet
struct LetterHeader: View {
    let letter: String

    var body: some View {
        HStack(spacing: DS.Spacing.xs) {
            Text(letter)
                .font(.caption2.weight(.heavy))
                .foregroundStyle(DS.Palette.accent)
            Rectangle().fill(DS.Palette.stroke).frame(height: 0.5)
        }
        .padding(.horizontal, DS.Spacing.sm)
        .padding(.top, DS.Spacing.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(letter)
        .accessibilityAddTraits(.isHeader)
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
                .background(DS.Palette.surfaceRaised.opacity(0.6))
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
    /// Ligne de la bibliothèque : au repos, fond transparent et filet discret entre les lignes ; ciblée (toucher ou manette),
    /// elle devient une carte à l'accent en dégradé, avec un contour net et une lueur légère.
    @ViewBuilder
    func rowCard(_ focused: Bool, separatorInset: CGFloat = 0) -> some View {
        if DS.Theme.isLinear {
            focusHighlight(focused)
        } else {
            let shape = RoundedRectangle(cornerRadius: DS.Radius.medium)
            self
                .background(
                    shape.fill(LinearGradient(colors: [DS.Palette.accent.opacity(focused ? 0.30 : 0), DS.Palette.accent.opacity(focused ? 0.08 : 0)],
                                              startPoint: .leading, endPoint: .trailing))
                )
                .overlay(shape.strokeBorder(DS.Palette.accent.opacity(focused ? 0.9 : 0), lineWidth: 1.5))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.white.opacity(focused ? 0 : 0.07)).frame(height: 0.5)
                        .padding(.leading, separatorInset)
                }
                .shadow(color: focused ? DS.Palette.accent.opacity(0.28) : .clear, radius: 10, y: 3)
        }
    }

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
