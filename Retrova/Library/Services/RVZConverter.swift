import Foundation

/// Conversion des disques GameCube / Wii en RVZ, le format compressé sans perte de Dolphin.
/// Même démarche que le CHD : dossier de travail, vérification complète, puis remplacement de l'original.
enum RVZConverter {
    private final class ProgressBox {
        let handler: (Double) -> Void
        init(_ handler: @escaping (Double) -> Void) { self.handler = handler }
    }

    /// Appelle une fonction de conversion / vérification de Dolphin avec un suivi de progression Swift
    private static func run(_ onProgress: @escaping (Double) -> Void,
                            _ body: (GCKit.Progress, UnsafeMutableRawPointer) -> Bool) -> Bool {
        let context = Unmanaged.passRetained(ProgressBox(onProgress)).toOpaque()
        defer { Unmanaged<ProgressBox>.fromOpaque(context).release() }
        return body({ fraction, context in
            guard let context else { return true }
            Unmanaged<ProgressBox>.fromOpaque(context).takeUnretainedValue().handler(Double(fraction))
            return true
        }, context)
    }

    /// Un jeu d'un dossier lié devient un .rvz à la même place ; renvoie le .rvz et les octets gagnés.
    static func convertInPlace(_ game: Game, progress: @escaping (String) -> Void) -> Swift.Result<(URL, Int64), Error> {
        typealias Failure = CHDConverter.InPlaceError
        guard let api = GCKit.api else { return .failure(Failure.message(GCKit.loadError ?? "moteur GameCube / Wii absent.")) }
        let fm = FileManager.default
        let source = game.url
        let name = source.deletingPathExtension().lastPathComponent
        let destination = source.deletingLastPathComponent().appendingPathComponent(name + ".rvz")
        if CloudFile.exists(destination) { return .failure(Failure.message("un \(name).rvz existe déjà à côté.")) }

        // 1. Récupérer le disque depuis iCloud
        let cancellation = CloudFile.Cancellation()
        if CloudFile.isInCloud(source) {
            progress("Téléchargement — \(source.lastPathComponent)")
            do { try CloudFile.download(source, cancellation: cancellation) } catch { return .failure(error) }
        }
        let before = CloudFile.size(source)

        // 2. Assez de place pour le .rvz dans le dossier de travail ?
        let work = fm.temporaryDirectory.appendingPathComponent("Conversion-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        if let free = try? work.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free < before + CHDConverter.spaceMargin {
            return .failure(Failure.message("pas assez de place sur l'iPhone (il faut environ \(ByteCountFormatter.string(fromByteCount: before, countStyle: .file)) de libre)."))
        }

        // 3. Conversion puis vérification complète (le RVZ relu doit redonner exactement le disque d'origine)
        let output = work.appendingPathComponent(name + ".rvz")
        let converted = run({ progress("Conversion RVZ — \(name) : \(Int($0 * 100)) %") }) { callback, context in
            source.path.withCString { input in output.path.withCString { api.convertRVZ(input, $0, callback, context) } }
        }
        guard converted else { return .failure(Failure.message("conversion RVZ impossible, l'original est conservé.")) }
        let identical = run({ progress("Vérification — \(name) : \(Int($0 * 100)) %") }) { callback, context in
            source.path.withCString { input in output.path.withCString { api.verifyRVZ(input, $0, callback, context) } }
        }
        guard identical else { return .failure(Failure.message("vérification échouée, l'original est conservé.")) }

        // 4. Le .rvz rejoint le dossier lié, puis l'original est retiré
        progress("Envoi du .rvz — \(name)")
        do { try CloudFile.coordinatedCopy(from: output, to: destination) } catch {
            return .failure(Failure.message("écriture du .rvz impossible (\(error.localizedDescription)), l'original est conservé."))
        }
        let after = CloudFile.size(output)
        guard CloudFile.size(destination) == after else {
            CloudFile.coordinatedDelete(destination)
            return .failure(Failure.message("copie du .rvz incomplète, l'original est conservé."))
        }
        CloudFile.coordinatedDelete(source)
        return .success((destination, before - after))
    }
}
