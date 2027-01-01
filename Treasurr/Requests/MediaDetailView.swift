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
        List {
            Section {
                header
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if let detail = model.detail {
                MediaDetailSections(detail: detail, model: model, choosingSeasons: $choosingSeasons)
            } else if let error = model.error {
                Section {
                    ErrorRow(error: error)
                    Button("Try again") { Task { await model.load(app) } }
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
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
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

    /// The poster and title over the wide picture. The text sets the height
    /// (at least 200), so large text grows the picture rather than spilling
    /// over its top.
    private var header: some View {
        HStack(alignment: .bottom, spacing: 14) {
            PosterImage(path: TMDB.poster(posterPath), symbol: model.kind == .tv ? "tv" : "film")
                .frame(width: 88, height: 132)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.title)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
                Text(factsLine)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .bottomLeading)
        .background {
            PosterImage(path: TMDB.backdrop(model.detail?.backdropPath), symbol: "photo")
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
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
        Section {
            if let state = detail.mediaInfo?.state {
                StateBadge(state: state, lineLimit: nil)
            } else {
                Label("Not in the library yet", systemImage: "sparkle.magnifyingglass")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if detail.canRequest {
                requestButton
            }
        }
        if !detail.pendingRequests.isEmpty {
            Section("Waiting for approval") {
                ForEach(detail.pendingRequests) { request in
                    PendingRequestRow(request: request, model: model)
                }
            }
        }
        if let serviceId = detail.mediaInfo?.externalServiceId, detail.mediaInfo?.state != nil {
            Section {
                NavigationLink {
                    if detail.kind == .movie {
                        ArrMovieView(id: serviceId, title: model.title)
                    } else {
                        ArrSeriesView(id: serviceId, title: model.title)
                    }
                } label: {
                    Label(
                        detail.kind == .movie ? "In Radarr: monitoring and search" : "In Sonarr: episodes, monitoring and search",
                        systemImage: "slider.horizontal.3")
                }
            }
        }
        if detail.overview != nil || detail.tagline != nil {
            Section("About") {
                if let tagline = detail.tagline {
                    Text(tagline)
                        .italic()
                        .foregroundStyle(.secondary)
                }
                if let overview = detail.overview {
                    Text(overview)
                }
            }
        }
    }

    @ViewBuilder
    private var requestButton: some View {
        let seasons = detail.requestableSeasons
        Button {
            if detail.kind == .tv, seasons.count > 1 {
                choosingSeasons = true
            } else {
                Task { await model.request(seasons: seasons, app) }
            }
        } label: {
            HStack {
                Spacer()
                if model.working {
                    ProgressView()
                } else {
                    Label(requestTitle(seasons), systemImage: "plus.circle.fill")
                        .font(.headline)
                }
                Spacer()
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.working)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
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
        VStack(alignment: .leading, spacing: 10) {
            Text(line)
                .font(.subheadline)
            HStack(spacing: 12) {
                Button(role: .destructive) {
                    Task { await model.decide(request, approve: false, app) }
                } label: {
                    Label("Decline", systemImage: "xmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    Task { await model.decide(request, approve: true, app) }
                } label: {
                    Label("Approve", systemImage: "checkmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            }
            .disabled(model.working)
        }
        .padding(.vertical, 4)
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
