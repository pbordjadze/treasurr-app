import Foundation
import Observation

/// An event from either Arr; their ids overlap.
public struct HistoryItem: Sendable, Hashable, Identifiable {
    public let app: ArrApp
    public let event: ArrHistoryEvent

    public var id: String { "\(app.rawValue)-\(event.id)" }

    public init(_ app: ArrApp, _ event: ArrHistoryEvent) {
        self.app = app
        self.event = event
    }

    /// "Severance S02E03", "Inception", or the release's name.
    public var title: String {
        if let movie = event.movie { return movie.title }
        if let series = event.series {
            return [series.title, event.episode?.code].compactMap { $0 }.joined(separator: " ")
        }
        return event.source ?? "Unknown"
    }
    public var poster: String? { event.movie?.poster ?? event.series?.poster }
}

/// Activity → History: what both Arrs did, newest first, more as you scroll.
@MainActor
@Observable
public final class ArrHistoryModel {
    public private(set) var items: [HistoryItem] = []
    public var kind: ArrHistoryEvent.Kind?
    /// The filter `items` are for.
    public private(set) var shown: ArrHistoryEvent.Kind??
    public private(set) var error: APIError?
    public private(set) var loading = false

    /// Events fetched but older than what the other Arr has sent so far: they
    /// wait, or the next page would put newer ones above them.
    private var fetched: [ArrApp: [HistoryItem]] = [:]
    private var pages: [ArrApp: Int] = [:]
    private var finished: Set<ArrApp> = []
    private var run = 0

    public init() {}

    /// More than the first page is loaded, and for the current filter.
    public var hasOlderPages: Bool { shown == .some(kind) && pages.values.contains { $0 > 1 } }

    public var hasMore: Bool { finished.count < 2 }

    public func refresh(_ context: GatewayContext) async {
        run += 1
        await fetch(run, fresh: true, context)
    }

    public func more(_ context: GatewayContext) async {
        guard !loading, hasMore, shown != nil, error == nil else { return }
        await fetch(run, fresh: false, context)
    }

    private func fetch(_ run: Int, fresh: Bool, _ context: GatewayContext) async {
        guard let client = context.client else { return }
        loading = true
        defer { if run == self.run { loading = false } }
        let kind = kind
        var pages = fresh ? [:] : pages
        var finished = fresh ? [] : finished
        var fetched = fresh ? [:] : fetched
        // Only from the Arr the list is waiting for.
        let apps = [ArrApp.radarr, .sonarr].filter { !finished.contains($0) }
        let behind = apps.filter { Self.reach(fetched[$0]) == apps.map { Self.reach(fetched[$0]) }.max() }
        var failure: (any Error)?
        await withTaskGroup(of: (ArrApp, Result<ArrPage<ArrHistoryEvent>, any Error>).self) { group in
            for app in behind {
                let page = (pages[app] ?? 0) + 1
                group.addTask {
                    do { return (app, .success(try await client.arrHistory(app, kind: kind, page: page))) }
                    catch { return (app, .failure(error)) }
                }
            }
            for await (app, result) in group {
                switch result {
                case .success(let page):
                    pages[app, default: 0] += 1
                    let known = Set((fetched[app] ?? []).map(\.id))
                    fetched[app, default: []] += page.records.map { HistoryItem(app, $0) }.filter { !known.contains($0.id) }
                    if page.records.count < (page.pageSize ?? 50) { finished.insert(app) }
                case .failure(let error): failure = error
                }
            }
        }
        guard run == self.run else { return }
        if let failure {
            if let apiError = context.report(failure) { error = apiError }
            // Keep the old list rather than half of a new one, unless it's another filter's.
            if fetched.isEmpty || (!items.isEmpty && shown == .some(kind)) { return }
        } else {
            error = context.report(nil)
        }
        (self.pages, self.finished, self.fetched) = (pages, finished, fetched)
        shown = .some(kind)
        items = Self.merge(fetched, finished: failure == nil ? finished : [.radarr, .sonarr])
    }

    /// The oldest date fetched so far; the future when nothing has been.
    private static func reach(_ items: [HistoryItem]?) -> String { items?.last?.event.date ?? "9" }

    static func merge(_ fetched: [ArrApp: [HistoryItem]], finished: Set<ArrApp>) -> [HistoryItem] {
        let floor = [ArrApp.radarr, .sonarr].filter { !finished.contains($0) }.map { reach(fetched[$0]) }.max() ?? ""
        return fetched.values.flatMap { $0 }
            .filter { ($0.event.date ?? "") >= floor }
            .sorted { ($0.event.date ?? "", $0.id) > ($1.event.date ?? "", $1.id) }
    }
}

/// One title's history, for its own page; optionally one episode's.
@MainActor
@Observable
public final class TitleHistoryModel {
    public let app: ArrApp
    public let id: Int
    public let episodeId: Int?
    public private(set) var items: [HistoryItem] = []
    public private(set) var loaded = false
    public private(set) var error: APIError?

    public init(_ app: ArrApp, id: Int, episodeId: Int? = nil) {
        self.app = app
        self.id = id
        self.episodeId = episodeId
    }

    public func load(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        let app = app
        do {
            let events = try await client.arrHistory(app, titleId: id)
            items = events.filter { episodeId == nil || $0.episodeId == episodeId }
                .sorted { ($0.date ?? "") > ($1.date ?? "") }
                .map { HistoryItem(app, $0) }
            loaded = true
            error = context.report(nil)
        } catch {
            if let apiError = context.report(error) { self.error = apiError }
        }
    }
}
