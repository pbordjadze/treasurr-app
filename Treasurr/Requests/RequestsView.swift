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
            Page {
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
        // Unpaired: the repair banner says it; one error is enough.
        if let error = model.error, !app.needsRepair {
            LookNotice(error.localizedDescription)
        }
        if !model.pending.isEmpty {
            LookSection("Waiting for you") {
                ForEach(model.pending) { waiting($0) }
            }
        }
        ChannelRequestsSection(model: channels, showError: model.error == nil && !app.needsRepair)
        let suggestions = model.suggestionGroups
        if !suggestions.isEmpty {
            ForEach(suggestions) { group in
                LookSection(group.seed.map { "Because you watched \($0)" } ?? "For you") {
                    PosterRow(items: group.results)
                }
            }
        } else if !model.trending.isEmpty {
            LookSection("Trending") {
                PosterRow(items: model.trending)
            }
        }
        // Hidden when every recent request is still waiting above.
        // And after a failed load with nothing to show: the error says it.
        if !model.decided.isEmpty {
            LookSection("Recent requests") {
                RowsCard(model.decided) { request in
                    RequestLink(request: request, model: model)
                }
            }
        } else if model.error == nil {
            if !model.loaded {
                LoadingPage()
            } else if model.pending.isEmpty {
                LookEmpty("No requests yet", "Search above to find something.")
            }
        }
    }

    /// Answered right on the card, with the words on the buttons.
    private func waiting(_ request: SeerrRequest) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            RequestLink(request: request, model: model)
            HStack(spacing: 10) {
                Button("Decline") { Task { await model.decide(request, approve: false, app) } }
                    .buttonStyle(.quietSmall)
                Button("Approve") { Task { await model.decide(request, approve: true, app) } }
                    .buttonStyle(.mainSmall)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .disabled(model.deciding.contains(request.id))
        }
        .lookCard()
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
                .buttonStyle(.press)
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
        HStack(spacing: 14) {
            LookPoster(TMDB.smallPoster(summary?.posterPath), symbol: request.kind == .tv ? "tv" : "film", width: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(summary?.title ?? "Loading the title")
                    .font(.look(.headline))
                    .lineLimit(2)
                    .redacted(reason: summary == nil ? .placeholder : [])
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                    .lineLimit(2)
                StateBadge(state: request.state)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if deciding {
                ProgressView()
            }
        }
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
        if let error = model.searchError {
            LookNotice(error.localizedDescription)
        } else if model.results.isEmpty {
            if model.searching || model.resultsFor.isEmpty {
                LoadingPage()
            } else {
                LookEmpty("Nothing found", "No movie or show is called “\(model.resultsFor)”.")
            }
        }
        if !model.results.isEmpty {
            RowsCard(model.results.filter { $0.kind != nil }) { item in
                if let kind = item.kind {
                    NavigationLink {
                        MediaDetailView(kind: kind, tmdbId: item.tmdbId, preview: item.summary)
                    } label: {
                        ResultRow(item: item)
                    }
                    .buttonStyle(.press)
                }
            }
        }
    }
}

struct ResultRow: View {
    let item: SeerrResult

    var body: some View {
        HStack(spacing: 14) {
            LookPoster(TMDB.smallPoster(item.posterPath), symbol: item.kind == .tv ? "tv" : "film", width: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayTitle)
                    .font(.look(.headline))
                    .lineLimit(2)
                Text(item.byline)
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                if let state = item.mediaInfo?.state {
                    StateBadge(state: state)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
    }
}

/// A sideways row of posters: suggestions, or trending.
struct PosterRow: View {
    let items: [SeerrResult]

    var body: some View {
        Shelf {
            ForEach(items) { item in
                if let kind = item.kind {
                    NavigationLink {
                        MediaDetailView(kind: kind, tmdbId: item.tmdbId, preview: item.summary)
                    } label: {
                        PosterTile(item: item)
                    }
                    .buttonStyle(.press)
                }
            }
        }
    }
}

struct PosterTile: View {
    let item: SeerrResult

    @ScaledMetric(relativeTo: .footnote) private var scaled: CGFloat = 108
    private var width: CGFloat { min(scaled, 160) }

    init(item: SeerrResult) {
        self.item = item
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            LookPoster(TMDB.poster(item.posterPath), symbol: item.kind == .tv ? "tv" : "film", width: width)
                .padding(.bottom, 3)
            Text(item.displayTitle)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
            if let state = item.mediaInfo?.state {
                Text(state.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StateBadge.color(state.tone))
                    .lineLimit(1)
            } else {
                Text(item.byline)
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                    .lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
