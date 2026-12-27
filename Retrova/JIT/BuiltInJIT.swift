import SwiftUI
import ObjectiveC.runtime

/// JIT intégré à Rétrova, sans StikDebug : l'extension d'aide (RetrovaJIT.appex) s'attache à Rétrova
/// par le VPN local (LocalDevVPN) grâce au fichier d'appairage importé une fois, et applique le
/// script universal.js. Rétrova attend que le débogueur soit attaché, puis lance le jeu.
@MainActor
final class BuiltInJIT: ObservableObject {
    static let shared = BuiltInJIT()

    /// Méthode d'activation choisie dans Réglages › JIT
    enum Method: String, CaseIterable {
        case builtIn, stikDebug
        var label: String { self == .builtIn ? "Intégré à Rétrova" : "Avec l'app StikDebug" }
    }

    enum Phase: Equatable {
        case idle
        /// Travail en cours : texte de l'étape et avancement (nil = inconnu)
        case working(String, Double?)
        case ready
        case failed(String)
    }

    /// État de la dernière vérification (« Préparer le JIT »)
    enum Readiness: Equatable {
        case unknown, checking, ready, unreachable(String), failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var readiness: Readiness = .unknown
    /// Puce avec TXM (iPhone récents, iOS 26+) : le script universal.js est indispensable
    @Published private(set) var txmPresent: Bool?
    @Published private(set) var pairingDate: Date?
    /// Dernières lignes du journal de l'aide (pour diagnostiquer un échec)
    @Published private(set) var journal: [String] = []
    /// Dernier message reçu de l'aide, et relance déjà faite pendant l'activation en cours
    private var lastHelperSignal = Date.distantPast
    private var helperRestarted = false
    @Published var forceScript: Bool {
        didSet { UserDefaults.standard.set(forceScript, forKey: Keys.forceScript) }
    }
    @Published var method: Method {
        didSet { UserDefaults.standard.set(method.rawValue, forKey: Keys.method) }
    }

    private enum Keys {
        static let method = "retrova.jit.method"
        static let forceScript = "retrova.jit.forceScript"
    }

    private enum Tuning {
        /// Intervalle de vérification du débogueur pendant l'activation
        static let pollInterval: TimeInterval = 0.25
        /// Intervalle minimal entre deux tests du script JIT
        static let scriptProbeInterval: TimeInterval = 0.5
        /// Délai maximal d'activation, et délai allongé pendant le premier téléchargement de l'image développeur
        static let timeout: TimeInterval = 45
        static let downloadTimeout: TimeInterval = 300
        /// Aide déjà ouverte qui ne donne aucun signe de vie : on la relance (une fois par activation)
        static let helperSilence: TimeInterval = 6
        /// Lignes de journal gardées
        static let journalLimit = 40
    }

    private var launcher: JITHelperLauncher?
    private var helper: RetrovaJITHelperProtocol?
    private lazy var bridge = JITHostBridge(owner: self)
    private var completion: ((Bool) -> Void)?
    private var pollTimer: Timer?
    private var deadline = Date()
    private var downloading = false
    private var lastScriptProbe = Date.distantPast

    private init() {
        let defaults = UserDefaults.standard
        method = Method(rawValue: defaults.string(forKey: Keys.method) ?? "") ?? .builtIn
        forceScript = defaults.bool(forKey: Keys.forceScript)
        pairingDate = Self.pairingFileDate()
    }

    // MARK: Journal (Fichiers › Rétrova › Journaux › jit.log)

    /// Trace datée des activations du JIT, pour diagnostiquer un blocage ou un mode lent
    nonisolated static func trace(_ line: String) {
        JITJournal.shared.write(line)
    }

    // MARK: Disponibilité

    /// Fichier d'appairage : Documents/StikJIT/pairingFile.plist (emplacement commun aux outils idevice_pair, StikDebug…)
    static var pairingURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StikJIT", isDirectory: true)
            .appendingPathComponent("pairingFile.plist")
    }

    var hasPairingFile: Bool { FileManager.default.isReadableFile(atPath: Self.pairingURL.path) }

    /// Rétrova lancée dans LiveContainer : pas d'extension possible
    static var inLiveContainer: Bool { getenv("LC_HOME_PATH") != nil }

    static var helperInstalled: Bool { JITHelperLauncher.helperIdentifier() != nil }

