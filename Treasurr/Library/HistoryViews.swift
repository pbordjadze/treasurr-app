import SwiftUI
import TreasurrKit

/// Downloads → History: everything Radarr and Sonarr did, newest first.
struct HistoryList: View {
    let model: ArrHistoryModel

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    init(model: ArrHistoryModel) {
        self.model = model
    }

    var body: some View {
        @Bindable var model = model
        LookList {
            if app.needsRepair {
                ListRepairBanner()
            }
            if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            }
            Section {
                ForEach(model.items) { item in
                    NavigationLink {
                        HistoryEventView(item: item)
                    } label: {
                        HistoryRow(item: item, showsTitle: true)
                    }
                }
                if model.loading || (model.hasMore && model.error == nil && !model.items.isEmpty) {
                    LoadingRow()
                        .onAppear {
                            Task { await model.more(app) }
                        }
                        // A new one each time more came, so reaching the end asks again.
                        .id(model.items.count)
                } else if model.items.isEmpty, model.error == nil {
                    Text("Nothing here.")
                        .foregroundStyle(Look.quiet)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Show", selection: $model.kind) {
                        Label("Everything", systemImage: "tray.full").tag(ArrHistoryEvent.Kind?.none)
                        ForEach(ArrHistoryEvent.Kind.allCases.filter { $0 != .other }) {
                            Label($0.label, systemImage: $0.symbol).tag(Optional($0))
                        }
                    }
                } label: {
                    Image(systemName: model.kind == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityLabel("Filter")
            }
        }
        .refreshable { await model.refresh(app) }
        .task(id: "\(model.kind?.rawValue ?? "") \(scenePhase == .active)") {
            // Back from an event further down: keep the place. Pulling down refreshes.
            guard scenePhase == .active, !model.hasOlderPages else { return }
            await model.refresh(app)
        }
    }
}

struct HistoryRow: View {
    let item: HistoryItem
    let showsTitle: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.event.kind.symbol)
                .foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if showsTitle {
                    Text(item.title)
                        .font(.look(.headline))
                        .lineLimit(1)
                }
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                if let source = item.event.source {
                    Text(source)
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    private var line: String {
        [item.event.kind.label, item.event.quality?.name, item.event.when?.formatted(.relative(presentation: .named))]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var tint: Color {
        switch item.event.kind {
        case .grabbed: Look.accent
        case .imported: Look.good
        case .failed: Look.bad
        case .deleted: Look.warn
        default: Look.quiet
        }
    }
}

struct HistoryEventView: View {
    let item: HistoryItem

    var body: some View {
        LookList {
            Section {
                Text(item.event.story)
                if let source = item.event.source {
                    Text(source)
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                        .textSelection(.enabled)
                }
            }
            Section {
                ForEach(item.event.details, id: \.label) { DetailRow($0.label, $0.value) }
            }
            if let movie = item.event.movieId, item.app == .radarr {
                Section {
                    NavigationLink("Open the movie") { ArrMovieView(id: movie, title: item.event.movie?.title) }
                }
            } else if let show = item.event.seriesId {
                Section {
                    NavigationLink("Open the show") { ArrSeriesView(id: show, title: item.event.series?.title) }
                }
            }
        }
        .navigationTitle(item.event.kind.label)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TitleHistoryView: View {
    @Environment(AppModel.self) private var app
    @State private var model: TitleHistoryModel

    init(_ which: ArrApp, id: Int) {
        _model = State(initialValue: TitleHistoryModel(which, id: id))
    }

    var body: some View {
        Page {
            HistorySection(model: model, header: nil)
        }
        .navigationTitle("History")
        .refreshable { await model.load(app) }
        .task { await model.load(app) }
    }
}

struct HistorySection: View {
    let model: TitleHistoryModel
    var header: String? = "History"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let header { LookHeading(header) }
            if let error = model.error {
                LookNotice(error.localizedDescription)
            }
            if !model.items.isEmpty {
                RowsCard(model.items) { item in
                    NavigationLink {
                        HistoryEventView(item: item)
                    } label: {
                        HStack {
                            HistoryRow(item: item, showsTitle: false)
                            Spacer(minLength: 0)
                            Chevron()
                        }
                    }
                    .buttonStyle(.press)
                }
            } else if model.error == nil {
                if model.loaded {
                    Text("Nothing has happened yet.").foregroundStyle(Look.quiet)
                } else {
                    LoadingPage()
                }
            }
        }
    }
}
