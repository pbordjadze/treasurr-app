import SwiftUI
import TreasurrKit

/// Activity (A1-8): the Arr download queues, qBittorrent's torrents with
/// pause/resume/recheck/reannounce, what's missing, with search buttons, and
/// what was watched recently.
/// The open list refreshes while it's on screen: every 15 seconds, or once a
/// minute for Watched, which the gateway serves from its cache.
struct ActivityView: View {
    enum Segment: String, CaseIterable, Identifiable {
        case downloads
        case torrents
        case missing
        case history
        case watched

        var id: String { rawValue }

        var label: String {
            switch self {
            case .downloads: "Downloads"
            case .torrents: "Torrents"
            case .missing: "Missing"
            case .history: "History"
            case .watched: "Watched"
            }
        }

        var systemImage: String {
            switch self {
            case .downloads: "arrow.down.circle"
            case .torrents: "arrow.up.arrow.down.circle"
            case .missing: "magnifyingglass.circle"
            case .history: "clock.arrow.circlepath"
            case .watched: "play.circle"
            }
        }
    }

    @State private var segment: Segment = .downloads
    @State private var downloads = DownloadsModel()
    @State private var torrents = TorrentsModel()
    @State private var missing = MissingModel()
    @State private var history = ArrHistoryModel()
    @State private var watched = PlaysModel()

    var body: some View {
        NavigationStack {
            Group {
                switch segment {
                case .downloads:
                    DownloadsList(model: downloads)
                case .torrents:
                    TorrentsList(model: torrents)
                case .missing:
                    MissingList(model: missing)
                case .history:
                    HistoryList(model: history)
                case .watched:
                    WatchedList(model: watched)
                }
            }
            // The title is the list on screen; tap it to switch lists.
            .navigationTitle(segment.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarTitleMenu {
                Picker("Show", selection: $segment) {
                    ForEach(Segment.allCases) { segment in
                        Label(segment.label, systemImage: segment.systemImage).tag(segment)
                    }
                }
            }
            .noteButton(screen: "activity")
        }
    }
}

/// How often the open Activity list refreshes. Passthrough calls do reach the
/// upstreams, so only the visible list polls, and only while the app is active.
enum ActivityRefresh {
    static let interval: Duration = .seconds(15)
}

// MARK: - Downloads

struct DownloadsList: View {
    let model: DownloadsModel

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    init(model: DownloadsModel) {
        self.model = model
    }

    var body: some View {
        @Bindable var model = model
        List {
            if app.needsRepair {
                ListRepairBanner()
            }
            if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            }
            // After a failed load with nothing to show, the error says it all:
            // "Nothing downloading" might not be true.
            if model.items.isEmpty, model.error == nil {
                Section {
                    if model.loaded {
                        ContentUnavailableView(
                            "Nothing downloading", systemImage: "checkmark.circle",
                            description: Text("Radarr and Sonarr have nothing in their queues."))
                    } else {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }
            } else if !model.items.isEmpty {
                Section {
                    ForEach(model.items) { item in
                        NavigationLink {
                            DownloadDetailView(item: item, model: model)
                        } label: {
                            DownloadRow(item: item, working: model.working.contains(item.id))
                        }
                        .swipeActions(edge: .trailing) {
                            if item.torrentHash != nil {
                                Button {
                                    Task { await model.togglePause(item, app) }
                                } label: {
                                    Label(item.isPaused ? "Resume" : "Pause", systemImage: item.isPaused ? "play.fill" : "pause.fill")
                                }
                                .tint(item.isPaused ? .green : .orange)
                            }
                        }
                        .contextMenu {
                            if item.torrentHash != nil {
                                Button {
                                    Task { await model.togglePause(item, app) }
                                } label: {
                                    Label(item.isPaused ? "Resume download" : "Pause download", systemImage: item.isPaused ? "play.fill" : "pause.fill")
                                }
                            }
                        }
                    }
                } header: {
                    Text(summary)
                }
            }
        }
        .animation(.default, value: model.items.map(\.id))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort", selection: $model.order) {
                        ForEach(DownloadsModel.Order.allCases) { Text($0.label).tag($0) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("Sort")
            }
        }
        .refreshable { await model.refresh(app) }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await model.refresh(app)
                try? await Task.sleep(for: ActivityRefresh.interval)
            }
        }
        .outcomeToast(model.outcome)
    }

    private var summary: String {
        let movies = model.items.filter { $0.app == .radarr }.count
        let episodes = model.items.count - movies
        var parts: [String] = []
        if movies > 0 { parts.append(movies == 1 ? "1 movie" : "\(movies) movies") }
        if episodes > 0 { parts.append(episodes == 1 ? "1 episode" : "\(episodes) episodes") }
        return parts.joined(separator: " · ")
    }
}