    /// Le JIT intégré peut-il fonctionner ici ? (nil = oui, sinon la raison)
    var unavailableReason: String? {
        if #unavailable(iOS 17.4) { return "Le JIT intégré demande iOS 17.4 ou plus récent." }
        if Self.inLiveContainer { return "Le JIT intégré ne fonctionne pas dans LiveContainer : choisis StikDebug." }
        if !Self.helperInstalled { return "L'extension « Rétrova JIT » n'est pas installée (retirée par AltStore). Rétrova passe par StikDebug. Pour le JIT intégré, réinstalle Rétrova en gardant les extensions (« Keep App Extensions »)." }
        return nil
    }

    /// Ce qui empêche une activation, vérifié avant chaque tentative (nil = rien)
    func preflightProblem() -> String? {
        if let reason = unavailableReason { return reason }
        if !RetrovaHasGetTaskAllow() {
            return "Rétrova n'a pas été installée avec l'autorisation de débogage (get-task-allow). Réinstalle-la avec AltStore ou SideStore."
        }
        if !hasPairingFile {
            return "Importe d'abord ton fichier d'appairage : Réglages › JIT › Importer le fichier d'appairage."
        }
        return nil
    }

    var isWorking: Bool { if case .working = phase { return true } else { return false } }

    // MARK: Fichier d'appairage

    func importPairingFile(from url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        // Un fichier d'appairage est une liste de propriétés (clés et certificats de l'appareil)
        guard (try? PropertyListSerialization.propertyList(from: data, format: nil)) is [String: Any] else {
            throw NSError(domain: "RetrovaJIT", code: 10, userInfo: [NSLocalizedDescriptionKey:
                "Ce fichier n'est pas un fichier d'appairage (.plist ou .mobiledevicepairing)."])
        }
        let destination = Self.pairingURL
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        pairingDate = Self.pairingFileDate()
        readiness = .unknown
    }

