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
                    Text("La Dreamcast, la PS2, la GameCube et la Wii ont besoin du JIT. Rétrova l'active toute seule au lancement d'un jeu (iOS \(RetrovaIOSMajorVersion())).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("JIT intégré (une seule préparation)") {
                    Step(number: 1, text: "Installe LocalDevVPN depuis l'App Store et connecte-le (il peut rester allumé).")
                    Step(number: 2, text: "Réglages › JIT › Importer le fichier d'appairage (le même que celui de StikDebug).")
                    Step(number: 3, text: "Lance un jeu en Wi-Fi : Rétrova active le JIT et le jeu démarre. Plus besoin de StikDebug.")
                }
                Section("Si ça ne marche pas") {
                    Text("Vérifie que LocalDevVPN est connecté, que tu es en Wi-Fi (ou en mode avion) et que le fichier d'appairage est à jour. Réglages › JIT › Vérifier maintenant donne la raison exacte.")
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
                .foregroundStyle(DS.Palette.onAccent)
            Text(text).font(.subheadline)
        }
        .padding(.vertical, 2)
    }
}
