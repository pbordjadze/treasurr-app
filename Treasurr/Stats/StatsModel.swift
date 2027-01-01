import Foundation
import Observation
import TreasurrKit

/// Every stat for the Stats tab. Each one shows its last cached copy straight away,
/// then all of them refresh in parallel. One failing stat doesn't hide the others.
@MainActor
@Observable
final class StatsModel {
    var range: StatRange = .month

    private(set) var watch: Envelope<WatchSeries>?
    private(set) var topShows: Envelope<[Ranked]>?
    private(set) var topMovies: Envelope<[Ranked]>?
    private(set) var users: Envelope<[Ranked]>?
    private(set) var heatmap: Envelope<Heatmap>?
    private(set) var growth: Envelope<Growth>?
    private(set) var torrents: Envelope<TorrentStats>?
    private(set) var disk: Envelope<DiskStats>?
    private(set) var streaks: Envelope<Streaks>?
    private(set) var library: Envelope<LibraryStats>?
    private(set) var upcoming: Envelope<[UpcomingItem]>?
    private(set) var uptime: Envelope<UptimeStats>?
    private(set) var playback: Envelope<PlaybackStats>?

    private(set) var loading = false
    private(set) var error: APIError?
    /// The range the range-bound cards show. Behind `range` while a switch
    /// loads, or when the new range couldn't be loaded: those cards dim.
    private(set) var shownRange: StatRange?

    /// Nothing to show at all (no cache, nothing loaded).
    var isEmpty: Bool {
        watch == nil && streaks == nil && heatmap == nil && topShows == nil && topMovies == nil
            && library == nil && torrents == nil && disk == nil && uptime == nil && playback == nil
    }

    /// Shows whatever is cached for the current range.
    func showCached() {
        let q = query
        let cachedWatch: Envelope<WatchSeries>? = cached("watch", q)
        if cachedWatch != nil { shownRange = range }
        watch = cachedWatch ?? watch
        topShows = cached("top", q.merging(["kind": "shows"]) { a, _ in a }) ?? topShows
        topMovies = cached("top", q.merging(["kind": "movies"]) { a, _ in a }) ?? topMovies
        users = cached("users", q) ?? users
        heatmap = cached("heatmap", q) ?? heatmap
        growth = cached("growth", q) ?? growth
        torrents = cached("torrents", q) ?? torrents
        disk = cached("disk", q) ?? disk
        playback = cached("playback", q) ?? playback
        streaks = cached("streaks", [:]) ?? streaks
        library = cached("library", [:]) ?? library
        upcoming = cached("upcoming", [:]) ?? upcoming
        uptime = cached("uptime", [:]) ?? uptime
    }

    func refresh(_ app: AppModel) async {
        guard let client = app.client else { return }
        loading = true
        error = nil
        defer { loading = false }
        let q = query
        let asked = range

        async let watch: Envelope<WatchSeries>? = fetch(client, "watch", q)
        async let topShows: Envelope<[Ranked]>? = fetch(client, "top", q.merging(["kind": "shows"]) { a, _ in a })
        async let topMovies: Envelope<[Ranked]>? = fetch(client, "top", q.merging(["kind": "movies"]) { a, _ in a })
        async let users: Envelope<[Ranked]>? = fetch(client, "users", q)
        async let heatmap: Envelope<Heatmap>? = fetch(client, "heatmap", q)
        async let growth: Envelope<Growth>? = fetch(client, "growth", q)
        async let torrents: Envelope<TorrentStats>? = fetch(client, "torrents", q)
        async let disk: Envelope<DiskStats>? = fetch(client, "disk", q)
        async let streaks: Envelope<Streaks>? = fetch(client, "streaks", [:])
        async let library: Envelope<LibraryStats>? = fetch(client, "library", [:])
        async let upcoming: Envelope<[UpcomingItem]>? = fetch(client, "upcoming", [:])
        async let uptime: Envelope<UptimeStats>? = fetch(client, "uptime", [:])
        async let playback: Envelope<PlaybackStats>? = fetch(client, "playback", q)

        // Keep the previous value for anything that failed.
        if let fresh = await watch {
            self.watch = fresh
            shownRange = asked
        }
        self.topShows = await topShows ?? self.topShows
        self.topMovies = await topMovies ?? self.topMovies
        self.users = await users ?? self.users
        self.heatmap = await heatmap ?? self.heatmap
        self.growth = await growth ?? self.growth
        self.torrents = await torrents ?? self.torrents
        self.disk = await disk ?? self.disk
        self.streaks = await streaks ?? self.streaks
        self.library = await library ?? self.library
        self.upcoming = await upcoming ?? self.upcoming
        self.uptime = await uptime ?? self.uptime
        self.playback = await playback ?? self.playback

        if let error { app.note(error) } else { app.noteSuccess() }
    }

    private var query: [String: String] {
        ["range": range.rawValue]
    }

    private static func cacheKey(_ name: String, _ query: [String: String]) -> String {
        (["stat", name] + query.sorted { $0.key < $1.key }.map { "\($0.key)-\($0.value)" }).joined(separator: "-")
    }

    private func cached<T: Decodable & Sendable>(_ name: String, _ query: [String: String]) -> Envelope<T>? {
        guard let data = ResponseCache.shared.read(Self.cacheKey(name, query)) else { return nil }
        return try? APIClient.decode(Envelope<T>.self, from: data)
    }

    private func fetch<T: Decodable & Sendable>(
        _ client: APIClient, _ name: String, _ query: [String: String]
    ) async -> Envelope<T>? {
        do {
            // statData adds the phone's time zone where the gateway buckets by day or hour.
            let data = try await client.statData(name, query)
            let value = try APIClient.decode(Envelope<T>.self, from: data)
            ResponseCache.shared.write(Self.cacheKey(name, query), data)
            return value
        } catch let apiError as APIError {
            // 503 upstream_down just means "not collected yet"; not worth a banner.
            if case .server(503, "upstream_down", _) = apiError { return nil }
            if error == nil || apiError.isUnauthorized { error = apiError }
            return nil
        } catch {
            return nil
        }
    }
}
