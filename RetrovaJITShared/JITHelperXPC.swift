import Foundation

// Dialogue entre Rétrova et son extension d'aide au JIT (RetrovaJIT.appex).
// Un processus ne peut pas s'attacher un débogueur à lui-même : l'extension tourne dans un processus
// à part, s'attache à Rétrova par le VPN local (StikJIT) et sert les demandes de zones JIT du script
// universal.js tant que Rétrova tourne. Ce fichier est compilé dans les deux cibles.

/// Clé de l'élément d'extension qui porte l'adresse XPC ouverte par Rétrova
let RetrovaJITEndpointKey = "RetrovaJITEndpoint"

/// Ce que Rétrova demande à l'extension
@objc(RetrovaJITHelperProtocol)
protocol RetrovaJITHelperProtocol {
    /// Prépare l'iPhone (image développeur), puis attache le débogueur à `pid` avec le script universal.js.
    /// Bloque côté extension tant que Rétrova utilise le JIT ; `finished` arrive à la fin ou en cas d'échec.
    func enableJIT(pid: Int32, pairingData: Data, forceScript: Bool)
    /// Vérifie que tout est prêt (VPN joignable, image développeur montée) sans activer le JIT
    func prepare(pairingData: Data)
    /// Efface l'image développeur gardée en cache (elle sera retéléchargée)
    func resetDeveloperDiskImage()
}

/// Ce que l'extension renvoie à Rétrova
@objc(RetrovaJITHostProtocol)
protocol RetrovaJITHostProtocol {
    /// Étape en cours (fraction de 0 à 1, ou négative si inconnue)
    func stage(_ text: String, fraction: Double)
    func log(_ line: String)
    /// Résultat de `prepare` : « ready », « unreachable » ou « failed » ; txm : 1, 0 ou nil (inconnu)
    func prepared(_ status: String, reason: String?, txm: NSNumber?)
    /// Fin de `enableJIT` (ok = le script s'est terminé normalement)
    func finished(_ ok: Bool, error: String?)
    func resetDone(_ ok: Bool, error: String?)
}
