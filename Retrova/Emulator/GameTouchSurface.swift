import SwiftUI
import UIKit

/// Écran tactile de la console (PS Vita) : les doigts posés hors des boutons vont à la vue du moteur, qui les situe
/// elle-même dans l'image du jeu. Plusieurs doigts à la fois, comme sur la console.
struct GameTouchSurface: UIViewRepresentable {
    let target: () -> UIView?
    let onBegan: () -> Void
    let onEnded: () -> Void

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.target = target
        view.onBegan = onBegan
        view.onEnded = onEnded
    }

    final class Surface: UIView {
        var target: (() -> UIView?)?
        var onBegan: (() -> Void)?
        var onEnded: (() -> Void)?
        /// Doigts posés sur l'image du jeu : ceux des bandes noires ne comptent pas pour la console
        private var forwarded: Set<UITouch> = []

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            onBegan?()
            guard let game = target?() else { return }
            let inside = touches.filter { game.bounds.contains($0.location(in: game)) }
            forwarded.formUnion(inside)
            if !inside.isEmpty { game.touchesBegan(inside, with: event) }
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            let known = touches.intersection(forwarded)
            if !known.isEmpty { target?()?.touchesMoved(known, with: event) }
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            finish(touches, with: event)
            onEnded?()
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches, with: event) }

        private func finish(_ touches: Set<UITouch>, with event: UIEvent?) {
            let known = touches.intersection(forwarded)
            forwarded.subtract(known)
            if !known.isEmpty { target?()?.touchesEnded(known, with: event) }
        }
    }
}
