import SwiftUI

// Composants réutilisables de Rétrova. Une vue d'écran assemble ces briques, elle ne les recopie pas.

// MARK: - Bouton rond

/// Bouton rond translucide (retour, recherche, réglages…). Le libellé sert à VoiceOver.
struct RoundIconButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(DS.Palette.textPrimary)
                .frame(width: DS.Size.touchTarget, height: DS.Size.touchTarget)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Même apparence que `RoundIconButton`, pour ouvrir un menu
struct RoundMenuLabel: View {
    let icon: String

    var body: some View {
        Image(systemName: icon)
            .font(.headline.weight(.bold))
            .foregroundStyle(DS.Palette.textPrimary)
            .frame(width: DS.Size.touchTarget, height: DS.Size.touchTarget)
            .background(.ultraThinMaterial, in: Circle())
    }
}

// MARK: - Pastilles

/// Pastille d'état (BIOS, JIT, moteur…). Avec une action, elle devient un bouton.
struct StatusChip: View {
    enum Tone { case neutral, success, warning }

    let title: String
    var icon: String?
    var tone: Tone = .neutral
    var action: (() -> Void)?

    private var color: Color {
        switch tone {
        case .neutral: return DS.Palette.textSecondary
        case .success: return DS.Palette.success
        case .warning: return DS.Palette.warning
        }
    }

    var body: some View {
        if let action {
            Button(action: action) { content }.buttonStyle(.plain)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: DS.Spacing.xxs) {
            if let icon { Image(systemName: icon) }
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .padding(.horizontal, DS.Spacing.sm)
        .padding(.vertical, DS.Spacing.xxs + 1)
        .background(tone == .neutral ? DS.Palette.surface : color.opacity(DS.Focus.fillOpacity), in: Capsule())
        .foregroundStyle(color)
    }
}

/// Badge posé sur une jaquette (console, iCloud, favori)
struct CoverBadge: View {
    var text: String?
    var icon: String?
    var tint: Color = DS.Palette.textPrimary
    var background: Color = DS.Palette.scrim

    var body: some View {
        Group {
            if let text {
                Text(text).font(.caption2.weight(.bold))
                    .padding(.horizontal, DS.Spacing.xs - 2).padding(.vertical, 2)
                    .background(background, in: Capsule())
            } else if let icon {
                Image(systemName: icon).font(.caption2.weight(.bold))
                    .padding(DS.Spacing.xxs)
                    .background(background, in: Circle())
            }
        }
        .foregroundStyle(tint)
    }
}

// MARK: - Jaquette

/// Jaquette entière (jamais rognée ni débordante), posée sur un fond flou de la même image.
/// Le fond flou est en overlay d'un Color.clear : il ne peut pas agrandir la mise en page.
struct CoverArtwork: View {
    let game: Game
    var cornerRadius: CGFloat = DS.Radius.medium
    var size: CoverLoader.Size = .large
    /// Appelé avec les dimensions de la jaquette une fois chargée (mesure des proportions d'une console)
    var onLoad: ((CGSize) -> Void)?
    @State private var cover: UIImage?

    var body: some View {
        game.console.gradient
            .overlay {
                if let cover {
                    Color.clear
                        .overlay { Image(uiImage: cover).resizable().scaledToFill()
                            .blur(radius: DS.Effect.coverBlur).opacity(DS.Effect.coverBlurOpacity) }
                        .clipped()
                    Image(uiImage: cover).resizable().scaledToFit()
                } else {
                    VStack(spacing: DS.Spacing.xs) {
                        ConsoleArtIcon(console: game.console, size: 56, opacity: 0.9)
                        Text(game.title).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                            .foregroundStyle(.white.opacity(0.75)).padding(.horizontal, DS.Spacing.xs).lineLimit(3)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .accessibilityHidden(true)
            .task(id: game.key) {
                cover = await CoverLoader.shared.cover(for: game, size: size)
                if let cover { onLoad?(cover.size) }
            }
    }
}

// MARK: - Barre d'aide manette

/// Rappel des boutons utiles en bas de l'écran, affiché seulement quand une manette est connectée
struct ControllerHintBar: View {
    struct Hint: Identifiable {
        let button: String
        let label: String
        var id: String { button + label }
    }

    let hints: [Hint]

    var body: some View {
        HStack(spacing: DS.Spacing.md) {
            ForEach(hints) { hint in
                HStack(spacing: DS.Spacing.xxs + 2) {
                    Text(hint.button)
                        .font(.caption2.weight(.heavy))
                        .frame(minWidth: DS.Size.hintKey, minHeight: DS.Size.hintKey)
                        .padding(.horizontal, hint.button.count > 1 ? DS.Spacing.xxs : 0)
                        .background(DS.Palette.surfaceRaised, in: Capsule())
                    Text(hint.label).font(.caption.weight(.semibold))
                }
            }
        }
        .foregroundStyle(DS.Palette.textSecondary)
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.xs)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityHidden(true)
    }
}

// MARK: - Fond

/// Fond d'écran aux couleurs de la console
struct ConsoleBackdrop: View {
    let console: Console?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            DS.Palette.background
            if let console {
                RadialGradient(colors: [console.colors[0].opacity(DS.Effect.backdropPrimaryOpacity), .clear],
                               center: .topLeading, startRadius: 0, endRadius: DS.Effect.backdropRadius)
                RadialGradient(colors: [console.colors[1].opacity(DS.Effect.backdropSecondaryOpacity), .clear],
                               center: .bottomTrailing, startRadius: 0, endRadius: DS.Effect.backdropRadius)
            }
        }
        .ignoresSafeArea()
        .animation(DS.Motion.resolve(DS.Motion.backdrop, reduceMotion: reduceMotion), value: console)
    }
}

// MARK: - Carte de message

/// Carte centrée pour un écran vide (bienvenue, console sans jeu)
struct MessageCard<Icon: View, Actions: View>: View {
    let title: String
    let message: String
    @ViewBuilder let icon: Icon
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: DS.Spacing.md) {
            icon
            Text(title).font(.title3.weight(.bold)).multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(DS.Palette.textSecondary)
            actions
        }
        .padding(DS.Spacing.xxl - 4)
        .frame(maxWidth: DS.Size.messageCardMaxWidth)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.large))
        .padding(.horizontal, DS.Spacing.lg)
        .frame(maxWidth: .infinity)
    }
}

/// Bouton principal (orange, en capsule)
struct PrimaryButton: View {
    let title: String
    let icon: String
    /// Version basse (fiche compacte) : texte plus petit, la hauteur reste celle d'une cible tactile (44 pt)
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(compact ? .subheadline.weight(.bold) : .headline)
                .padding(.horizontal, compact ? DS.Spacing.lg : DS.Spacing.xl - 2)
                .padding(.vertical, compact ? 0 : DS.Spacing.sm - 1)
                .frame(minHeight: compact ? DS.Size.touchTarget : nil)
                .background(DS.Palette.accent, in: Capsule())
                .foregroundStyle(DS.Palette.onAccent)
        }
        .buttonStyle(.plain)
    }
}
