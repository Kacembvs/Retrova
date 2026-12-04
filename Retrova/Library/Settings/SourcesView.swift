import SwiftUI

// MARK: - Sources de jeux

struct SourcesView: View {
    @EnvironmentObject private var library: GameLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var showPicker = false
    @State private var pickerConsole: Console?

    var body: some View {
        List {
            if library.sources.isEmpty {
                Section {
                    Text("Aucune source pour l'instant. Ajoute ton dossier de ROMs : Rétrova lira les jeux là où ils sont, sans copie.")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(library.sources) { source in
                    SourceRow(source: source)
                }
                .onDelete { offsets in
                    offsets.map { library.sources[$0] }.forEach { library.unlink($0.url) }
                }
            } header: {
                Text("Sources liées")
            } footer: {
                Text("Glisse vers la gauche pour retirer une source : tes fichiers ne sont pas touchés, ils disparaissent seulement de Rétrova.")
            }

            Section {
                Button { pickerConsole = nil; showPicker = true } label: {
                    Label("Lier toute ma collection (consoles reconnues)", systemImage: "link.badge.plus")
                }
                Menu {
                    ForEach(Console.allCases.filter(\.available)) { console in
                        Button(console.name) { pickerConsole = console; showPicker = true }
                    }
                } label: {
                    Label("Ajouter un dossier pour une console…", systemImage: "folder.badge.plus")
                }
            }

            let hidden = Array(library.hiddenFolders).sorted()
            if !hidden.isEmpty {
                Section {
                    ForEach(hidden, id: \.self) { path in
                        HStack {
                            Image(systemName: "eye.slash").foregroundStyle(.secondary)
                            Text(FolderName.display(URL(fileURLWithPath: path).lastPathComponent))
                            Spacer()
                            Button("Afficher") { library.setHidden(false, folder: URL(fileURLWithPath: path)) }
                                .buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Dossiers masqués")
                }
            }
        }
        .navigationTitle("Mes sources de jeux")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { library.link(url, console: pickerConsole) }
        }
    }
}

struct SourceRow: View {
    let source: LinkedSource
    @EnvironmentObject private var library: GameLibrary

    private var gameCount: Int {
        let path = source.url.standardizedFileURL.path
        return library.games.filter { $0.isLinked && ($0.url.standardizedFileURL.path == path || $0.url.standardizedFileURL.path.hasPrefix(path + "/")) }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: source.isFile ? "doc.fill" : (source.console == nil ? "rectangle.stack.fill" : "folder.fill"))
                    .font(.title3)
                    .foregroundStyle(DS.Palette.accent)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.name).font(.headline)
                    Text("\(source.kindLabel) · \(gameCount) jeu\(gameCount > 1 ? "x" : "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !source.isFile {
                Menu {
                    Button("Reconnaissance automatique des consoles") { library.setConsole(nil, for: source) }
                    ForEach(Console.allCases.filter(\.available)) { console in
                        Button("Tout pour \(console.name)") { library.setConsole(console, for: source) }
                    }
                } label: {
                    Label(source.console.map { "Console : \($0.name)" } ?? "Console : automatique", systemImage: "slider.horizontal.3")
                        .font(.subheadline)
                }
            }
            Button(role: .destructive) { library.unlink(source.url) } label: {
                Label("Retirer cette source", systemImage: "link.badge.minus").font(.subheadline)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }
}
