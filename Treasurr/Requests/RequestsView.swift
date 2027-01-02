import SwiftUI
import TreasurrKit

/// Requests (A1-7): what's waiting for approval, family members' Live TV
/// channel requests, suggestions from what's watched here (trending titles
/// when there are none), recent requests with live status, and search. Requests go through Seerr, which applies its own
/// defaults and hands them to Radarr and Sonarr.
struct RequestsView: View {
    let model: RequestsModel
    let channels: ChannelRequestsModel

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    init(model: RequestsModel, channels: ChannelRequestsModel) {
        self.model = model
        self.channels = channels
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                if app.needsRepair {
                    ListRepairBanner()
                }
                if model.isSearching {
                    SearchResults(model: model)
                } else {
                    RequestSections(model: model, channels: channels)
                }
            }
            // An answered request moves down the list instead of vanishing.
            .animation(.default, value: model.pending.map(\.id) + model.decided.map(\.id))
            .navigationTitle("Requests")
            .noteButton(screen: "requests")
            .searchable(text: $model.query, prompt: "Movies and shows")
            .autocorrectionDisabled()
            .refreshable {
                await model.refresh(app)
                await channels.refresh(app)
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await model.refresh(app)
                await channels.refresh(app)
            }
            .task(id: model.query) {
                // A short pause, so typing doesn't search on every letter.
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                await model.search(app)
            }
            .outcomeToast(model.outcome)
        }
    }
}

private struct RequestSections: View {
    let model: RequestsModel
    let channels: ChannelRequestsModel

    @Environment(AppModel.self) private var app

    var body: some View {
        // Unpaired: the repair banner says it; one error row is enough.
        if let error = model.error, !app.needsRepair {
            Section {
                ErrorRow(error: error)
            }
        }
        if !model.pending.isEmpty {
            Section {
                ForEach(model.pending) { request in
                    RequestLink(request: request, model: model)
                        .swipeActions(edge: .leading) {
                            Button {
                                Task { await model.decide(request, approve: true, app) }
                            } label: {
                                Label("Approve", systemImage: "checkmark")
                            }
                            .tint(.green)
                        }
                        .swipeActions(edge: .trailing) {
                            Button {
                                Task { await model.decide(request, approve: false, app) }
                            } label: {
                                Label("Decline", systemImage: "xmark")
                            }
                            .tint(.red)
                        }
                        .contextMenu {
                            Button {
                                Task { await model.decide(request, approve: true, app) }
                            } label: {
                                Label("Approve", systemImage: "checkmark")
                            }
                            Button(role: .destructive) {
                                Task { await model.decide(request, approve: false, app) }
                            } label: {
                                Label("Decline", systemImage: "xmark")
                            }
                        }
                }
            } header: {
                Text("Waiting for approval")
            } footer: {
                Text("Swipe right to approve, left to decline.")
            }
        }
        ChannelRequestsSection(model: channels, showError: model.error == nil && !app.needsRepair)
        let suggestions = model.suggestionGroups
        if !suggestions.isEmpty {
            ForEach(suggestions) { group in
                Section(group.seed.map { "Because you watched \($0)" } ?? "More for you") {
                    PosterRow(items: group.results)
                        .listRowInsets(EdgeInsets())
                }
            }
        } else if !model.trending.isEmpty {
            Section("Trending") {
                PosterRow(items: model.trending)
                    .listRowInsets(EdgeInsets())
            }
        }
        // Hidden when every recent request is still waiting above.
        // And after a failed load with nothing to show: the error says it.
        if !model.decided.isEmpty || (model.error == nil && (!model.loaded || model.pending.isEmpty)) {
            Section("Recent requests") {
                if model.decided.isEmpty {
                    if model.loaded {
                        Text("Nothing requested yet. Search above to find something.")
                            .foregroundStyle(.secondary)
                    } else {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }
                ForEach(model.decided) { request in
                    RequestLink(request: request, model: model)
                }
            }
        }
    }
}

/// A request row that opens the detail, and loads its title and poster on the way.
private struct RequestLink: View {
    let request: SeerrRequest
    let model: RequestsModel

    @Environment(AppModel.self) private var app

    var body: some View {
        let summary = model.summary(request)
        Group {
            if let kind = request.kind, let tmdbId = request.tmdbId {
                NavigationLink {
                    MediaDetailView(kind: kind, tmdbId: tmdbId, preview: summary)
                } label: {
                    RequestRow(request: request, summary: summary, deciding: model.deciding.contains(request.id))
                }
            } else {
                RequestRow(request: request, summary: summary, deciding: model.deciding.contains(request.id))
            }
        }
        .task {
            await model.loadSummary(request, app)
        }
    }
}

struct RequestRow: View {
    let request: SeerrRequest
    let summary: MediaSummary?
    var deciding = false

    var body: some View {
        HStack(spacing: 12) {
            PosterImage(path: TMDB.smallPoster(summary?.posterPath), symbol: request.kind == .tv ? "tv" : "film")
                .frame(width: 46, height: 69)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(summary?.title ?? "Loading the title")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .redacted(reason: summary == nil ? .placeholder : [])
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                StateBadge(state: request.state)
            }
            Spacer(minLength: 0)
            if deciding {
                ProgressView()
            }
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        var parts: [String] = []
        if let year = summary?.year { parts.append(year) }
        if let seasons = request.seasonsLabel { parts.append(seasons) }
        if let user = request.requestedBy?.name { parts.append(user) }
        if let created = request.created {
            parts.append(created.formatted(.relative(presentation: .named)))
        }
        return parts.joined(separator: " · ")
    }
}

private struct SearchResults: View {
    let model: RequestsModel

    var body: some View {
        Section {
            if let error = model.searchError {
                ErrorRow(error: error)
            } else if model.results.isEmpty {
                if model.searching || model.resultsFor.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Searching…")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Nothing found for “\(model.resultsFor)”.")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(model.results) { item in
                if let kind = item.kind {
                    NavigationLink {
                        MediaDetailView(kind: kind, tmdbId: item.tmdbId, preview: item.summary)
                    } label: {
                        ResultRow(item: item)
                    }
                }
            }
        }
    }
}

struct ResultRow: View {
    let item: SeerrResult

    var body: some View {
        HStack(spacing: 12) {
            PosterImage(path: TMDB.smallPoster(item.posterPath), symbol: item.kind == .tv ? "tv" : "film")
                .frame(width: 46, height: 69)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(item.byline)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let state = item.mediaInfo?.state {
                    StateBadge(state: state)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// A sideways row of posters: suggestions, or trending.
struct PosterRow: View {
    let items: [SeerrResult]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(items) { item in
                    if let kind = item.kind {
                        NavigationLink {
                            MediaDetailView(kind: kind, tmdbId: item.tmdbId, preview: item.summary)
                        } label: {
                            PosterTile(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }
}

struct PosterTile: View {
    let item: SeerrResult

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PosterImage(path: TMDB.poster(item.posterPath), symbol: item.kind == .tv ? "tv" : "film")
                .frame(width: 104, height: 156)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if let state = item.mediaInfo?.state {
                        Image(systemName: StateBadge.symbol(state.tone))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(StateBadge.color(state.tone), in: Circle())
                            .padding(6)
                            .accessibilityLabel(state.label)
                    }
                }
            Text(item.displayTitle)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Text(item.byline)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 104)
    }
}
