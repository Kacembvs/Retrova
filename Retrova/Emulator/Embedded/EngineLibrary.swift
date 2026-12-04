import Foundation

/// Framework d'un moteur intégré, livré dans l'app et chargé à la demande (dlopen), comme les cœurs libretro.
struct EngineLibrary {
    let framework: String
    private let handle: UnsafeMutableRawPointer

    /// Fichier du framework dans l'app, s'il fait partie de cette version
    static func binaryPath(framework: String) -> String? {
        guard let dir = Bundle.main.privateFrameworksPath else { return nil }
        let path = "\(dir)/\(framework).framework/\(framework)"
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    /// Dossier du framework (ses ressources : Sys de Dolphin…)
    static func bundlePath(framework: String) -> String? {
        binaryPath(framework: framework).map { ($0 as NSString).deletingLastPathComponent }
    }

    enum LoadError: Error {
        case missing, failed(String), incomplete(String)

        /// Message pour le joueur (`engine` : « Le moteur PS2 »…)
        func message(engine: String) -> String {
            switch self {
            case .missing: return "\(engine) n'est pas inclus dans cette version de Rétrova."
            case .failed(let detail): return "\(engine) n'a pas pu être chargé : \(detail)"
            case .incomplete(let symbol): return "\(engine) est incomplet (fonction \(symbol) absente)."
            }
        }
    }

    init(framework: String) throws {
        guard let path = Self.binaryPath(framework: framework) else { throw LoadError.missing }
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            throw LoadError.failed(String(cString: dlerror()))
        }
        self.framework = framework
        self.handle = handle
    }

    /// Fonction C exportée par le framework, au type donné
    func symbol<T>(_ name: String, _: T.Type = T.self) throws -> T {
        guard let pointer = dlsym(handle, name) else { throw LoadError.incomplete(name) }
        return unsafeBitCast(pointer, to: T.self)
    }
}