    private static func pairingFileDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: pairingURL.path))?[.modificationDate] as? Date
    }

    // MARK: Activation

    /// Active le JIT pour ce processus. `completion(true)` dès que le débogueur est attaché.
    func enable(completion: @escaping (Bool) -> Void) {
        if RetrovaJITScriptResponds() { phase = .ready; completion(true); return }
        if let problem = preflightProblem() { phase = .failed(problem); completion(false); return }
        guard !isWorking else { return }
        guard let pairing = try? Data(contentsOf: Self.pairingURL) else {
            phase = .failed("Le fichier d'appairage est illisible : importe-le à nouveau.")
            completion(false)
            return
        }
        self.completion = completion
        Self.trace("Activation demandée (iOS \(RetrovaIOSMajorVersion()), débogueur \(RetrovaIsJITEnabled() ? "déjà attaché" : "absent"))")
        journal = []
        downloading = false
        phase = .working("Démarrage de l'aide JIT…", nil)
        helperRestarted = false
        sendEnable(pairing)
    }

    /// Envoie la demande à l'aide. Si l'aide gardée depuis une activation précédente ne répond plus
    /// (arrêtée par iOS pendant que Rétrova était en arrière-plan, sans que la connexion le signale),
    /// on la relance au bout de quelques secondes au lieu d'attendre indéfiniment (6 déc., build 131 :
    /// « Démarrage de l'aide JIT… » bloqué après la PS2).
    private func sendEnable(_ pairing: Data) {
        let reused = helper != nil
        lastHelperSignal = Date()
        withHelper { [weak self] helper in
            guard let self else { return }
            self.deadline = Date().addingTimeInterval(Tuning.timeout)
            self.startPolling()
            helper.enableJIT(pid: getpid(), pairingData: pairing, forceScript: self.forceScript)
        }
        guard reused else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Tuning.helperSilence) { [weak self] in
            guard let self, self.isWorking, !self.helperRestarted,
                  Date().timeIntervalSince(self.lastHelperSignal) >= Tuning.helperSilence else { return }
            Self.trace("Aide JIT muette depuis \(Int(Tuning.helperSilence)) s : relance")
            self.helperRestarted = true
            self.stopPolling()
            self.helper = nil
            self.launcher = nil
            self.sendEnable(pairing)
        }
    }

    /// Vérifie que tout est prêt, sans activer le JIT (Réglages › JIT › Vérifier)
    func prepare() {
        if let problem = preflightProblem() { readiness = .failed(problem); return }
        guard let pairing = try? Data(contentsOf: Self.pairingURL) else { readiness = .failed("Fichier d'appairage illisible."); return }
        readiness = .checking
        withHelper { $0.prepare(pairingData: pairing) }
    }

    func resetDeveloperDiskImage() {
        guard unavailableReason == nil else { return }
        readiness = .checking
        withHelper { $0.resetDeveloperDiskImage() }
    }

    func cancel() {
        stopPolling()
        if isWorking { phase = .idle }
        let callback = completion
        completion = nil
        callback?(false)
    }

    // MARK: Aide JIT (extension)

    /// Démarre l'extension si besoin et donne sa connexion. L'extension reste ouverte tant que Rétrova
    /// tourne : elle sert les demandes de zones JIT des moteurs pendant toute la partie.
    private func withHelper(_ body: @escaping (RetrovaJITHelperProtocol) -> Void) {
        if let helper { body(helper); return }
        let launcher = JITHelperLauncher(host: bridge)
        self.launcher = launcher
        launcher.launch { [weak self] proxy, error in
            Task { @MainActor in
                guard let self else { return }
                guard let proxy else {
                    self.launcher = nil
                    self.fail("L'aide JIT n'a pas démarré : \(error ?? "raison inconnue").")
                    return
                }
                self.helper = proxy
                body(proxy)
            }
        }
    }

    /// La connexion avec l'aide est perdue (extension arrêtée par iOS) : elle sera relancée la prochaine fois
    fileprivate func helperLost() {
        Self.trace("Connexion avec l'aide JIT perdue")
        helper = nil
        launcher = nil
        if isWorking { fail("L'aide JIT s'est arrêtée. Réessaie.") }
    }

    private func startPolling() {
        stopPolling()
        pollTimer = Timer.scheduledTimer(withTimeInterval: Tuning.pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func poll() {
        // Prêt quand le débogueur est attaché ET que le script répond (sinon le moteur démarrerait trop tôt
        // et passerait en mode lent, « Recompiler is not enabled »). Le test du script n'est fait qu'une
        // fois le débogueur attaché, et pas plus d'une fois toutes les demi-secondes.
        guard RetrovaIsJITEnabled() else { checkDeadline(); return }
        let now = Date()
        guard now.timeIntervalSince(lastScriptProbe) >= Tuning.scriptProbeInterval else { return }
        lastScriptProbe = now
        if RetrovaJITScriptResponds() {
            Self.trace("Prêt : le script JIT répond")
            stopPolling()
            phase = .ready
            let callback = completion
            completion = nil
            callback?(true)
        } else {
            checkDeadline()
        }
    }

    private func checkDeadline() {
        if Date() > deadline {
            fail("Le JIT ne s'est pas activé à temps. Vérifie que LocalDevVPN est connecté et que tu es en Wi-Fi (ou en mode avion).")
        }
    }

    private func fail(_ reason: String) {
        Self.trace("Échec : \(reason)")
        stopPolling()
        if case .checking = readiness { readiness = .failed(reason) }
        guard completion != nil || isWorking else { return }
        phase = .failed(reason)
        let callback = completion
        completion = nil
        callback?(false)
    }

    // MARK: Messages de l'aide

    fileprivate func received(stage text: String, fraction: Double) {
        lastHelperSignal = Date()
        if fraction < 0 || fraction >= 1 { Self.trace("Étape : \(text)") }
        let isDownload = text.hasPrefix("Téléchargement")
        if isDownload && !downloading {
            downloading = true
            deadline = Date().addingTimeInterval(Tuning.downloadTimeout)
        }
        if isWorking { phase = .working(text, fraction >= 0 ? fraction : nil) }
    }

    fileprivate func received(log line: String) {
        lastHelperSignal = Date()
        journal.append(line)
        if journal.count > Tuning.journalLimit { journal.removeFirst(journal.count - Tuning.journalLimit) }
    }

    fileprivate func received(prepared status: String, reason: String?, txm: NSNumber?) {
        txmPresent = txm?.boolValue
        switch status {
        case "ready": readiness = .ready
        case "unreachable": readiness = .unreachable(Self.explain(reason))
        default: readiness = .failed(Self.explain(reason))
        }
    }

    fileprivate func received(finished ok: Bool, error: String?) {
        Self.trace("Script JIT terminé (\(ok ? "normalement" : "erreur : \(error ?? "?")"))")
        // Le script s'arrête quand un moteur le détache (ARMSX2 après sa zone de code) : rien à signaler,
        // il sera rattaché au prochain lancement qui en a besoin. Seul un échec pendant l'activation compte.
        guard !ok, isWorking else { return }
        fail(Self.explain(error))
    }

    fileprivate func received(resetDone ok: Bool, error: String?) {
        readiness = ok ? .unknown : .failed(Self.explain(error))
    }

    /// Raison technique de StikJIT, complétée d'un conseil quand elle est connue
    private static func explain(_ reason: String?) -> String {
        let text = reason ?? "Erreur inconnue"
        let lower = text.lowercased()
        if lower.contains("timed out") || lower.contains("unreachable") || lower.contains("connection refused") || lower.contains("10.7.0.1") {
            return text + "\n\nLocalDevVPN doit être connecté, et l'iPhone en Wi-Fi (ou en mode avion)."
        }
        if lower.contains("pairing") || lower.contains("invalidhostid") || lower.contains("pairing file") {
            return text + "\n\nLe fichier d'appairage est peut-être périmé (mise à jour d'iOS) : génère-en un nouveau et importe-le."
        }
        if lower.contains("developer mode") {
            return text + "\n\nActive le mode développeur : Réglages › Confidentialité et sécurité › Mode développeur."
        }
        return text
    }
}

// MARK: - Pont XPC (appels de l'aide, reçus sur une file quelconque)

final class JITHostBridge: NSObject, RetrovaJITHostProtocol {
    private weak var owner: BuiltInJIT?

    init(owner: BuiltInJIT) { self.owner = owner }

    func stage(_ text: String, fraction: Double) {
        Task { @MainActor [weak owner] in owner?.received(stage: text, fraction: fraction) }
    }
    func log(_ line: String) {
        // Écrit tout de suite : si l'écran est bloqué, la ligne n'attend pas le fil principal
        BuiltInJIT.trace("Aide : \(line)")
        Task { @MainActor [weak owner] in owner?.received(log: line) }
    }
    func prepared(_ status: String, reason: String?, txm: NSNumber?) {
        Task { @MainActor [weak owner] in owner?.received(prepared: status, reason: reason, txm: txm) }
    }
    func finished(_ ok: Bool, error: String?) {
        Task { @MainActor [weak owner] in owner?.received(finished: ok, error: error) }
    }
    func resetDone(_ ok: Bool, error: String?) {
        Task { @MainActor [weak owner] in owner?.received(resetDone: ok, error: error) }
    }
    func connectionLost() {
        Task { @MainActor [weak owner] in owner?.helperLost() }
    }
}

// MARK: - Lancement de l'extension

/// Démarre RetrovaJIT.appex dans son propre processus (interface NSExtension, non publique) et lui
/// transmet l'adresse d'une connexion XPC anonyme ouverte par Rétrova.
final class JITHelperLauncher: NSObject, NSXPCListenerDelegate {
    private let host: JITHostBridge
    private var listener: NSXPCListener?
    private var connection: NSXPCConnection?
    private var extensionObject: NSObject?
    private var completion: ((RetrovaJITHelperProtocol?, String?) -> Void)?
    private static let startTimeout: TimeInterval = 15
    private static let helperSuffix = ".JITHelper"

    init(host: JITHostBridge) {
        self.host = host
        super.init()
    }

    /// Identifiant de l'extension livrée dans Rétrova.app/PlugIns
    static func helperIdentifier() -> String? {
        guard let plugins = Bundle.main.builtInPlugInsURL,
              let items = try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil) else { return nil }
        return items.lazy
            .filter { $0.pathExtension == "appex" }
            .compactMap { Bundle(url: $0)?.bundleIdentifier }
            .first { $0.hasSuffix(helperSuffix) }
    }

    func launch(completion: @escaping (RetrovaJITHelperProtocol?, String?) -> Void) {
        self.completion = completion
        let listener = NSXPCListener.anonymous()
        listener.delegate = self
        listener.resume()
        self.listener = listener

        guard let identifier = Self.helperIdentifier() else { finish(nil, "extension introuvable"); return }
        guard let ext = Self.makeExtension(identifier: identifier) else { finish(nil, "extension refusée par iOS"); return }
        extensionObject = ext

        let item = NSExtensionItem()
        item.userInfo = [RetrovaJITEndpointKey: listener.endpoint]
        let begin = NSSelectorFromString("beginExtensionRequestWithInputItems:error:")
        guard let method = class_getInstanceMethod(type(of: ext), begin) else { finish(nil, "interface d'extension absente"); return }
        typealias Begin = @convention(c) (AnyObject, Selector, NSArray, AutoreleasingUnsafeMutablePointer<NSError?>) -> AnyObject?
        var error: NSError?
        let request = unsafeBitCast(method_getImplementation(method), to: Begin.self)(ext, begin, [item] as NSArray, &error)
        guard request != nil else { finish(nil, error?.localizedDescription ?? "demande refusée"); return }

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startTimeout) { [weak self] in
            self?.finish(nil, "pas de réponse de l'extension")
        }
    }

    private static func makeExtension(identifier: String) -> NSObject? {
        guard let cls = NSClassFromString("NSExtension") else { return nil }
        var error: NSError?
        let short = NSSelectorFromString("extensionWithIdentifier:error:")
        if let method = class_getClassMethod(cls, short) {
            typealias Create = @convention(c) (AnyClass, Selector, NSString, AutoreleasingUnsafeMutablePointer<NSError?>) -> AnyObject?
            if let ext = unsafeBitCast(method_getImplementation(method), to: Create.self)(cls, short, identifier as NSString, &error) as? NSObject {
                return ext
            }
        }
        let long = NSSelectorFromString("extensionWithIdentifier:excludingDisabledExtensions:error:")
        if let method = class_getClassMethod(cls, long) {
            typealias Create = @convention(c) (AnyClass, Selector, NSString, Bool, AutoreleasingUnsafeMutablePointer<NSError?>) -> AnyObject?
            return unsafeBitCast(method_getImplementation(method), to: Create.self)(cls, long, identifier as NSString, false, &error) as? NSObject
        }
        return nil
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        guard connection == nil else { return false }
        connection = newConnection
        newConnection.exportedInterface = NSXPCInterface(with: RetrovaJITHostProtocol.self)
        newConnection.exportedObject = host
        newConnection.remoteObjectInterface = NSXPCInterface(with: RetrovaJITHelperProtocol.self)
        let host = self.host
        newConnection.invalidationHandler = { host.connectionLost() }
        newConnection.interruptionHandler = { host.connectionLost() }
        newConnection.resume()
        let proxy = newConnection.remoteObjectProxyWithErrorHandler { _ in host.connectionLost() } as? RetrovaJITHelperProtocol
        DispatchQueue.main.async { self.finish(proxy, proxy == nil ? "connexion impossible" : nil) }
        return true
    }

    private func finish(_ proxy: RetrovaJITHelperProtocol?, _ error: String?) {
        guard let completion else { return }
        self.completion = nil
        completion(proxy, error)
    }
}

