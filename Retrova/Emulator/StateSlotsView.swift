import SwiftUI

/// 4 emplacements de sauvegarde d'état par jeu, chacun avec sa capture et sa date.
struct StateSlotsView: View {
    enum Mode { case save, load }
    let game: Game
    let mode: Mode
    let onPick: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(1...4, id: \.self) { slot in
                        slotCard(slot)
                    }
                }
                .padding()
            }
            .navigationTitle(mode == .save ? "Sauvegarder l'état" : "Charger un état")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
            }
        }
    }

    @ViewBuilder
    private func slotCard(_ slot: Int) -> some View {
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
        }
        .buttonStyle(.plain)
    }
}
