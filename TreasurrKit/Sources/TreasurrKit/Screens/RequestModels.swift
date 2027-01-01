import Foundation
import Observation

/// The Requests tab: what's waiting for approval, recent requests with live
/// status, suggestions from what's watched here (trending titles when there
/// are none), and search. Cached lists show first.
@MainActor
@Observable
public final class RequestsModel {
    public var query = ""
    public private(set) var results: [SeerrResult] = []
    /// The search the results belong to.
    public private(set) var resultsFor = ""
    public private(set) var searching = false
    public private(set) var searchError: APIError?

    public private(set) var pending: [SeerrRequest] = []
    public private(set) var recent: [SeerrRequest] = []
    public private(set) var trending: [SeerrResult] = []
    /// From the gateway (`/v1/stats/suggestions`), best first.
    public private(set) var suggestions: [Suggestion] = []
    /// Title, year and poster per `MediaSummary.key`; Seerr's request list has none.
    public private(set) var summaries: [String: MediaSummary] = [:]
    /// For the tab badge.
    public private(set) var pendingCount = 0
    public private(set) var error: APIError?
    public private(set) var loaded = false
    public private(set) var outcome: WriteOutcome?
    /// Requests being approved or declined.
    public private(set) var deciding: Set<Int> = []

    private let cache: ResponseCache
    private var restored = false
    private var loadingSummaries: Set<String> = []
    private var searchRun = 0
    private var refreshRun = 0

    static let pendingKey = "seerr-requests-pending"
    static let recentKey = "seerr-requests-recent"
    static let trendingKey = "seerr-trending"
    static let suggestionsKey = "stat-suggestions"
    static let summariesKey = "seerr-summaries"

    /// Cheap: SwiftUI may build a model several times and keep one, so the
    /// cache is read in `restore()`, not here.
    public init(cache: ResponseCache = .shared) {
        self.cache = cache
    }

    /// Shows the last lists and titles from disk, once. Call it when the screen appears.
    public func restore() {
        guard !restored else { return }
        restored = true
        pending = cache.decoded(SeerrRequestPage.self, Self.pendingKey)?.results ?? []
        pendingCount = pending.count
        recent = cache.decoded(SeerrRequestPage.self, Self.recentKey)?.results ?? []
        trending = (cache.decoded(SeerrPage<SeerrResult>.self, Self.trendingKey)?.results ?? []).filter { $0.kind != nil }
        suggestions = (cache.decoded(Envelope<Suggestions>.self, Self.suggestionsKey)?.data.results ?? [])
            .filter { $0.result.kind != nil }
        if let data = cache.read(Self.summariesKey),
           let saved = try? JSONDecoder().decode([String: MediaSummary].self, from: data) {
            summaries = saved
        }
    }

    public var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Recent requests that aren't already in the pending list.
    public var decided: [SeerrRequest] {
        let waiting = Set(pending.map(\.id))
        return recent.filter { !waiting.contains($0.id) }
    }

    public func summary(_ request: SeerrRequest) -> MediaSummary? {
        request.mediaKey.flatMap { summaries[$0] }
    }

    /// Suggestions by the watched title they come from, minus anything already
    /// requested (the gateway's list only refreshes hourly). Empty means show
    /// trending instead.
    public var suggestionGroups: [SuggestionGroup] {
        let requested = Set((pending + recent).compactMap(\.mediaKey))
        return SuggestionGroup.group(suggestions.filter { suggestion in
            guard let kind = suggestion.result.kind else { return false }
            return !requested.contains(MediaSummary.key(kind, suggestion.result.tmdbId))
        })
    }

