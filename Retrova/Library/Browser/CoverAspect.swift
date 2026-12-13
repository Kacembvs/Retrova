import SwiftUI

/// Proportions (largeur / hauteur) des jaquettes d'une console, pour que les tuiles de la grille aient la forme des
/// images : une boîte de PlayStation est presque carrée, une cartouche de SNES large, une boîte de NES haute.
/// La valeur est mesurée sur les jaquettes réellement affichées (moyenne, mémorisée), avec une valeur de départ
/// raisonnable tant qu'on n'a rien mesuré. La grille relit la valeur à l'ouverture seulement : les tuiles ne
/// changent donc jamais de forme pendant qu'on défile.
enum CoverAspect {
    private static let key = "retrova.coverAspect.v1"
    /// Nombre de jaquettes mesurées au-delà duquel la valeur est figée
    private static let maxSamples = 40
    private static let minSamples = 6
    private static let range: ClosedRange<CGFloat> = 0.55...1.5
    private static let lock = NSLock()
    private static var measured: [String: [Double]] = UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] ?? [:]

    /// Valeur de départ, avant toute mesure
    private static func initial(for console: Console) -> CGFloat {
        switch console {
        case .ps1: return 1.15
        default: return DS.Size.coverAspect
        }
    }

    static func aspect(for console: Console) -> CGFloat {
        lock.lock(); defer { lock.unlock() }
        guard let entry = measured[console.rawValue], entry.count == 2, entry[1] >= Double(minSamples) else {
            return initial(for: console)
        }
        return CGFloat((entry[0] / entry[1] * 100).rounded() / 100)
    }

    /// Enregistre les proportions d'une jaquette chargée
    static func note(_ size: CGSize, for console: Console) {
        guard size.width > 0, size.height > 0 else { return }
        let ratio = min(max(size.width / size.height, range.lowerBound), range.upperBound)
        lock.lock(); defer { lock.unlock() }
        var entry = measured[console.rawValue] ?? [0, 0]
        guard entry.count == 2, entry[1] < Double(maxSamples) else { return }
        entry[0] += Double(ratio)
        entry[1] += 1
        measured[console.rawValue] = entry
        UserDefaults.standard.set(measured, forKey: key)
    }
}
