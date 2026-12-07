import Foundation
import SwiftUI

@MainActor
final class GameLibrary: ObservableObject {

    @Published private(set) var games: [Game] = []
    @Published private(set) var hasBIOS = false
    @Published private(set) var ps1BIOS: [String] = []
    /// Change à chaque relecture des BIOS : les pastilles « BIOS OK » se mettent à jour
    @Published private(set) var biosRevision = 0
    @Published var lastImportMessage: String?

    /// Sources de jeux liées (accès ouvert), jamais copiées
    @Published private(set) var sources: [LinkedSource] = []
    var linkedFolders: [URL] { sources.map(\.url) }
    /// Jeu en cours de préparation (téléchargement iCloud, extraction) avant lancement
    /// Écrit par GameLibrary+Launch.swift
    @Published internal(set) var preparing: PreparingGame?
    var preparingCancellation: CloudFile.Cancellation?

    struct PreparingGame: Equatable {
        var title: String
        var detail: String
        var fraction: Double?
    }

    /// Dossiers masqués par l'utilisateur (appui long › Masquer ce dossier)
    @Published private(set) var hiddenFolders: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "retrova.hiddenFolders") ?? [])

    init() {
        Storage.prepare()
        // Clés du scraper déposées dans BIOS › cles-scraper.txt
        ScraperKeysFile.importKeys()
        sources = LinkedFolders.restore()
        loadIndex()
        refresh()
    }

    /// Jeux par console (évite de refiltrer des milliers de jeux à chaque affichage)
    @Published private(set) var gamesByConsole: [Console: [Game]] = [:]
    @Published private(set) var isScanning = false
    private var scanRunning = false
    private var scanPending = false
    /// Une relecture complète a été demandée (faite à la prochaine analyse)
    private var fullScanPending = false
    private var scanCompletions: [() -> Void] = []

    /// Publie une nouvelle liste de jeux (seul point d'écriture de `games`)
    func publish(_ list: [Game]) {
        // Rien n'a changé : on ne touche à rien, l'écran ne se recalcule pas
        guard list != games else { return }
        games = list
        gamesByConsole = Dictionary(grouping: list, by: \.console)
        uniqueCache.removeAll()
        listingCache.removeAll()
        gamesByKey = nil
        // Fiches et médias (gamelist.xml, downloaded_media) lus d'avance, hors du fil principal
        GameMetadataStore.shared.prepare(list)
    }

    func games(for console: Console) -> [Game] { gamesByConsole[console] ?? [] }

    /// Consoles affichées : seulement celles qui ont des jeux, chacune séparément, dans l'ordre de `Console`
    var consolesWithGames: [Console] { Console.allCases.filter { !games(for: $0).isEmpty } }

    // MARK: Listes prêtes à afficher (calculées une fois, gardées jusqu'au prochain changement)

    private var uniqueCache: [Console: [Game]] = [:]
    private var listingCache: [String: FolderListing] = [:]
    private var gamesByKey: [String: Game]?

    struct FolderListing {
        let folders: [FolderNode]
        let games: [Game]
    }

    /// Tous les jeux d'une console, triés A→Z, sans les doublons (même titre, même taille)
    func uniqueGames(for console: Console) -> [Game] {
        if let cached = uniqueCache[console] { return cached }
        var seen = Set<String>()
        let list = games(for: console)
            .filter { seen.insert("\($0.title.lowercased())|\($0.size)").inserted }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        uniqueCache[console] = list
        return list
    }

    /// Contenu d'un dossier (nil = racine de la console)
    func listing(for console: Console, folder: String?) -> FolderListing {
        let key = console.rawValue + "|" + (folder ?? "")
        if let cached = listingCache[key] { return cached }
        let contents = FolderNode.contents(of: folder, games: games(for: console), internalName: "Dans Rétrova")
        let listing = FolderListing(folders: contents.folders, games: contents.games)
        listingCache[key] = listing
        return listing
    }

    /// Dossier parent dans le fil d'Ariane (nil = racine)
    func parentFolder(of path: String, console: Console) -> String? {
        let trail = FolderNode.trail(to: path, games: games(for: console), internalName: "")
        return trail.count > 1 ? trail[trail.count - 2].path : nil
    }

    func game(forKey key: String) -> Game? {
        if gamesByKey == nil {
            var map: [String: Game] = [:]
            for game in games where map[game.key] == nil { map[game.key] = game }
            gamesByKey = map
        }
        return gamesByKey?[key]
    }

    /// Dernière analyse terminée : évite de tout relire à chaque retour dans l'app
    private var lastScan: Date?
    /// Délai minimal entre deux analyses automatiques (au retour dans l'app)
    static let automaticRescanInterval: TimeInterval = 15 * 60

    /// Retour dans l'app : on ne relit les dossiers que si la dernière analyse date un peu
    func refreshIfStale() {
        hasBIOS = Storage.hasBIOS
        ps1BIOS = Storage.ps1BIOSFiles
        biosRevision += 1
        if scanRunning { return }
        if let lastScan, Date().timeIntervalSince(lastScan) < Self.automaticRescanInterval { return }
        refresh()
    }

    /// Bibliothèque mémorisée : affichée tout de suite au lancement, puis mise à jour en arrière-plan
    nonisolated private static var indexURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("bibliotheque-v2.json")
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: Self.indexURL),
              let list = try? JSONDecoder().decode([Game].self, from: data) else { return }
        publish(list)
    }

    /// Relit les sources en arrière-plan. Les dossiers inchangés depuis la dernière fois ne sont pas
    /// relus (une simple date à vérifier) : après la première analyse, c'est quasi instantané.
    /// `full` : relecture complète de tous les dossiers (bouton « Actualiser », geste tirer pour actualiser).
    func refresh(full: Bool = false, then completion: (() -> Void)? = nil) {
        hasBIOS = Storage.hasBIOS
        ps1BIOS = Storage.ps1BIOSFiles
        biosRevision += 1
        if let completion { scanCompletions.append(completion) }
        if full { fullScanPending = true }
        if scanRunning { scanPending = true; return }
        let full = fullScanPending
        fullScanPending = false
        scanRunning = true
        isScanning = true
        let sources = self.sources
        let hidden = hiddenFolders
        let showPartial = games.isEmpty
        Task.detached(priority: .utility) {
            let report: @Sendable ([Game]) -> Void = { partial in
                Task { @MainActor in
                    self.progressText = "Analyse de tes dossiers… \(partial.count) jeux trouvés"
                    if showPartial { self.publish(partial) }
                }
            }
            let list = LibraryIndexer.scanAll(sources: sources, hidden: hidden, full: full, report: report)
            if let data = try? JSONEncoder().encode(list) { try? data.write(to: Self.indexURL, options: .atomic) }
            await MainActor.run {
                self.publish(list)
                self.lastScan = Date()
                self.scanRunning = false
                self.isScanning = false
                if self.progressText?.hasPrefix("Analyse") == true { self.progressText = nil }
                let completions = self.scanCompletions
                self.scanCompletions = []
                completions.forEach { $0() }
                if self.scanPending {
                    self.scanPending = false
                    self.refresh()
                }
            }
        }
    }

    // MARK: Sources liées (sans copie)

    /// Actualiser en attendant la fin (geste « tirer pour actualiser »)
    func refreshFully() async {
        await withCheckedContinuation { continuation in
            refresh(full: true) { continuation.resume() }
        }
    }

    /// Lie une collection complète (console = nil) ou un dossier / un jeu pour une console précise
    func link(_ url: URL, console requested: Console? = nil, quiet: Bool = false) {
        // Un dossier qui contient plusieurs dossiers de consoles (psx, snes…) est une collection complète,
        // même choisi depuis la page d'une console
        var console = requested
        if requested != nil {
            let started = url.startAccessingSecurityScopedResource()
            if Console.forFolder(named: url.lastPathComponent) == nil, LinkedFolders.consoleFolders(in: url).count >= 2 { console = nil }
            if started { url.stopAccessingSecurityScopedResource() }
        }
        guard LinkedFolders.add(url, console: console) else {
            lastImportMessage = "Impossible d'accéder à « \(url.lastPathComponent) »."
            return
        }
        sources = LinkedFolders.sources
        guard !quiet, let source = sources.first(where: { $0.id == url.standardizedFileURL.path }) else { refresh(); return }
        refresh { [weak self] in
            guard let self else { return }
            let mapping = LinkedFolders.consoleFolders(in: source)
            var lines: [String] = []
            for (console, dir) in mapping {
                let path = dir.standardizedFileURL.path
                let count = self.games(for: console).filter { $0.isLinked && $0.consoleRoot.standardizedFileURL.path.hasPrefix(path) }.count
                let suffix = console.available ? "\(count) jeu\(count > 1 ? "x" : "")" : "console pas encore disponible"
                lines.append(source.console == nil ? "• \(dir.lastPathComponent) → \(console.name) : \(suffix)" : "• \(console.name) : \(suffix)")
            }
            var message: String
            if source.isFile {
                message = "« \(source.name) » ajouté à \(source.console?.name ?? "ta bibliothèque"), sans copie."
            } else if mapping.isEmpty {
                message = "Aucun dossier de console reconnu dans « \(source.name) ».\n\nNoms reconnus : dreamcast, psx, ps2, snes, megadrive, gba, gb, gbc, neogeo, fbneo, arcade… Tu peux aussi l'attribuer à une console dans Réglages › Mes sources de jeux."
            } else {
                message = "« \(source.name) » ajouté. Les jeux restent où ils sont, rien n'est copié.\n\n" + lines.joined(separator: "\n")
                if source.console == nil {
                    let unknown = LinkedFolders.unknownFolders(in: source.url).filter { !LinkedFolders.isIgnoredFolder($0) }
                    if !unknown.isEmpty { message += "\n\nPas (encore) gérés : " + unknown.prefix(30).joined(separator: ", ") + (unknown.count > 30 ? "…" : "") }
                }
            }
            self.lastImportMessage = message
        }
    }

    func unlink(_ url: URL) {
        LinkedFolders.remove(url)
        sources = LinkedFolders.sources
        refresh()
    }

    func setConsole(_ console: Console?, for source: LinkedSource) {
        LinkedFolders.setConsole(console, for: source.url)
        sources = LinkedFolders.sources
        refresh()
    }

    func setHidden(_ hidden: Bool, folder: URL) {
        let path = folder.standardizedFileURL.path
        if hidden { hiddenFolders.insert(path) } else { hiddenFolders.remove(path) }
        UserDefaults.standard.set(Array(hiddenFolders), forKey: "retrova.hiddenFolders")
        refresh()
    }


    /// Écrits par GameLibrary+Import.swift
    @Published internal(set) var isImporting = false
    @Published internal(set) var progressText: String?
}