    public func refresh(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        // Face ID makes the app inactive for a moment, which restarts the screen's
        // refresh while a write's own refresh is under way: the newest run wins.
        refreshRun += 1
        let run = refreshRun
        async let pendingCall = client.seerrRequests(filter: "pending")
        async let recentCall = client.seerrRequests(filter: "all")
        async let suggestionsCall = client.suggestions()
        let pendingResult: Result<(SeerrRequestPage, Data), any Error>
        do { pendingResult = .success(try await pendingCall) } catch { pendingResult = .failure(error) }
        let recentResult: Result<(SeerrRequestPage, Data), any Error>
        do { recentResult = .success(try await recentCall) } catch { recentResult = .failure(error) }
        let suggestionsResult: Result<(Envelope<Suggestions>, Data), any Error>
        do { suggestionsResult = .success(try await suggestionsCall) } catch { suggestionsResult = .failure(error) }
        guard run == refreshRun else { return }
        var failure: (any Error)?
        do {
            let (page, data) = try pendingResult.get()
            pending = page.results
            pendingCount = page.pageInfo?.results ?? page.results.count
            cache.write(Self.pendingKey, data)
        } catch {
            failure = error
        }
        do {
            let (page, data) = try recentResult.get()
            recent = page.results
            cache.write(Self.recentKey, data)
        } catch {
            failure = failure ?? error
        }
        // Suggestions are optional (the gateway may not have any yet), so a
        // failure keeps the last ones and isn't reported.
        if case .success(let (envelope, data)) = suggestionsResult {
            suggestions = envelope.data.results.filter { $0.result.kind != nil }
            cache.write(Self.suggestionsKey, data)
        }
        if suggestionGroups.isEmpty {
            do {
                let (page, data) = try await client.seerrTrending()
                guard run == refreshRun else { return }
                trending = page.results.filter { $0.kind != nil }
                cache.write(Self.trendingKey, data)
            } catch {
                guard run == refreshRun else { return }
                failure = failure ?? error
            }
        }
        if let failure {
            if let apiError = context.report(failure) { error = apiError }
        } else {
            error = context.report(nil)
        }
        loaded = true
    }

    /// Just the badge count, for when the tab isn't open.
    public func refreshBadge(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        let run = refreshRun
        guard let count = try? await client.seerrRequestCount(), run == refreshRun else { return }
        pendingCount = count.pending ?? pendingCount
    }

    /// Searches for `query`. Call it from a task that's restarted on every
    /// keystroke (after a short pause); stale answers are dropped.
    public func search(_ context: GatewayContext) async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            results = []
            resultsFor = ""
            searchError = nil
            return
        }
        guard let client = context.client else { return }
        searchRun += 1
        let run = searchRun
        searching = true
        defer {
            if run == searchRun { searching = false }
        }
        do {
            let page = try await client.seerrSearch(text)
            guard run == searchRun else { return }
            results = page.results.filter { $0.kind != nil }
            resultsFor = text
            searchError = context.report(nil)
        } catch {
            guard run == searchRun, let apiError = context.report(error) else { return }
            searchError = apiError
        }
    }

    /// Loads a request's title and poster once; they're kept on disk afterwards.
    public func loadSummary(_ request: SeerrRequest, _ context: GatewayContext) async {
        guard let key = request.mediaKey, let kind = request.kind, let tmdbId = request.tmdbId,
              summaries[key] == nil, !loadingSummaries.contains(key), let client = context.client
        else { return }
        loadingSummaries.insert(key)
        defer { loadingSummaries.remove(key) }
        guard let detail = try? await client.seerrDetail(kind, tmdbId) else { return }
        remember(key, detail.summary)
    }

    /// Detail screens pass back what they loaded, so the list has it too.
    public func remember(_ key: String, _ summary: MediaSummary) {
        guard summaries[key] != summary else { return }
        summaries[key] = summary
        if let data = try? JSONEncoder().encode(summaries) {
            cache.write(Self.summariesKey, data)
        }
    }

    public func decide(_ request: SeerrRequest, approve: Bool, _ context: GatewayContext) async {
        let id = request.id
        let title = summary(request)?.title ?? "this request"
        deciding.insert(id)
        defer { deciding.remove(id) }
        let result = await context.write(
            approve ? "Approve \(title)" : "Decline \(title)",
            done: approve ? "Approved \(title)" : "Declined \(title)"
        ) { client in
            if approve {
                try await client.seerrApprove(id)
            } else {
                try await client.seerrDecline(id)
            }
        }
        guard let result else { return }
        outcome = result
        if result.succeeded {
            await refresh(context)
        }
    }
}

