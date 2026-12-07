import Foundation

/// Détecteur de blocages : un fil à part vérifie toutes les 100 ms que le fil principal (celui de l'écran) répond.
/// S'il reste bloqué plus de 250 ms, la durée et la dernière étape notée (`HangDetector.mark`) vont dans
/// Fichiers › Rétrova › Journaux › blocages.log. Kacem peut envoyer ce fichier : il dit où l'appli se fige.
final class HangDetector {
    static let shared = HangDetector()

    private let queue = DispatchQueue(label: "retrova.hang", qos: .utility)
    private let lock = NSLock()
    private var lastStep = "démarrage"
    private var stepTime = Date()
    private var started = false

    /// Note l'étape en cours (appelable depuis n'importe quel fil)
    static func mark(_ step: String) {
        shared.lock.lock()
        shared.lastStep = step
        shared.stepTime = Date()
        shared.lock.unlock()
    }

    func start() {
        guard !started else { return }
        started = true
        Self.write("— Rétrova ouverte (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")) —")
        queue.async { self.loop() }
    }

    private func loop() {
        while true {
            let semaphore = DispatchSemaphore(value: 0)
            let sent = Date()
            DispatchQueue.main.async { semaphore.signal() }
            if semaphore.wait(timeout: .now() + 0.25) == .timedOut {
                lock.lock()
                let step = lastStep
                let since = sent.timeIntervalSince(stepTime)
                lock.unlock()
                semaphore.wait()
                let blocked = Date().timeIntervalSince(sent)
                Self.write(String(format: "BLOCAGE %.0f ms — pendant : %@ (étape commencée %.1f s avant)",
                                  blocked * 1000, step, max(0, since)))
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM HH:mm:ss.SSS"
        return f
    }()

    static func write(_ line: String) {
        let url = Storage.logs.appendingPathComponent("blocages.log")
        try? FileManager.default.createDirectory(at: Storage.logs, withIntermediateDirectories: true)
        let text = "\(formatter.string(from: Date()))  \(line)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            if size > 512 * 1024 { try? handle.truncate(atOffset: 0) }
            try? handle.write(contentsOf: Data(text.utf8))
        } else {
            try? Data(text.utf8).write(to: url)
        }
    }
}