// MARK: - Journal du JIT

/// Documents/Journaux/jit.log : une ligne datée par événement, gardé d'une session à l'autre
/// (taille limitée) pour comprendre ce qui s'est passé avant une fermeture ou un blocage.
final class JITJournal {
    static let shared = JITJournal()
    private let queue = DispatchQueue(label: "com.kacembvs.retrova.jitlog")
    private var handle: FileHandle?
    private let url: URL
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()
    /// Au-delà, le journal repart de zéro au lancement suivant
    private static let maxBytes: UInt64 = 512 * 1024

    private init() {
        url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Journaux", isDirectory: true).appendingPathComponent("jit.log")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? UInt64 ?? 0
        if size > Self.maxBytes || !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
        let version = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        write("===== Rétrova build \(version), processus \(getpid()), zones réservées : \(RetrovaCodeRegionsDescription()) =====")
    }

    func write(_ line: String) {
        let stamp = formatter.string(from: Date())
        let data = Data("\(stamp)  \(line)\n".utf8)
        queue.async { [weak self] in
            guard let self else { return }
            // Écriture qui ne lève pas d'exception ; si le fichier n'est plus accessible (retour d'arrière-plan,
            // fichier déplacé), on le rouvre et on réessaie une fois
            do {
                guard let handle = self.handle else { throw CocoaError(.fileNoSuchFile) }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } catch {
                if let fresh = try? FileHandle(forWritingTo: self.url) {
                    _ = try? fresh.seekToEnd()
                    try? fresh.write(contentsOf: data)
                    self.handle = fresh
                }
            }
        }
    }
}
