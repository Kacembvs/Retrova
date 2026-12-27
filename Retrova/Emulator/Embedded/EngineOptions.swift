import Foundation

// MARK: - Toutes les options d'un moteur intégré (ARMSX2, Dolphin)

/// Fichier de configuration d'un moteur intégré, lu pour afficher tous ses réglages
struct EngineINISource {
    /// Numéro du fichier pour le moteur (Dolphin : 0 = Dolphin.ini, 1 = GFX.ini ; ARMSX2 : 0)
    let file: Int32
    let url: URL
    /// Sections affichées (les chemins, les touches, l'interface du moteur ne concernent pas Rétrova)
    let includes: (String) -> Bool
}

/// Libellé et choix connus d'un réglage du moteur ; les autres sont affichés sous leur nom d'origine
struct EngineOptionInfo {
    let title: String
    var options: [SettingOption] = []
}

/// Réglage lu dans la configuration du moteur
struct EngineRawOption: Identifiable {
    let file: Int32
    let section: String
    let key: String
    /// Valeur dans le fichier du moteur
    let fileValue: String
    var id: String { "\(file)|\(section)|\(key)" }
}

/// Lecture d'un fichier .ini : sections dans l'ordre du fichier, clés dans leur ordre
enum EngineINI {
    static func read(_ url: URL) -> [(section: String, entries: [(key: String, value: String)])] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        if url.pathExtension.lowercased() == "yml" { return readYAML(text) }
        var result: [(section: String, entries: [(key: String, value: String)])] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                result.append((String(line.dropFirst().dropLast()), []))
                continue
            }
            guard let eq = line.firstIndex(of: "="), !result.isEmpty else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if url.pathExtension.lowercased() == "toml" { value = tomlValue(value) }
            result[result.count - 1].entries.append((key, value))
        }
        return result
    }
}

extension EngineINI {
    /// config.toml de Xenia : « clé = valeur   # explication », les textes entre guillemets
    static func tomlValue(_ raw: String) -> String {
        if let quote = raw.first, quote == "\"" || quote == "'" {
            return String(raw.dropFirst().prefix { $0 != quote })
        }
        return raw.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
    }

    /// config.yml de RPCS3 : sections emboîtées par retrait, « Clé: valeur ». Une sous-section devient
    /// « Video@@Vulkan », la notation attendue par le moteur ; les listes et blocs vides sont laissés de côté.
    static func readYAML(_ text: String) -> [(section: String, entries: [(key: String, value: String)])] {
        var result: [(section: String, entries: [(key: String, value: String)])] = []
        var path: [(indent: Int, name: String)] = []
        for line in text.components(separatedBy: .newlines) {
            let body = line.trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty, !body.hasPrefix("#"), !body.hasPrefix("-") else { continue }
            let indent = line.prefix { $0 == " " }.count
            path.removeAll { $0.indent >= indent }
            if body.hasSuffix(":") {
                path.append((indent, String(body.dropLast())))
                continue
            }
            guard let colon = body.range(of: ": "), !path.isEmpty else { continue }
            let value = body[colon.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            guard !value.isEmpty, value != "[]", value != "{}", value != "~" else { continue }
            let section = path.map { $0.name }.joined(separator: "@@")
            let entry = (key: String(body[..<colon.lowerBound]), value: value)
            if let index = result.firstIndex(where: { $0.section == section }) { result[index].entries.append(entry) }
            else { result.append((section, [entry])) }
        }
        return result
    }
}

extension EngineSettings {
    private var overridesKey: String { prefix + "raw" }
    private var originalsKey: String { prefix + "raw.origin" }

    /// Valeurs choisies par le joueur dans « Toutes les options » (clé : fichier|section|clé)
    var rawOverrides: [String: String] {
        UserDefaults.standard.dictionary(forKey: overridesKey) as? [String: String] ?? [:]
    }

    /// Valeur du fichier du moteur avant le premier changement du joueur (pour revenir à l'origine)
    private var rawOriginals: [String: String] {
        UserDefaults.standard.dictionary(forKey: originalsKey) as? [String: String] ?? [:]
    }

    /// Tous les réglages des fichiers du moteur, par section (vide tant qu'aucun jeu n'a été lancé)
    func rawSections() -> [(section: String, options: [EngineRawOption])] {
        iniSources.flatMap { source in
            EngineINI.read(source.url).filter { source.includes($0.section) }.map { block in
                (block.section, block.entries.map { EngineRawOption(file: source.file, section: block.section, key: $0.key, fileValue: $0.value) })
            }
        }
        .filter { !$0.options.isEmpty }
    }

    func currentValue(_ option: EngineRawOption) -> String { rawOverrides[option.id] ?? option.fileValue }

    /// Réglage déjà piloté par Rétrova (Réglages › console) : il n'est pas modifiable une seconde fois ici
    func managedTitle(_ option: EngineRawOption) -> String? {
        if let setting = all.first(where: { $0.file == option.file && $0.section == option.section && $0.key == option.key }) {
            return setting.title
        }
        if render(renderFilter).contains(where: { $0.file == option.file && $0.section == option.section && $0.key == option.key }) {
            return "Rendu"
        }
        return nil
    }

    func setRaw(_ option: EngineRawOption, to value: String) {
        var originals = rawOriginals
        if originals[option.id] == nil { originals[option.id] = option.fileValue }
        UserDefaults.standard.set(originals, forKey: originalsKey)
        var overrides = rawOverrides
        overrides[option.id] = value
        UserDefaults.standard.set(overrides, forKey: overridesKey)
    }

    var hasRawChanges: Bool { !rawOverrides.isEmpty }

    /// Retour aux valeurs d'origine du moteur : celles du fichier avant les changements du joueur
    func resetRaw() {
        var restore: [String: String] = [:]
        for (id, value) in rawOriginals { restore[id] = value }
        UserDefaults.standard.removeObject(forKey: originalsKey)
        // Les valeurs d'origine sont réécrites une fois (au prochain lancement ou en direct), puis oubliées
        UserDefaults.standard.set(restore, forKey: overridesKey)
    }

    /// Valeurs « Toutes les options » à envoyer au moteur, avec leur type déduit de la valeur
    var rawValues: [EngineValue] {
        rawOverrides.compactMap { id, value in
            let parts = id.split(separator: "|", maxSplits: 2).map(String.init)
            guard parts.count == 3, let file = Int32(parts[0]) else { return nil }
            return EngineValue(file: file, section: parts[1], key: parts[2], kind: Self.kind(of: value), value: value)
        }
    }

    static func kind(of value: String) -> EngineSetting.Kind {
        if ["true", "false"].contains(value.lowercased()) { return .bool }
        if Int(value) != nil { return .int }
        if Double(value) != nil { return .float }
        return .string
    }

    static func isBool(_ value: String) -> Bool { ["true", "false"].contains(value.lowercased()) }

    /// Écrit un booléen comme le moteur l'écrit lui-même (ARMSX2 : « true », Dolphin : « True »)
    static func boolString(_ on: Bool, like sample: String) -> String {
        let word = on ? "true" : "false"
        return sample.first?.isUppercase == true ? word.capitalized : word
    }
}
