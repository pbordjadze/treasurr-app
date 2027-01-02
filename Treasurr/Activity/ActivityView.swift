import SwiftUI
import TreasurrKit

/// Downloads (A1-8): what Radarr and Sonarr are waiting for, qBittorrent's
/// torrents, and what's missing, with search buttons. What happened before is
/// behind the clock.
/// The open list refreshes while it's on screen, every 15 seconds.
struct DownloadsScreen: View {
    enum Segment: String, CaseIterable, Identifiable {
        case arriving, torrents, missing

        var id: Self { self }

        var label: String {
            switch self {
            case .arriving: "Arriving"
            case .torrents: "Torrents"
            case .missing: "Missing"
            }
        }
    }

    @State private var segment = Segment.arriving
    @State private var downloads = DownloadsModel()
    @State private var torrents = TorrentsModel()
    @State private var missing = MissingModel()
    @State private var history = ArrHistoryModel()

    var body: some View {
        NavigationStack {
            Group {
                switch segment {
                case .arriving: ArrivingList(model: downloads, segment: $segment)
                case .torrents: TorrentsList(model: torrents, segment: $segment)
                case .missing: MissingList(model: missing, segment: $segment)
                }
            }
            .navigationTitle("Downloads")
            .noteButton(screen: "activity")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        HistoryList(model: history).navigationTitle("History")
                    } label: {
                        Label("History", systemImage: "clock.arrow.circlepath")
                    }
                }
            }
        }
    }
}

struct DownloadsSwitch: View {
    @Binding var segment: DownloadsScreen.Segment

    var body: some View {
        Picker("Show", selection: $segment) {
            ForEach(DownloadsScreen.Segment.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// How often the open list refreshes. Passthrough calls do reach the
/// upstreams, so only the visible list polls, and only while the app is active.
enum ActivityRefresh {
    static let interval: Duration = .seconds(15)
}

// MARK: - Arriving

struct ArrivingList: View {
    let model: DownloadsModel
    @Binding var segment: DownloadsScreen.Segment

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var importing: DownloadItem?

    init(model: DownloadsModel, segment: Binding<DownloadsScreen.Segment>) {
        self.model = model
        _segment = segment
    }

    private var stuck: [DownloadItem] { model.items.filter { $0.problem != nil || $0.needsImport } }
    private var moving: [DownloadItem] { model.items.filter { $0.problem == nil && !$0.needsImport } }

    var body: some View {
        Page {
            DownloadsSwitch(segment: $segment)
            // After a failed load with nothing to show, the error says it all:
            // "Nothing on its way" might not be true.
            if let error = model.error {
                LookNotice(error.localizedDescription)
            }
            if model.items.isEmpty, model.error == nil {
                if model.loaded {
                    LookEmpty("Nothing on its way", "What you request or search for shows up here.")
                } else {
                    LoadingPage()
                }
            }
            if !stuck.isEmpty {
                LookSection("Stuck") {
                    ForEach(stuck) { stuckCard($0) }
                }
            }
            if !moving.isEmpty {
                LookSection("On their way") {
                    RowsCard(moving) { row($0) }
                } trailing: {
                    sortMenu
                }
            }
        }
        .animation(.default, value: model.items.map(\.id))
        .refreshable { await model.refresh(app) }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await model.refresh(app)
                try? await Task.sleep(for: ActivityRefresh.interval)
            }
        }
        .sheet(item: $importing) { item in
            ImportView(item: item) { outcome in
                Task { await model.changed(outcome, app) }
            }
        }
        .outcomeToast(model.outcome)
    }

    private var sortMenu: some View {
        @Bindable var model = model
        return Menu {
            Picker("Sort", selection: $model.order) {
                ForEach(DownloadsModel.Order.allCases) { Text($0.label).tag($0) }
            }
        } label: {
            Label(model.order.label, systemImage: "arrow.up.arrow.down")
                .frame(minHeight: 44)
        }
        .accessibilityLabel("Sort by \(model.order.label)")
    }

    private func link(_ item: DownloadItem) -> some View {
        NavigationLink {
            DownloadDetailView(item: item, model: model)
        } label: {
            DownloadRow(item: item, working: model.working.contains(item.id))
        }
        .buttonStyle(.press)
    }

    private func row(_ item: DownloadItem) -> some View {
        HStack(spacing: 4) {
            link(item)
            if item.torrentHash != nil {
                Button {
                    Task { await model.togglePause(item, app) }
                } label: {
                    Image(systemName: item.isPaused ? "play.fill" : "pause.fill")
                        .foregroundStyle(Look.accent)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.press)
                .disabled(model.working.contains(item.id))
                .accessibilityLabel("\(item.isPaused ? "Resume" : "Pause") \(item.title)")
            }
        }
    }

    private func stuckCard(_ item: DownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            link(item)
            if item.needsImport {
                Button("Import by hand") { importing = item }
                    .buttonStyle(.mainSmall)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .disabled(model.working.contains(item.id))
            }
        }
        .lookCard()
    }
}

struct DownloadRow: View {
    let item: DownloadItem
    var working = false

