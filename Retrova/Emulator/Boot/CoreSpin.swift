import SwiftUI

/// Rotation d'un disque : heure de départ (horloge de Core Animation), durée d'un tour, mise en vitesse
struct DiscSpin: Equatable {
    let begin: CFTimeInterval
    let period: TimeInterval
    let ramp: TimeInterval
}

/// Fait tourner son contenu avec Core Animation. iOS calcule la rotation hors de l'app : elle continue même quand
/// le fil principal est retenu par le chargement d'un moteur (PS3, une dizaine de secondes ; 25 déc.).
struct CoreSpin<Content: View>: UIViewRepresentable {
    /// nil = immobile
    let spin: DiscSpin?
    @ViewBuilder let content: Content

    func makeCoordinator() -> Coordinator { Coordinator(content) }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.isUserInteractionEnabled = false
        let disc: UIView = context.coordinator.host.view
        disc.backgroundColor = .clear
        disc.frame = container.bounds
        disc.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(disc)
        return container
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.host.rootView = content
        context.coordinator.run(spin)
    }

    final class Coordinator {
        let host: UIHostingController<Content>
        private var running: DiscSpin?

        init(_ content: Content) {
            host = UIHostingController(rootView: content)
            if #available(iOS 16.4, *) { host.safeAreaRegions = [] }   // le disque ne se décale pas près de l’encoche
        }

        func run(_ spin: DiscSpin?) {
            guard spin != running else { return }
            running = spin
            let layer = host.view.layer
            layer.removeAllAnimations()
            guard let spin else { return }
            let turn = 2 * Double.pi
            // Mise en vitesse régulière : l'angle suit le carré du temps, jusqu'à la vitesse de croisière
            let reached = turn * spin.ramp / (2 * spin.period)
            let start = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            start.values = (0...20).map { step in reached * pow(Double(step) / 20, 2) }
            start.beginTime = spin.begin
            start.duration = spin.ramp
            start.fillMode = .forwards
            start.isRemovedOnCompletion = false
            layer.add(start, forKey: "start")
            let cruise = CABasicAnimation(keyPath: "transform.rotation.z")
            cruise.fromValue = reached
            cruise.toValue = reached + turn
            cruise.beginTime = spin.begin + spin.ramp
            cruise.duration = spin.period
            cruise.repeatCount = .infinity
            cruise.isRemovedOnCompletion = false
            layer.add(cruise, forKey: "cruise")
        }
    }
}
