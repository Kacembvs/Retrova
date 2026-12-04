import SwiftUI

struct JITHelpView: View {
    @Environment(\.dismiss) private var dismiss
    private let jit = RetrovaIsJITEnabled()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: jit ? "bolt.fill" : "bolt.slash.fill")
                            .foregroundStyle(jit ? .green : .orange)
                        Text(jit ? "Le JIT est actif" : "Le JIT n'est pas actif")
                            .font(.headline)
                    }
                    Text("La Dreamcast a besoin du JIT pour tourner. Sur iOS \(RetrovaIOSMajorVersion()), il s'active avec StikDebug.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Activer le JIT (une fois StikDebug installé et appairé)") {
                    Step(number: 1, text: "Une seule fois : dans StikDebug, appui long sur Rétrova › Assign Script › universal.js.")
                    Step(number: 2, text: "Ferme complètement Rétrova (balaye-la vers le haut dans le sélecteur d'apps).")
                    Step(number: 3, text: "LocalDevVPN actif, ouvre StikDebug, onglet JIT, et touche Rétrova.")
                    Step(number: 4, text: "Rétrova s'ouvre : le badge doit afficher « JIT actif » en vert. À refaire à chaque ouverture.")
                }
                Section("Si ça ne marche pas") {
                    Text("Vérifie que la connexion LocalDevVPN est active et que le fichier d'appairage est à jour dans StikDebug.")
                    Text("Le journal du cœur se trouve dans Fichiers › Rétrova › Journaux › flycast.log. Envoie-le moi si un jeu plante.")
                }
                .font(.footnote)
            }
            .navigationTitle("JIT")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
    }
}

private struct Step: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .frame(width: 24, height: 24)
                .background(DS.Palette.accent, in: Circle())
                .foregroundStyle(.white)
            Text(text).font(.subheadline)
        }
        .padding(.vertical, 2)
    }
}