    private var tint: Color {
        if item.problem != nil { return Look.warn }
        return item.isPaused ? .gray : Look.accent
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            LookRing(item.progress, tint: tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.look(.headline))
                    .lineLimit(2)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                        .lineLimit(1)
                }
                Text([item.detail, item.sizeBytes > 0 ? Format.bytes(item.sizeBytes) : nil]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Look.quiet)
                if let problem = item.problem {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(Look.warn)
                        .lineLimit(3)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if working {
                ProgressView()
            }
        }
    }
}

// MARK: - Torrents

struct TorrentsList: View {
    let model: TorrentsModel
    @Binding var segment: DownloadsScreen.Segment

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var search = ""

    init(model: TorrentsModel, segment: Binding<DownloadsScreen.Segment>) {
        self.model = model
        _segment = segment
    }

    private var visible: [Torrent] {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return model.torrents }
        return model.torrents.filter { $0.name.localizedCaseInsensitiveContains(text) }
    }

    var body: some View {
        @Bindable var model = model
        LookList {
            if app.needsRepair {
                ListRepairBanner()
            }
            Section {} header: {
                DownloadsSwitch(segment: $segment).textCase(nil)
            }
            Section {
                Picker("Show", selection: $model.filter) {
                    ForEach(TorrentFilter.allCases) { filter in
                        Text(filter.label).tag(filter)
                    }
                }
                HStack {
                    Label(Format.speed(Int64(model.downloadSpeed)), systemImage: "arrow.down")
                        .foregroundStyle(Look.accent)
                    Spacer()
                    Label(Format.speed(Int64(model.uploadSpeed)), systemImage: "arrow.up")
                        .foregroundStyle(Look.accent)
                }
                .font(.look(.title3))
                .monospacedDigit()
                if let error = model.error {
                    ErrorRow(error: error)
                }
            }
            Section {
                if model.shown != model.filter, model.error != nil {
                    Text("Pull down to try again.")
                        .foregroundStyle(Look.quiet)
                } else if model.shown != model.filter {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                } else if visible.isEmpty {
                    Text(search.isEmpty ? "No torrents here." : "No torrent names match “\(search)”.")
                        .foregroundStyle(Look.quiet)
                } else {
                    ForEach(visible) { torrent in
                        TorrentRow(torrent: torrent, working: model.working.contains(torrent.hash)) { action in
                            Task { await model.perform(action, on: torrent, app) }
                        }
                    }
                }
            } header: {
                if model.shown == model.filter {
                    ListHeading(visible.count == 1 ? "1 torrent" : "\(visible.count) torrents")
                }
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
    let working: Bool
    let perform: (TorrentAction) -> Void

    init(torrent: Torrent, working: Bool = false, perform: @escaping (TorrentAction) -> Void) {
        self.torrent = torrent
        self.working = working
        self.perform = perform
    }

    private var tint: Color {
        switch torrent.phase {
        case .downloading: Look.accent
        case .seeding: Look.good
        case .error: Look.bad
        case .stalled: Look.warn
        default: .gray
        }
    }

    private var facts: String {
        [
            torrent.size.flatMap { $0 > 0 ? Format.bytes($0) : nil },
            torrent.ratio.map { "ratio \($0.formatted(.number.precision(.fractionLength(2))))" },
            torrent.dlspeed > 0 ? "↓ \(Format.speed(Int64(torrent.dlspeed)))" : nil,
            torrent.upspeed > 0 ? "↑ \(Format.speed(Int64(torrent.upspeed)))" : nil,
            torrent.dlspeed > 0 ? torrent.etaLabel.map { "\($0) left" } : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(torrent.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Label(torrent.phase.label, systemImage: torrent.phase.symbol)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(tint)
                Text(facts)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Look.quiet)
                if torrent.progress < 1 {
                    ProgressLine(value: torrent.progress, tint: tint)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if working {
                ProgressView().frame(width: 44, height: 44)
            } else if !torrent.actions.isEmpty {
                Menu {
                    ForEach(torrent.actions, id: \.self) { action in
                        Button { perform(action) } label: { Label(action.label, systemImage: action.symbol) }
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }
                .accessibilityLabel("More for \(torrent.name)")
            }
        }
    }
}

// MARK: - Missing

struct MissingList: View {
    let model: MissingModel
    @Binding var segment: DownloadsScreen.Segment

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    init(model: MissingModel, segment: Binding<DownloadsScreen.Segment>) {
        self.model = model
        _segment = segment
    }

    var body: some View {
        Page {
            DownloadsSwitch(segment: $segment)
            if let error = model.error {
                LookNotice(error.localizedDescription)
            }
            if model.movies.isEmpty, model.episodes.isEmpty, model.error == nil {
                if model.loaded {
                    LookEmpty("Nothing missing", "Every monitored movie and aired episode has a file.")
                } else {
                    LoadingPage()
                }
            }
            if !model.movies.isEmpty {
                LookSection("Movies") {
                    RowsCard(model.movies) { movieRow($0) }
                    if model.totalMovies > model.movies.count {
                        count("The first \(model.movies.count) of \(model.totalMovies).")
                    }
                }
            }
            if !model.episodes.isEmpty {
                LookSection("Episodes") {
                    RowsCard(model.episodes) { episodeRow($0) }
                    if model.totalEpisodes > model.episodes.count {
                        count("The newest \(model.episodes.count) of \(model.totalEpisodes).")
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

    private func count(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Look.quiet)
    }

    private func movieRow(_ movie: ArrMovie) -> some View {
        MissingRow(
            title: movie.title, subtitle: movie.missingLine, poster: movie.poster, symbol: "film",
            canSearch: movie.isAvailable ?? true,
            working: model.working.contains("movie-\(movie.id)"),
            searched: model.searched.contains("movie-\(movie.id)")
        ) {
            Task { await model.search(movie, app) }
        } destination: {
            ArrMovieView(id: movie.id, title: movie.title)
        }
    }

    private func episodeRow(_ episode: ArrEpisode) -> some View {
        MissingRow(
            title: episode.series?.title ?? episode.code, subtitle: episode.missingLine,
            poster: episode.series?.poster, symbol: "tv", canSearch: true,
            working: model.working.contains("episode-\(episode.id)"),
            searched: model.searched.contains("episode-\(episode.id)")
        ) {
            Task { await model.search(episode, app) }
        } destination: {
            if let id = episode.seriesId {
                ArrSeriesView(id: id, title: episode.series?.title)
            }
        }
    }
}

/// The title opens its page; the button beside it looks for the file.
private struct MissingRow<Destination: View>: View {
    let title: String
    let subtitle: String
    let poster: String?
    let symbol: String
    let canSearch: Bool
    let working: Bool
    let searched: Bool
    let search: () -> Void
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        HStack(spacing: 10) {
            NavigationLink(destination: destination) {
                HStack(spacing: 12) {
                    LookPoster(poster, symbol: symbol, width: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.look(.headline))
                            .lineLimit(2)
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(Look.quiet)
                            .lineLimit(2)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.press)
            if canSearch {
                Button(action: search) {
                    // Keeps its width while the spinner shows, so the title
                    // beside it doesn't reflow.
                    Text(searched ? "Searching" : "Search")
                        .opacity(working ? 0 : 1)
                        .overlay {
                            if working { ProgressView() }
                        }
                }
                .buttonStyle(.quietSmall)
                .disabled(working || searched)
                .accessibilityLabel("\(searched ? "Searching for" : "Search for") \(title)")
            }
        }
    }
}
