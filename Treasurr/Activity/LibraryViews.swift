import SwiftUI
import TreasurrKit

/// A movie in Radarr: is there a file, the monitor switch, and a search button.
struct ArrMovieView: View {
    @Environment(AppModel.self) private var app
    @State private var model: ArrMovieModel
    /// The name the link knew, until Radarr answers (no "Movie" flash).
    private let title: String?

    init(id: Int, title: String? = nil) {
        _model = State(initialValue: ArrMovieModel(id: id))
        self.title = title
    }

    var body: some View {
        List {
            if let movie = model.movie {
                Section {
                    LibraryHeader(
                        poster: movie.poster, symbol: "film", title: movie.title,
                        facts: movie.facts,
                        state: movie.fileState)
                }
                Section {
                    Toggle(isOn: Binding(
                        get: { movie.isMonitored },
                        set: { on in Task { await model.setMonitored(on, app) } }
                    )) {
                        Label("Monitored", systemImage: "eye")
                    }
                    .disabled(model.working)
                    Button {
                        Task { await model.search(app) }
                    } label: {
                        Label("Search for it now", systemImage: "magnifyingglass")
                    }
                    .disabled(model.working)
                } footer: {
                    Text("Radarr downloads monitored movies when a release turns up. Searching asks the indexers right away.")
                }
                if let overview = movie.overview, !overview.isEmpty {
                    Section("About") {
                        Text(overview)
                    }
                }
            } else if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            } else {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
            }
        }
        .navigationTitle(model.movie?.title ?? title ?? "Movie")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load(app) }
        .task { await model.load(app) }
        .outcomeToast(model.outcome)
    }
}

/// A show in Sonarr: the show's monitor switch, a search for everything
/// missing, and every season's episodes with their own switches and searches.
struct ArrSeriesView: View {
    @Environment(AppModel.self) private var app
    @State private var model: ArrSeriesModel
    private let title: String?

    init(id: Int, title: String? = nil) {
        _model = State(initialValue: ArrSeriesModel(id: id))
        self.title = title
    }

    var body: some View {
        List {
            if let series = model.series {
                Section {
                    LibraryHeader(
                        poster: series.poster, symbol: "tv", title: series.title,
                        facts: series.facts,
                        state: series.episodesState)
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
                } footer: {
                    Text("Swipe an episode to search for it. Season monitoring stays in Sonarr; episodes can be switched here.")
                }
                ForEach(model.seasons) { season in
                    Section {
                        ForEach(season.episodes) { episode in
                            EpisodeRow(episode: episode, working: model.working.contains("monitor-\(episode.id)")) { on in
                                Task { await model.setMonitored(episode, on, app) }
                            }
                            .swipeActions(edge: .trailing) {
                                Button {
                                    Task { await model.searchEpisode(episode, app) }
                                } label: {
                                    Label("Search", systemImage: "magnifyingglass")
                                }
                                .tint(.blue)
                            }
                        }
                    } header: {
                        HStack {
                            Text(season.title)
                            Text("\(season.downloaded)/\(season.episodes.count)")
                                .foregroundStyle(.secondary)
                            Spacer()
                            if season.number > 0 {
                                Button {
                                    Task { await model.searchSeason(season.number, app) }
                                } label: {
                                    // A full-size target that doesn't move when it
                                    // turns into a spinner.
                                    Group {
                                        if model.working.contains("season-\(season.number)") {
                                            ProgressView()
                                        } else {
                                            Label("Search", systemImage: "magnifyingglass")
                                                .labelStyle(.iconOnly)
                                        }
                                    }
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Search \(season.title)")
                            }
                        }
                    }
                }
            } else if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            } else {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
            }
        }
        .navigationTitle(model.series?.title ?? title ?? "Show")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load(app) }
        .task { await model.load(app) }
        .outcomeToast(model.outcome)
    }
}

private struct LibraryHeader: View {
    let poster: String?
    let symbol: String
    let title: String
    let facts: [String]
    let state: MediaState?

    var body: some View {
        HStack(spacing: 14) {
            PosterImage(path: poster, symbol: symbol)
                .frame(width: 80, height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.title3.bold())
                    .lineLimit(3)
                if !facts.isEmpty {
                    Text(facts.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let state {
                    StateBadge(state: state, lineLimit: nil)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct EpisodeRow: View {
    let episode: ArrEpisode
    let working: Bool
    let setMonitored: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(episode.label)
                    .font(.subheadline)
                    .lineLimit(2)
                if let aired = episode.aired {
                    Text(aired.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if episode.hasFile == true {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Downloaded")
            }
            if working {
                ProgressView()
            }
            Toggle(
                "Monitored",
                isOn: Binding(get: { episode.isMonitored }, set: { setMonitored($0) })
            )
            .labelsHidden()
            .disabled(working)
        }
    }
}
