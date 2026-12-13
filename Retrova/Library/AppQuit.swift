import UIKit

/// Fermeture complète de l'app (iOS n'a pas de bouton « quitter » : l'app retourne à l'écran d'accueil, puis se termine).
/// Demande de Kacem (13 déc.) : indispensable sous LiveContainer et après un rangement, qu'ES-DE ne relit qu'au démarrage.
enum AppQuit {
    static func now() {
        UserDefaults.standard.synchronize()
        // Retour à l'écran d'accueil pour une sortie propre à l'écran, puis fin du processus
        UIControl().sendAction(#selector(URLSessionTask.suspend), to: UIApplication.shared, for: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { exit(0) }
    }
}
