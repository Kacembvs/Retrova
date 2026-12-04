import Foundation

// MARK: - Feuilles de disque (.cue / .gdi) et leurs pistes

enum DiscSheet {
    static let sheetExtensions: Set<String> = ["cue", "gdi"]
    static let trackExtensions: Set<String> = ["bin", "raw", "img", "iso", "wav"]

    /// Noms des fichiers de pistes cités par un .cue ou un .gdi
    static func referencedFiles(in sheet: URL) -> [String] {
        guard let data = try? Data(contentsOf: sheet),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return [] }
        var names: [String] = []
        let ext = sheet.pathExtension.lowercased()
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if ext == "cue" {
                guard line.uppercased().hasPrefix("FILE ") else { continue }
                let rest = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if rest.hasPrefix("\""), let close = rest.dropFirst().firstIndex(of: "\"") {
                    names.append(String(rest[rest.index(after: rest.startIndex)..<close]))
                } else if let first = rest.split(separator: " ").first {
                    names.append(String(first))
                }
            } else {
                // GDI : « n° lba type taille fichier offset », le nom peut être entre guillemets
                if let q1 = line.firstIndex(of: "\""), let q2 = line[line.index(after: q1)...].firstIndex(of: "\"") {
                    names.append(String(line[line.index(after: q1)..<q2]))
                } else {
                    let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                    if parts.count >= 6 { names.append(String(parts[4])) }
                }
            }
        }
        return names.map { ($0 as NSString).lastPathComponent }
    }

    static func missingFiles(for game: URL) -> [String] {
        guard sheetExtensions.contains(game.pathExtension.lowercased()) else { return [] }
        let dir = game.deletingLastPathComponent()
        // Une piste encore dans iCloud (« .Track 02.bin.icloud ») compte comme présente
        let present = Set(((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).map {
            CloudFile.realURL(URL(fileURLWithPath: $0)).lastPathComponent.lowercased()
        })
        return referencedFiles(in: game).filter { !present.contains($0.lowercased()) }
    }
}
