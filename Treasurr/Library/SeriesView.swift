import SwiftUI
import TreasurrKit

/// A show in Sonarr: the show's monitor switch, a search for everything
/// missing, and its seasons, each with its own page.
struct ArrSeriesView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: ArrSeriesModel
    @State private var editing = false
    @State private var deleting = false
    private let title: String?

    init(id: Int, title: String? = nil) {
        _model = State(initialValue: ArrSeriesModel(id: id))
        self.title = title
    }

    var body: some View {
        List {
            if let series = model.series {
                SeriesSections(series: series, model: model)
            } else if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            } else {
                Section {
                    LoadingRow()
                }
            }
        }
        .navigationTitle(model.series?.title ?? title ?? "Show")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let series = model.series {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { editing = true } label: { Label("Edit", systemImage: "pencil") }
                        Button {
                            Task { await model.rescan(app) }
                        } label: {
                            Label("Refresh from TVDB", systemImage: "arrow.clockwise")
                        }
                        Section { TitleLinks(links: series.links) }
                        if app.canDelete {
                            Section {
                                Button(role: .destructive) { deleting = true } label: { Label("Delete…", systemImage: "trash") }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .refreshable { await model.load(app) }
        .task { await model.load(app) }
        .sheet(isPresented: $editing) {
            if let series = model.series {
                EditTitleView(model: EditTitleModel(series)) { outcome in
                    Task { await model.changed(outcome, app) }
                }
            }
        }
        .sheet(isPresented: $deleting) {
            if let series = model.series {
                DeleteTitleSheet(app: .sonarr, title: series.title, size: series.statistics?.sizeOnDisk ?? 0) { files, exclude in
                    await model.delete(files: files, exclude: exclude, app)
                } deleted: {
                    deleting = false
                    dismiss()
                }
                .outcomeToast(model.outcome)
            }
        }
        .outcomeToast(model.outcome)
    }
}

private struct SeriesSections: View {
    let series: ArrSeries
    let model: ArrSeriesModel

    @Environment(AppModel.self) private var app

    var body: some View {
        Section {
            LibraryHeader(
                poster: series.poster, symbol: "tv", title: series.title,
                facts: series.facts + [series.certification].compactMap { $0 }.filter { !$0.isEmpty },
                state: series.episodesState, ratings: series.ratings)
        }
        Section {
            Toggle(isOn: Binding(
                get: { series.isMonitored },
                set: { on in Task { await model.setMonitored(on, app) } }
            )) {
                Label("Monitored", systemImage: "eye")
            }
            .disabled(model.working.contains("series"))
            Button {
                Task { await model.searchSeries(app) }
            } label: {
                Label("Search for missing episodes", systemImage: "magnifyingglass")
            }
            .disabled(model.working.contains("series"))
        }
        Section("Seasons") {
            ForEach(model.seasons) { season in
                NavigationLink {
                    ArrSeasonView(model: model, number: season.number)
                } label: {
                    SeasonRow(season: season)
                }
            }
        }
        if let overview = series.overview, !overview.isEmpty {
            Section("About") {
                Text(overview)
            }
        }
        Section("Details") {
            NavigationLink {
                TitleHistoryView(.sonarr, id: series.id)
            } label: {
                Label("History", systemImage: "clock.arrow.circlepath")
            }
            DetailRow("Next episode", when(series.nextAiring))
            DetailRow("Quality profile", model.options?.profileName(series.qualityProfileId))
            DetailRow("Type", series.seriesType.flatMap(ArrSeriesType.init)?.label)
            DetailRow("New seasons", series.monitorNewItems.map { $0 == "none" ? "Not monitored" : "Monitored" })
            DetailRow("Genres", series.genres.joined(separator: ", "))
            DetailRow("Original language", series.originalLanguage?.name)
            DetailRow("Episode length", series.runtime.flatMap { $0 > 0 ? "\($0) min" : nil })
            DetailRow("Tags", model.options?.tagNames(series.tags).joined(separator: ", "))
            DetailRow("Folder", series.rootFolderPath)
            DetailRow("Size", series.statistics?.sizeOnDisk.flatMap { $0 > 0 ? Format.bytes($0) : nil })
            DetailRow("Added", series.added.flatMap(GatewayDate.parse)?.formatted(date: .abbreviated, time: .omitted))
        }
    }

    private func when(_ text: String?) -> String? {
        text.flatMap(GatewayDate.parse)?.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct SeasonRow: View {
    let season: ArrSeasonGroup

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(season.title)
                if let size = season.sizeOnDisk, size > 0 {
                    Text(Format.bytes(size))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if season.monitored == false {
                Image(systemName: "bookmark.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Not monitored")
            }
            Text("\(season.downloaded)/\(season.episodes.count)")
                .monospacedDigit()
                .foregroundStyle(season.downloaded == season.episodes.count ? Color.green : Color.secondary)
                .accessibilityLabel("\(season.downloaded) of \(season.episodes.count) downloaded")
        }
    }
}

/// A season: its own switch and searches, and its episodes.
struct ArrSeasonView: View {
    let model: ArrSeriesModel
    let number: Int

    @Environment(AppModel.self) private var app
    @State private var deleting = false

    init(model: ArrSeriesModel, number: Int) {
        self.model = model
        self.number = number
    }

    private var season: ArrSeasonGroup? { model.seasons.first { $0.number == number } }

    var body: some View {
        List {
            if let season {
                Section {
                    if let monitored = season.monitored {
                        Toggle(isOn: Binding(
                            get: { monitored },
                            set: { on in Task { await model.setMonitored(season: number, on, app) } }
                        )) {
                            Label("Monitored", systemImage: "eye")
                        }
                        .disabled(model.working.contains("monitor-season-\(number)"))
                    }
                    if number > 0 {
                        Button {
                            Task { await model.searchSeason(number, app) }
                        } label: {
                            Label("Search for the season", systemImage: "magnifyingglass")
                        }
                        .disabled(model.working.contains("season-\(number)"))
                    }
                    NavigationLink {
                        ReleasesView(
                            .season(seriesId: model.id, season: number),
                            title: [model.series?.title, season.title].compactMap { $0 }.joined(separator: " · "))
                    } label: {
                        Label("Pick a release", systemImage: "list.bullet.rectangle")
                    }
                }
                Section {
                    ForEach(season.episodes) { episode in
                        NavigationLink {
                            ArrEpisodeView(model: model, id: episode.id)
                        } label: {
                            EpisodeRow(episode: episode)
                        }
                        .swipeActions(edge: .trailing) {
                            Button {
                                Task { await model.searchEpisode(episode, app) }
                            } label: {
                                Label("Search", systemImage: "magnifyingglass")
                            }
                            .tint(.blue)
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                Task { await model.setMonitored(episode, !episode.isMonitored, app) }
                            } label: {
                                Label(
                                    episode.isMonitored ? "Stop monitoring" : "Monitor",
                                    systemImage: episode.isMonitored ? "bookmark.slash" : "bookmark")
                            }
                            .tint(.indigo)
                        }
                    }
                } footer: {
                    Text("Swipe left to search for an episode, right to monitor it or stop.")
                }
            }
        }
        .navigationTitle(season?.title ?? "Season \(number)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if app.canDelete, let season, season.downloaded > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(role: .destructive) {
                            deleting = true
                        } label: {
                            Label("Delete the season's files…", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .confirmationDialog("Delete this season's files?", isPresented: $deleting, titleVisibility: .visible) {
            if let season {
                Button("Delete and stop monitoring", role: .destructive) { delete(season, unmonitor: true) }
                Button("Delete, and let Sonarr look for others", role: .destructive) { delete(season, unmonitor: false) }
            }
        } message: {
            Text(question)
        }
        .refreshable { await model.load(app) }
        .outcomeToast(model.outcome)
    }

    private var question: String {
        guard let season else { return "" }
        let size = season.sizeOnDisk.map { " (\(Format.bytes($0)))" } ?? ""
        return "\(season.downloaded) episodes\(size) go from the server. This can't be undone."
    }

    private func delete(_ season: ArrSeasonGroup, unmonitor: Bool) {
        Task {
            await model.deleteFiles(
                of: season.episodes, named: season.number == 0 ? "specials" : "season \(season.number)",
                season: season.number, unmonitor: unmonitor, app)
        }
    }
}

private struct EpisodeRow: View {
    let episode: ArrEpisode

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(episode.label)
                    .font(.subheadline)
                    .lineLimit(2)
                if let aired = episode.aired {
                    Text([aired.formatted(date: .abbreviated, time: .omitted), episode.episodeFile?.quality?.name]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !episode.isMonitored {
                Image(systemName: "bookmark.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Not monitored")
            }
            if episode.hasFile == true {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Downloaded")
            }
        }
    }
}

struct ArrEpisodeView: View {
    let model: ArrSeriesModel
    let id: Int

    @Environment(AppModel.self) private var app
    @State private var history: TitleHistoryModel
    @State private var deleting = false

    init(model: ArrSeriesModel, id: Int) {
        self.model = model
        self.id = id
        _history = State(initialValue: TitleHistoryModel(.sonarr, id: model.id, episodeId: id))
    }

    private var episode: ArrEpisode? { model.seasons.lazy.flatMap(\.episodes).first { $0.id == id } }

    var body: some View {
        List {
            if let episode {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(episode.title ?? episode.code)
                            .font(.title3.bold())
                        Text(facts(episode))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let overview = episode.overview, !overview.isEmpty {
                        Text(overview)
                    }
                }
                Section {
                    Toggle(isOn: Binding(
                        get: { episode.isMonitored },
                        set: { on in Task { await model.setMonitored(episode, on, app) } }
                    )) {
                        Label("Monitored", systemImage: "eye")
                    }
                    .disabled(model.working.contains("monitor-\(id)"))
                    Button {
                        Task { await model.searchEpisode(episode, app) }
                    } label: {
                        Label("Search for it now", systemImage: "magnifyingglass")
                    }
                    .disabled(model.working.contains("search-\(id)"))
                    NavigationLink {
                        ReleasesView(
                            .episode(id), title: [model.series?.title, episode.code].compactMap { $0 }.joined(separator: " "))
                    } label: {
                        Label("Pick a release", systemImage: "list.bullet.rectangle")
                    }
                }
                if let file = episode.episodeFile {
                    Section("File") {
                        NavigationLink {
                            FileView(file: file)
                        } label: {
                            FileRow(file: file)
                        }
                        if app.canDelete {
                            Button("Delete this file…", role: .destructive) { deleting = true }
                                .disabled(model.working.contains("series"))
                        }
                    }
                }
            }
            HistorySection(model: history)
        }
        .navigationTitle(episode?.code ?? "Episode")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this file?", isPresented: $deleting, titleVisibility: .visible) {
            if let episode {
                Button("Delete and stop monitoring", role: .destructive) { delete(episode, unmonitor: true) }
                Button("Delete, and let Sonarr look for another", role: .destructive) { delete(episode, unmonitor: false) }
            }
        } message: {
            Text(question)
        }
        .refreshable {
            await model.load(app)
            await history.load(app)
        }
        .task { await history.load(app) }
        .outcomeToast(model.outcome)
    }

    private func facts(_ episode: ArrEpisode) -> String {
        var facts = [episode.code]
        if let aired = episode.aired { facts.append(aired.formatted(date: .abbreviated, time: .shortened)) }
        if let runtime = episode.runtime, runtime > 0 { facts.append("\(runtime) min") }
        return facts.joined(separator: " · ")
    }

    private var question: String {
        guard let episode else { return "" }
        let shared = model.sharing([episode])
        let size = Format.bytes(episode.episodeFile?.size ?? 0)
        guard shared.count > 1 else { return "\(size) goes from the server. This can't be undone." }
        return "The file also holds \(shared.filter { $0.id != id }.map(\.code).joined(separator: ", ")). \(size) goes from the server. This can't be undone."
    }

    private func delete(_ episode: ArrEpisode, unmonitor: Bool) {
        Task {
            await model.deleteFiles(of: [episode], named: episode.code, unmonitor: unmonitor, app)
            await history.load(app)
        }
    }
}
