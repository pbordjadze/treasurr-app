import SwiftUI
import TreasurrKit

/// One movie or show from Seerr: where it stands, the request button, requests
/// waiting for a decision, and a way into Radarr or Sonarr once it's there.
struct MediaDetailView: View {
    @Environment(AppModel.self) private var app
    @State private var model: MediaDetailModel
    @State private var choosingSeasons = false

    init(kind: MediaKind, tmdbId: Int, preview: MediaSummary?) {
        _model = State(initialValue: MediaDetailModel(kind: kind, tmdbId: tmdbId, preview: preview))
    }

    var body: some View {
        TitleScreen(
            title: model.title, facts: factsLine,
            wide: model.detail?.backdropPath == nil ? nil : TMDB.backdrop(model.detail?.backdropPath),
            poster: TMDB.poster(posterPath)
        ) {
            if let detail = model.detail {
                MediaDetailSections(detail: detail, model: model, choosingSeasons: $choosingSeasons)
            } else if let error = model.error {
                LookNotice(error.localizedDescription)
                Button("Try again") { Task { await model.load(app) } }
                    .buttonStyle(.quiet)
            } else {
                LoadingPage()
            }
        }
        .refreshable { await model.load(app) }
        .task { await model.load(app) }
        .confirmationDialog(
            "Which seasons?", isPresented: $choosingSeasons, titleVisibility: .visible,
            presenting: model.detail?.requestableSeasons
        ) { seasons in
            Button("All \(seasons.count) (\(Seerr.seasonsLabel(seasons) ?? ""))") {
                Task { await model.request(seasons: seasons, app) }
            }
            if let latest = seasons.last {
                Button("Just the latest, Season \(latest)") {
                    Task { await model.request(seasons: [latest], app) }
                }
            }
        } message: { _ in
            Text("Seerr hands the request to Sonarr, which downloads the episodes as they turn up.")
        }
        .outcomeToast(model.outcome)
    }

    private var posterPath: String? {
        model.detail?.posterPath ?? model.preview?.posterPath
    }

    private var factsLine: String {
        var parts: [String] = []
        if let year = model.detail?.year ?? model.preview?.year { parts.append(year) }
        parts.append(model.kind.label)
        parts += model.detail?.facts ?? []
        if let rating = model.detail?.rating {
            parts.append(String(format: "★ %.1f", rating))
        }
        return parts.joined(separator: " · ")
    }
}

private struct MediaDetailSections: View {
    let detail: MediaDetail
    let model: MediaDetailModel
    @Binding var choosingSeasons: Bool

    @Environment(AppModel.self) private var app

    var body: some View {
        if let state = detail.mediaInfo?.state {
            StateBadge(state: state, lineLimit: nil)
        } else {
            Text("Not in the library yet.")
                .foregroundStyle(Look.quiet)
        }
        if detail.canRequest {
            requestButton
        }
        if !detail.pendingRequests.isEmpty {
            LookSection("Waiting for you") {
                RowsCard(detail.pendingRequests) { request in
                    PendingRequestRow(request: request, model: model)
                }
            }
        }
        if let serviceId = detail.mediaInfo?.externalServiceId, detail.mediaInfo?.state != nil {
            LinkCard(
                detail.kind == .movie ? "Files, search and settings" : "Episodes, search and settings",
                symbol: "slider.horizontal.3"
            ) {
                if detail.kind == .movie {
                    ArrMovieView(id: serviceId, title: model.title)
                } else {
                    ArrSeriesView(id: serviceId, title: model.title)
                }
            }
        }
        if detail.overview != nil || detail.tagline != nil {
            LookSection("About") {
                if let tagline = detail.tagline {
                    Text(tagline)
                        .font(.look(.body, .regular).italic())
                        .foregroundStyle(Look.quiet)
                }
                if let overview = detail.overview {
                    Text(overview)
                }
            }
        }
    }

    private var requestButton: some View {
        let seasons = detail.requestableSeasons
        return Button {
            if detail.kind == .tv, seasons.count > 1 {
                choosingSeasons = true
            } else {
                Task { await model.request(seasons: seasons, app) }
            }
        } label: {
            if model.working {
                ProgressView().accessibilityLabel("Asking")
            } else {
                Text(requestTitle(seasons))
            }
        }
        .buttonStyle(.main)
        .disabled(model.working)
    }

    private func requestTitle(_ seasons: [Int]) -> String {
        guard detail.kind == .tv else { return "Request" }
        if seasons.count == 1, let only = seasons.first { return "Request Season \(only)" }
        return detail.mediaInfo == nil ? "Request" : "Request the missing seasons"
    }
}

private struct PendingRequestRow: View {
    let request: SeerrRequest
    let model: MediaDetailModel

    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(line)
            HStack(spacing: 10) {
                Button("Decline") { Task { await model.decide(request, approve: false, app) } }
                    .buttonStyle(.quietSmall)
                Button("Approve") { Task { await model.decide(request, approve: true, app) } }
                    .buttonStyle(.mainSmall)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .disabled(model.working)
        }
    }

    private var line: String {
        var text = "\(request.requestedBy?.name ?? "Someone") asked"
        if let seasons = request.seasonsLabel { text += " for \(seasons)" }
        if let created = request.created {
            text += " " + created.formatted(.relative(presentation: .named))
        }
        return text
    }
}
