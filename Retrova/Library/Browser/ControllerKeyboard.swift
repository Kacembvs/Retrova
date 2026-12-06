import SwiftUI

/// Clavier à l'écran pour taper à la manette (recherche d'un jeu), comme sur les consoles :
/// croix / stick = choisir la touche, A = taper, B = effacer, X = espace, Y = tout effacer,
/// Start (☰) ou Select = valider. Disposition AZERTY ; les touches se touchent aussi au doigt.
struct ControllerKeyboard: Equatable {
    enum Key: Hashable {
        case char(String), space, delete, done

        var label: String {
            switch self {
            case .char(let c): return c
            case .space: return "Espace"
            case .delete: return "Effacer"
            case .done: return "OK"
            }
        }

        var icon: String? {
            switch self {
            case .space: return "space"
            case .delete: return "delete.left"
            case .done: return "checkmark"
            case .char: return nil
            }
        }

        /// Largeur relative de la touche (une lettre = 1)
        var weight: Double {
            switch self {
            case .space: return 5
            case .delete, .done: return 2.5
            case .char: return 1
            }
        }
    }

    static let rows: [[Key]] = {
        let letters = ["1234567890", "AZERTYUIOP", "QSDFGHJKLM", "WXCVBN'-:&"]
        let charRows: [[Key]] = letters.map { line in line.map { character in Key.char(String(character)) } }
        return charRows + [[.space, .delete, .done]]
    }()

    /// Ligne et colonne de la touche ciblée (départ sur le A)
    private(set) var row = 1
    private(set) var column = 0

    var key: Key { Self.rows[row][column] }

    func isFocused(_ row: Int, _ column: Int) -> Bool { self.row == row && self.column == column }

    mutating func focus(_ row: Int, _ column: Int) {
        self.row = row
        self.column = column
    }

    /// Déplace la touche ciblée ; renvoie false si la commande n'est pas une direction.
    /// Gauche / droite bouclent sur la ligne ; haut / bas gardent la position horizontale
    /// (la barre Espace / Effacer / OK est plus large que les lettres).
    mutating func move(_ command: NavCommand) -> Bool {
        let count = Self.rows[row].count
        switch command {
        case .left: column = (column - 1 + count) % count
        case .right: column = (column + 1) % count
        case .up, .down:
            let target = command == .up ? max(0, row - 1) : min(Self.rows.count - 1, row + 1)
            guard target != row else { return true }
            let position = Self.center(of: column, in: Self.rows[row])
            row = target
            column = Self.column(at: position, in: Self.rows[target])
        default: return false
        }
        return true
    }

    /// Centre de la touche, de 0 (bord gauche) à 1 (bord droit)
    private static func center(of column: Int, in keys: [Key]) -> Double {
        let total = keys.reduce(0) { $0 + $1.weight }
        let before = keys.prefix(column).reduce(0) { $0 + $1.weight }
        return (before + keys[column].weight / 2) / total
    }

    /// Touche qui couvre la position horizontale donnée
    private static func column(at position: Double, in keys: [Key]) -> Int {
        let total = keys.reduce(0) { $0 + $1.weight }
        var end = 0.0
        for (index, key) in keys.enumerated() {
            end += key.weight / total
            if position < end { return index }
        }
        return keys.count - 1
    }
}

/// Panneau du clavier manette, en bas de la page d'une console
struct ControllerKeyboardView: View {
    let keyboard: ControllerKeyboard
    let text: String
    let placeholder: String
    /// Hauteur des touches : plus basse en paysage pour laisser la liste visible
    var keyHeight: CGFloat = 40
    let onKey: (Int, Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let keyGap: CGFloat = DS.Spacing.xxs + 2
    private static let maxWidth: CGFloat = 640

    var body: some View {
        VStack(spacing: DS.Spacing.xs) {
            HStack(spacing: DS.Spacing.xs) {
                Image(systemName: "magnifyingglass").foregroundStyle(DS.Palette.textSecondary)
                Text(text.isEmpty ? placeholder : text)
                    .foregroundStyle(text.isEmpty ? DS.Palette.textSecondary : DS.Palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Rectangle().fill(DS.Palette.accent).frame(width: 2, height: DS.Spacing.lg).accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .font(.headline)
            .padding(.horizontal, DS.Spacing.sm)
            .padding(.vertical, DS.Spacing.xs)
            .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.small))

            ForEach(Array(ControllerKeyboard.rows.enumerated()), id: \.offset) { r, keys in
                GeometryReader { geo in
                    // Largeur de chaque touche proportionnelle à son poids (Espace plus large qu'une lettre)
                    let total = keys.reduce(0) { $0 + $1.weight }
                    let usable = geo.size.width - Self.keyGap * CGFloat(keys.count - 1)
                    HStack(spacing: Self.keyGap) {
                        ForEach(Array(keys.enumerated()), id: \.offset) { c, key in
                            keyView(key, focused: keyboard.isFocused(r, c))
                                .frame(width: max(0, usable * CGFloat(key.weight / total)))
                                .contentShape(Rectangle())
                                .onTapGesture { onKey(r, c) }
                        }
                    }
                }
                .frame(height: keyHeight)
            }
        }
        .padding(DS.Spacing.sm)
        .frame(maxWidth: Self.maxWidth)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.large))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.large).stroke(DS.Palette.stroke, lineWidth: 1))
        .padding(.horizontal, DS.Spacing.md)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clavier de recherche")
    }

    private func keyView(_ key: ControllerKeyboard.Key, focused: Bool) -> some View {
        Group {
            if let icon = key.icon {
                Label(key.label, systemImage: icon).labelStyle(.iconOnly)
            } else {
                Text(key.label)
            }
        }
        .font(.headline.weight(.semibold))
        .frame(maxWidth: .infinity, minHeight: keyHeight)
        .background(focused ? DS.Palette.accent : DS.Palette.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: DS.Radius.small))
        .foregroundStyle(focused ? DS.Palette.onAccent : DS.Palette.textPrimary)
        .scaleEffect(focused && !reduceMotion ? 1.08 : 1)
        .animation(DS.Motion.resolve(DS.Motion.focus, reduceMotion: reduceMotion), value: focused)
        .accessibilityLabel(key.label)
        .accessibilityAddTraits(.isButton)
    }
}