struct DownloadRow: View {
    let item: DownloadItem
    var working = false

    private var tint: Color {
        if item.problem != nil { return .orange }
        if item.isPaused { return .gray }
        return item.app == .radarr ? .orange : .blue
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PosterImage(path: item.poster, symbol: item.app == .radarr ? "film" : "tv")
                .frame(width: 40, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(item.detail)
                        .monospacedDigit()
                    Spacer()
                    if working {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    if item.sizeBytes > 0 {
                        Text(Format.bytes(item.sizeBytes))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                ProgressLine(value: item.progress, tint: tint)
                if let problem = item.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(3)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Torrents

struct TorrentsList: View {
    let model: TorrentsModel

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var search = ""

    init(model: TorrentsModel) {
        self.model = model
    }

    private var visible: [Torrent] {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return model.torrents }
        return model.torrents.filter { $0.name.localizedCaseInsensitiveContains(text) }
    }

    var body: some View {
        @Bindable var model = model
        List {
            if app.needsRepair {
                ListRepairBanner()
            }
            Section {
                Picker("Show", selection: $model.filter) {
                    ForEach(TorrentFilter.allCases) { filter in
                        Text(filter.label).tag(filter)
                    }
                }
                HStack {
                    Label(Format.speed(Int64(model.downloadSpeed)), systemImage: "arrow.down")
                        .foregroundStyle(.blue)
                    Spacer()
                    Label(Format.speed(Int64(model.uploadSpeed)), systemImage: "arrow.up")
                        .foregroundStyle(.green)
                }
                .font(.subheadline.monospacedDigit())
                if let error = model.error {
                    ErrorRow(error: error)
                }
            }
            Section {
                if model.shown != model.filter, model.error != nil {
                    Text("Pull down to try again.")
                        .foregroundStyle(.secondary)
                } else if model.shown != model.filter {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                } else if visible.isEmpty {
                    Text(search.isEmpty ? "No torrents here." : "No torrent names match “\(search)”.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(visible) { torrent in
                        TorrentRow(torrent: torrent, working: model.working.contains(torrent.hash))
                            .swipeActions(edge: .trailing) {
                                if let first = torrent.actions.first {
                                    Button {
                                        Task { await model.perform(first, on: torrent, app) }
                                    } label: {
                                        Label(first.label, systemImage: first.symbol)
                                    }
                                    .tint(first == .pause ? .orange : .green)
                                }
                            }
                            .contextMenu {
                                ForEach(torrent.actions, id: \.self) { action in
                                    Button {
                                        Task { await model.perform(action, on: torrent, app) }
                                    } label: {
                                        Label(action.label, systemImage: action.symbol)
                                    }
                                }
                            }
                    }
                }
            } header: {
                if model.shown == model.filter {
                    Text(visible.count == 1 ? "1 torrent" : "\(visible.count) torrents")
                }
            } footer: {
                Text("Swipe to pause or resume; touch and hold for recheck and reannounce.")
            }
        }
        .searchable(text: $search, prompt: "Filter by name")
        .refreshable { await model.refresh(app) }
        .onChange(of: model.filter) { _, _ in
            model.showCached()
        }
        .task(id: "\(model.filter.rawValue)-\(scenePhase == .active)") {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await model.refresh(app)
                try? await Task.sleep(for: ActivityRefresh.interval)
            }
        }
        .outcomeToast(model.outcome)
    }
}

struct TorrentRow: View {
    let torrent: Torrent
    var working = false

    private var tint: Color {
        switch torrent.phase {
        case .downloading: .blue
        case .seeding: .green
        case .error: .red
        case .stalled: .orange
        default: .gray
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(torrent.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            HStack(spacing: 8) {
                Label(torrent.phase.label, systemImage: torrent.phase.symbol)
                    .foregroundStyle(tint)
                if let size = torrent.size, size > 0 {
                    Text(Format.bytes(size))
                }
                if let ratio = torrent.ratio {
                    Text("ratio \(ratio.formatted(.number.precision(.fractionLength(2))))")
                }
                Spacer()
                if working {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            if torrent.progress < 1 {
                ProgressLine(value: torrent.progress, tint: tint)
            }
            if torrent.dlspeed > 0 || torrent.upspeed > 0 {
                HStack(spacing: 10) {
                    if torrent.dlspeed > 0 {
                        Label(Format.speed(Int64(torrent.dlspeed)), systemImage: "arrow.down")
                    }
                    if torrent.upspeed > 0 {
                        Label(Format.speed(Int64(torrent.upspeed)), systemImage: "arrow.up")
                    }
                    if let eta = torrent.etaLabel {
                        Text("\(eta) left")
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Missing

struct MissingList: View {
    let model: MissingModel

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    init(model: MissingModel) {
        self.model = model
    }

    var body: some View {
        List {
            if app.needsRepair {
                ListRepairBanner()
            }
            if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            }
            if model.movies.isEmpty, model.episodes.isEmpty, model.error == nil {
                Section {
                    if model.loaded {
                        ContentUnavailableView(
                            "Nothing missing", systemImage: "checkmark.seal",
                            description: Text("Every monitored movie and aired episode has a file."))
                    } else {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }
            }
            if !model.movies.isEmpty {
                Section {
                    ForEach(model.movies) { movie in
                        // Opens the movie in Radarr, like a download does.
                        NavigationLink {
                            ArrMovieView(id: movie.id, title: movie.title)
                        } label: {
                            MissingRow(
                                title: movie.title,
                                subtitle: movie.missingLine,
                                poster: movie.poster, symbol: "film",
                                canSearch: movie.isAvailable ?? true,
                                working: model.working.contains("movie-\(movie.id)"),
                                searched: model.searched.contains("movie-\(movie.id)")
                            ) {
                                Task { await model.search(movie, app) }
                            }
                        }
                    }
                } header: {
                    Text("Movies")
                } footer: {
                    if model.totalMovies > model.movies.count {
                        Text("The first \(model.movies.count) of \(model.totalMovies).")
                    }
                }
            }
            if !model.episodes.isEmpty {
                Section {
                    ForEach(model.episodes) { episode in
                        let row = MissingRow(
                            title: episode.series?.title ?? episode.code,
                            subtitle: episode.missingLine,
                            poster: episode.series?.poster, symbol: "tv",
                            canSearch: true,
                            working: model.working.contains("episode-\(episode.id)"),
                            searched: model.searched.contains("episode-\(episode.id)")
                        ) {
                            Task { await model.search(episode, app) }
                        }
                        if let seriesId = episode.seriesId {
                            NavigationLink {
                                ArrSeriesView(id: seriesId, title: episode.series?.title)
                            } label: {
                                row
                            }
                        } else {
                            row
                        }
                    }
                } header: {
                    Text("Episodes")
                } footer: {
                    if model.totalEpisodes > model.episodes.count {
                        Text("The newest \(model.episodes.count) of \(model.totalEpisodes).")
                    }
                }
            }
        }
        .refreshable { await model.refresh(app) }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await model.refresh(app)
        }
        .outcomeToast(model.outcome)
    }
}

private struct MissingRow: View {
    let title: String
    let subtitle: String
    let poster: String?
    let symbol: String
    let canSearch: Bool
    let working: Bool
    let searched: Bool
    let search: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            PosterImage(path: poster, symbol: symbol)
                .frame(width: 36, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if canSearch {
                Button(action: search) {
                    // Keeps its width while the spinner shows, so the title
                    // beside it doesn't reflow.
                    Label(searched ? "Searching" : "Search", systemImage: searched ? "checkmark" : "magnifyingglass")
                        .opacity(working ? 0 : 1)
                        .overlay {
                            if working { ProgressView() }
                        }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(working || searched)
                .labelStyle(.titleAndIcon)
            }
        }
    }
}
