import SwiftUI

/// Grande fenêtre de scraping, comme ES-DE : le jeu en cours avec sa jaquette qui vient d'arriver, ses
/// informations et la source de chacune, la progression, et la liste des jeux déjà passés. « Arrière-plan »
/// la cache (la pastille reste en haut de l'écran) ; à la fin, un récapitulatif et « Fermer ».
struct ScraperProgressView: View {
    @ObservedObject var scraper: ScraperService
    @AppStorage(InterfacePreference.linearScheme) private var schemeName = "dark"

    private var palette: LinearPalette { .named(schemeName) }
    private let panel = Color(white: 0x30 / 255)
    private let label = Color(white: 0xAB / 255)

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                Color.black.opacity(0.75).ignoresSafeArea()
                VStack(spacing: 0) {
                    header
                    Rectangle().fill(palette.primary.opacity(0.85)).frame(height: 1.5)
                    if landscape {
                        HStack(alignment: .top, spacing: DS.Spacing.lg) {
                            gamePanel.frame(maxWidth: .infinity)
                            historyList.frame(width: min(300, geo.size.width * 0.3))
                        }
                        .padding(DS.Spacing.lg)
                    } else {
                        VStack(spacing: DS.Spacing.md) {
                            gamePanel
                            historyList.frame(maxHeight: geo.size.height * 0.22)
                        }
                        .padding(DS.Spacing.md)
                    }
                    Spacer(minLength: 0)
                    buttons
                }
                .frame(maxWidth: 1000, maxHeight: geo.size.height * (landscape ? 0.92 : 0.9))
                .background(palette.background)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(white: 0x54 / 255), lineWidth: 1))
                .padding(DS.Spacing.md)
            }
        }
        .accessibilityAddTraits(.isModal)
    }

    // MARK: En-tête et progression

    private var header: some View {
        VStack(spacing: 6) {
            HStack {
                Text(scraper.running ? "SCRAPING EN COURS" : "SCRAPING TERMINÉ")
                    .font(.system(size: 17, weight: .light)).tracking(2)
                Spacer()
                Text("\(scraper.done) / \(scraper.total)").font(.system(size: 17, weight: .light)).monospacedDigit()
            }
            .foregroundStyle(palette.primary)
            ProgressView(value: Double(scraper.done), total: Double(max(1, scraper.total)))
                .tint(palette.primary)
            HStack {
                Text("\(scraper.found) trouvé\(scraper.found > 1 ? "s" : "")")
                Spacer()
                Text("Ordre : " + ScraperService.sourceOrder.joined(separator: " › "))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.system(size: 13, weight: .light))
            .foregroundStyle(palette.secondary)
        }
        .padding(DS.Spacing.md)
    }

    // MARK: Jeu en cours

    @ViewBuilder
    private var gamePanel: some View {
        if let event = scraper.current {
            HStack(alignment: .top, spacing: DS.Spacing.md) {
                // .id : une vue neuve à chaque jeu, sinon la jaquette du jeu précédent reste affichée
                BareCover(game: event.game)
                    .id(event.game.key)
                    .frame(width: 150, height: 200)
                VStack(alignment: .leading, spacing: 6) {
                    Text(event.metadata?.title ?? event.game.title)
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(palette.primary)
                        .lineLimit(2)
                    Text(event.step)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(event.found ? DS.Palette.success : palette.secondary)
                    infoGrid(event.metadata)
                    if let summary = event.metadata?.summary {
                        Text(summary)
                            .font(.system(size: 13, weight: .light))
                            .foregroundStyle(palette.secondary)
                            .lineLimit(4)
                        sourceTag(event.metadata?.origin("summary"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .animation(.easeInOut(duration: 0.2), value: event.game.id)
        } else {
            Text(scraper.running ? "Préparation…" : (scraper.lastRunSummary ?? ""))
                .font(.system(size: 17, weight: .light))
                .foregroundStyle(palette.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    private func infoGrid(_ meta: GameMetadata?) -> some View {
        let fields: [(String, String, String?)] = [
            ("Note", "rating", meta?.ratingDisplay), ("Sortie", "releaseDate", meta?.releaseDisplay),
            ("Joueurs", "players", meta?.players), ("Genre", "genre", meta?.genre),
            ("Développeur", "developer", meta?.developer), ("Éditeur", "publisher", meta?.publisher)
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)],
                         spacing: 4) {
            ForEach(fields, id: \.1) { title, field, value in
                VStack(spacing: 2) {
                    Text(title).font(.system(size: 11, weight: .light)).foregroundStyle(label)
                    Text(value ?? "—").font(.system(size: 13, weight: .light)).foregroundStyle(palette.primary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    sourceTag(value == nil ? nil : meta?.origin(field))
                }
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(panel)
            }
        }
    }

    @ViewBuilder
    private func sourceTag(_ source: String?) -> some View {
        Text(source ?? " ")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color(white: 0x99 / 255))
    }

    // MARK: Jeux déjà passés

    private var historyList: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(scraper.history) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: line.found ? "checkmark" : "xmark")
                            .foregroundStyle(line.found ? DS.Palette.success : DS.Palette.danger)
                            .font(.system(size: 11, weight: .semibold))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(line.title).font(.system(size: 13, weight: .light)).foregroundStyle(palette.primary).lineLimit(1)
                            if !line.sources.isEmpty {
                                Text(line.sources.joined(separator: ", "))
                                    .font(.system(size: 10, weight: .light)).foregroundStyle(palette.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Boutons

    private var buttons: some View {
        HStack(spacing: DS.Spacing.lg) {
            if scraper.running {
                Button { scraper.showPanel = false } label: { Label("Arrière-plan", systemImage: "b.circle.fill") }
                Button(role: .destructive) { scraper.cancel() } label: { Label("Arrêter", systemImage: "stop.circle") }
            } else {
                Button { scraper.showPanel = false } label: { Label("Fermer", systemImage: "a.circle.fill") }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 16, weight: .light))
        .foregroundStyle(palette.primary)
        .frame(maxWidth: .infinity)
        .frame(height: 50)
        .background(Color.black)
    }
}
