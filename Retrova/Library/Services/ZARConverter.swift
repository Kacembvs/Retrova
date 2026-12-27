import Foundation

/// Conversion des disques Xbox 360 (.iso) en .zar, le format compressé que Xenia lit directement. Les fichiers du jeu
/// sont gardés à l'identique, sans le remplissage du disque. Même démarche que le CHD et le RVZ : dossier de travail,
/// relecture complète, puis remplacement de l'original.
enum ZARConverter {
    private final class ProgressBox {
        let handler: (Double) -> Void
        init(_ handler: @escaping (Double) -> Void) { self.handler = handler }
    }

    /// Un jeu devient un .zar à la même place ; renvoie le .zar et les octets gagnés. Hors du fil principal.
    static func convertInPlace(_ game: Game, progress: @escaping (String) -> Void) -> Swift.Result<(URL, Int64), Error> {
        typealias Failure = CHDConverter.InPlaceError
        guard let api = DispatchQueue.main.sync(execute: { X360Kit.load() }) else {
            return .failure(Failure.message(X360Kit.loadError ?? "moteur Xbox 360 absent."))
        }
        let fm = FileManager.default
        let source = game.url
        let name = source.deletingPathExtension().lastPathComponent
        let destination = source.deletingLastPathComponent().appendingPathComponent(name + ".zar")
        if CloudFile.exists(destination) { return .failure(Failure.message("un \(name).zar existe déjà à côté.")) }

        // 1. Récupérer le disque depuis iCloud
        if CloudFile.isInCloud(source) {
            progress("Téléchargement — \(source.lastPathComponent)")
            do { try CloudFile.download(source, cancellation: CloudFile.Cancellation()) } catch { return .failure(error) }
        }
        let before = CloudFile.size(source)

        // 2. Assez de place pour le .zar dans le dossier de travail ?
        let work = fm.temporaryDirectory.appendingPathComponent("Conversion-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        if let problem = CHDConverter.spaceProblem(for: before, in: work) { return .failure(Failure.message(problem)) }

        // 3. Conversion ; le moteur relit ensuite l'archive en entier avant de répondre
        let output = work.appendingPathComponent(name + ".zar")
        var reason = [CChar](repeating: 0, count: 512)
        let context = Unmanaged.passRetained(ProgressBox {
            progress($0 >= 1 ? "Vérification — \(name)…" : "Conversion ZAR — \(name) : \(Int($0 * 100)) %")
        }).toOpaque()
        defer { Unmanaged<ProgressBox>.fromOpaque(context).release() }
        let converted = source.path.withCString { input in
            output.path.withCString { target in
                api.compress(input, target, { context, fraction in
                    guard let context else { return true }
                    Unmanaged<ProgressBox>.fromOpaque(context).takeUnretainedValue().handler(Double(fraction))
                    return true
                }, context, &reason, UInt32(reason.count))
            }
        }
        guard converted else {
            return .failure(Failure.message("conversion ZAR impossible (\(String(cString: reason))), l'original est conservé."))
        }
        let after = CloudFile.size(output)
        if let problem = CHDConverter.gainProblem(before: before, after: after, format: .zar) { return .failure(Failure.message(problem)) }

        // 4. Le .zar rejoint le dossier du jeu, puis l'original est retiré
        progress("Envoi du .zar — \(name)")
        do { try CloudFile.coordinatedCopy(from: output, to: destination) } catch {
            return .failure(Failure.message("écriture du .zar impossible (\(error.localizedDescription)), l'original est conservé."))
        }
        guard CloudFile.size(destination) == after else {
            CloudFile.coordinatedDelete(destination)
            return .failure(Failure.message("copie du .zar incomplète, l'original est conservé."))
        }
        CloudFile.coordinatedDelete(source)
        return .success((destination, before - after))
    }
}
