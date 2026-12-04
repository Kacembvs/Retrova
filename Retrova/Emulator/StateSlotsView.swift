import SwiftUI

/// 4 emplacements de sauvegarde d'état par jeu, chacun avec sa capture et sa date.
/// Au doigt ou à la manette : la croix / le stick déplacent le focus (`focus`, index dans `slots`),
/// A valide, B ferme (commandes reçues par l'écran de jeu).
struct StateSlotsView: View {
    enum Mode { case save, load }
    /// Emplacements proposés
    static let slots = Array(1...4)
    static let columnCount = 2
    let game: Game
    let mode: Mode
    @Binding var focus: Int
    let onPick: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: StateSlotsView.columnCount)

    /// Un emplacement vide ne peut pas être chargé
    static func canPick(_ slot: Int, game: Game, mode: Mode) -> Bool {
        mode == .save || FileManager.default.fileExists(atPath: Storage.stateURL(for: game, slot: slot).path)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(Array(Self.slots.enumerated()), id: \.element) { index, slot in
                            slotCard(slot, focused: index == focus).id(slot)
                        }
                    }
                    .padding()
                }
                // Manette : l'emplacement choisi reste toujours visible (téléphone couché notamment)
                .onChange(of: focus) { index in
                    guard Self.slots.indices.contains(index) else { return }
                    withAnimation(DS.Motion.resolve(DS.Motion.focus, reduceMotion: reduceMotion)) {
                        proxy.scrollTo(Self.slots[index], anchor: .center)
                    }
                }
            }
            .navigationTitle(mode == .save ? "Sauvegarder l'état" : "Charger un état")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
            }
        }
    }

    @ViewBuilder
    private func slotCard(_ slot: Int, focused: Bool) -> some View {
        let stateURL = Storage.stateURL(for: game, slot: slot)
        let exists = FileManager.default.fileExists(atPath: stateURL.path)
        let date = (try? FileManager.default.attributesOfItem(atPath: stateURL.path)[.modificationDate]) as? Date
        let thumb = UIImage(contentsOfFile: Storage.stateThumbnailURL(for: game, slot: slot).path)
        Button {
            guard mode == .save || exists else { return }
            dismiss()
            onPick(slot)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08))
                    if let thumb {
                        Image(uiImage: thumb).resizable().scaledToFill()
                    } else {
                        Image(systemName: mode == .save ? "plus.circle" : "tray")
                            .font(.title).foregroundStyle(.secondary)
                    }
                }
                .aspectRatio(4.0 / 3.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                Text("Emplacement \(slot)").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                Text(date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Vide")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .opacity(mode == .load && !exists ? 0.4 : 1)
            .padding(6)
            .focusHighlight(focused, cornerRadius: DS.Radius.medium)
            .scaleEffect(focused && !reduceMotion ? DS.Focus.rowScale : 1)
            .animation(DS.Motion.resolve(DS.Motion.focus, reduceMotion: reduceMotion), value: focused)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(focused ? [.isButton, .isSelected] : .isButton)
    }
}