/// Suggestions that share their strongest reason, for one row each:
/// "Because you watched Heat".
public struct SuggestionGroup: Sendable, Hashable, Identifiable {
    /// The watched title; nil for the last row, which holds the rest.
    public let seed: String?
    public let results: [SeerrResult]

    public var id: String { seed ?? "" }

    /// At most `rows` named groups, in the order of their best suggestion;
    /// everything else goes in one last group, best first.
    static func group(_ suggestions: [Suggestion], rows: Int = 4) -> [SuggestionGroup] {
        var seeds: [String] = []
        for suggestion in suggestions {
            if let seed = suggestion.because.first, !seeds.contains(seed) {
                seeds.append(seed)
            }
        }
        let named = Array(seeds.prefix(rows))
        var groups = named.map { seed in
            SuggestionGroup(seed: seed, results: suggestions.filter { $0.because.first == seed }.map(\.result))
        }
        let rest = suggestions.filter { suggestion in
            suggestion.because.first.map { !named.contains($0) } ?? true
        }
        if !rest.isEmpty {
            groups.append(SuggestionGroup(seed: nil, results: rest.map(\.result)))
        }
        return groups
    }
}

/// One movie or show: what it is, where it stands, and the request button.
@MainActor
@Observable
public final class MediaDetailModel {
    public let kind: MediaKind
    public let tmdbId: Int
    public let preview: MediaSummary?
    public private(set) var detail: MediaDetail?
    public private(set) var error: APIError?
    public private(set) var working = false
    public private(set) var outcome: WriteOutcome?

    public init(kind: MediaKind, tmdbId: Int, preview: MediaSummary? = nil) {
        self.kind = kind
        self.tmdbId = tmdbId
        self.preview = preview
    }

    public var title: String { detail?.title ?? preview?.title ?? "" }
    public var key: String { MediaSummary.key(kind, tmdbId) }

    public func load(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        do {
            detail = try await client.seerrDetail(kind, tmdbId)
            error = context.report(nil)
        } catch {
            if let apiError = context.report(error) { self.error = apiError }
        }
    }

    /// Requests the movie, or the given seasons of a show.
    public func request(seasons: [Int] = [], _ context: GatewayContext) async {
        guard let detail else { return }
        let body: SeerrNewRequest
        let what: String
        switch detail.kind {
        case .movie:
            body = .movie(detail.tmdbId)
            what = detail.title
        case .tv:
            guard !seasons.isEmpty else { return }
            body = .tv(detail.tmdbId, tvdbId: detail.tvdbId, seasons: seasons)
            what = "\(detail.title), \(Seerr.seasonsLabel(seasons) ?? "")"
        }
        working = true
        defer { working = false }
        let result = await context.write("Request \(what)", done: "Requested \(what)") { client in
            try await client.seerrRequest(body)
        }
        guard let result else { return }
        outcome = result
        if result.succeeded {
            await load(context)
        }
    }

    public func decide(_ request: SeerrRequest, approve: Bool, _ context: GatewayContext) async {
        let id = request.id
        working = true
        defer { working = false }
        let result = await context.write(
            approve ? "Approve the request for \(title)" : "Decline the request for \(title)",
            done: approve ? "Approved" : "Declined"
        ) { client in
            if approve {
                try await client.seerrApprove(id)
            } else {
                try await client.seerrDecline(id)
            }
        }
        guard let result else { return }
        outcome = result
        if result.succeeded {
            await load(context)
        }
    }
}
