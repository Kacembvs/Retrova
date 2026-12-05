import Foundation
import StikJIT

/// Extension d'aide au JIT : reçoit les demandes de Rétrova par XPC et appelle StikJIT
/// (VPN local + image développeur + débogueur avec le script universal.js).
/// Les appels StikJIT sont bloquants : ils passent tous, dans l'ordre, par une seule file.
@objc(RetrovaJITHelper)
final class RetrovaJITHelper: NSObject, NSExtensionRequestHandling, RetrovaJITHelperProtocol {
    private let queue = DispatchQueue(label: "com.kacembvs.retrova.jit", qos: .userInitiated)
    private var connection: NSXPCConnection?
    private var host: RetrovaJITHostProtocol?

    /// Image développeur gardée dans la bibliothèque de l'extension (montée une fois par démarrage de l'iPhone)
    private let paths: DDIPaths = {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return DDIPaths.default(in: library.appendingPathComponent("StikJIT"))
    }()

    func beginRequest(with context: NSExtensionContext) {
        guard let item = context.inputItems.first as? NSExtensionItem,
              let endpoint = item.userInfo?[RetrovaJITEndpointKey] as? NSXPCListenerEndpoint else {
            context.cancelRequest(withError: NSError(domain: "RetrovaJIT", code: 1,
                                                     userInfo: [NSLocalizedDescriptionKey: "Adresse de Rétrova absente"]))
            return
        }
        let connection = NSXPCConnection(listenerEndpoint: endpoint)
        connection.exportedInterface = NSXPCInterface(with: RetrovaJITHelperProtocol.self)
        connection.exportedObject = self
        connection.remoteObjectInterface = NSXPCInterface(with: RetrovaJITHostProtocol.self)
        // Rétrova fermée : l'aide n'a plus de raison de tourner
        connection.invalidationHandler = { exit(0) }
        connection.resume()
        self.connection = connection
        host = connection.remoteObjectProxyWithErrorHandler { _ in } as? RetrovaJITHostProtocol
        host?.log("Aide JIT prête (processus \(getpid()))")
    }

    // MARK: Demandes de Rétrova

    func enableJIT(pid: Int32, pairingData: Data, forceScript: Bool) {
        let host = self.host
        queue.async { [paths] in
            do {
                try Self.withPairingFile(pairingData) { pairing in
                    try StikJIT.enableJIT(targetPID: pid, pairingFile: pairing, ddiPaths: paths,
                                          script: .universal, forceScript: forceScript,
                                          preparationProgress: { Self.report($0, to: host) },
                                          progress: { host?.log($0) })
                }
                host?.finished(true, error: nil)
            } catch {
                host?.finished(false, error: error.localizedDescription)
            }
        }
    }

    func prepare(pairingData: Data) {
        let host = self.host
        queue.async { [paths] in
            do {
                try Self.withPairingFile(pairingData) { pairing in
                    let readiness = StikJIT.prepareDevice(pairingFile: pairing, paths: paths) { Self.report($0, to: host) }
                    switch readiness {
                    case .ready(let state):
                        host?.prepared("ready", reason: nil, txm: state.isTXMPresent.map { NSNumber(value: $0) })
                    case .unreachable(let reason):
                        host?.prepared("unreachable", reason: reason, txm: nil)
                    case .preparationFailed(let reason):
                        host?.prepared("failed", reason: reason, txm: nil)
                    }
                }
            } catch {
                host?.prepared("failed", reason: error.localizedDescription, txm: nil)
            }
        }
    }

    func resetDeveloperDiskImage() {
        let host = self.host
        queue.async { [paths] in
            do {
                try StikJIT.resetCachedDDI(at: paths)
                host?.resetDone(true, error: nil)
            } catch {
                host?.resetDone(false, error: error.localizedDescription)
            }
        }
    }

    // MARK: Outils

    /// Le fichier d'appairage n'existe que le temps de l'opération, dans le dossier temporaire de l'aide
    private static func withPairingFile<T>(_ data: Data, _ body: (URL) throws -> T) throws -> T {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pairing-\(UUID().uuidString).plist")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        defer { try? FileManager.default.removeItem(at: url) }
        return try body(url)
    }

    private static func report(_ stage: StikJIT.PreparationStage, to host: RetrovaJITHostProtocol?) {
        switch stage {
        case .checkingReachability: host?.stage("Connexion au VPN local…", fraction: -1)
        case .checkingDDI: host?.stage("Vérification de l'image développeur…", fraction: -1)
        case .downloadingDDI(let fraction, _): host?.stage("Téléchargement de l'image développeur…", fraction: fraction)
        case .mountingDDI(let fraction): host?.stage("Installation de l'image développeur…", fraction: fraction)
        case .verifyingDDI: host?.stage("Vérification…", fraction: 1)
        case .ready: host?.stage("Activation du JIT…", fraction: -1)
        }
    }
}
