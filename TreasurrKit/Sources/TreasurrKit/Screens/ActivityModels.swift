import Foundation
import Observation

/// Activity → Downloads: Radarr's and Sonarr's queues as one list. If one Arr
/// doesn't answer, the other's queue still shows, and the last good copy of the
/// missing one stays.
@MainActor
@Observable
public final class DownloadsModel {
    public enum Order: String, CaseIterable, Identifiable, Sendable {
        case progress, added, title

        public var id: Self { self }
        public var label: String {
            switch self {
            case .progress: "Problems first"
            case .added: "Newest"
            case .title: "Title"
            }
        }
    }

    public private(set) var items: [DownloadItem] = []
    public var order = Order.progress {
        didSet { if order != oldValue { rebuild() } }
    }
    public private(set) var error: APIError?
    public private(set) var loaded = false
    public private(set) var outcome: WriteOutcome?
    public private(set) var working: Set<String> = []

    private let cache: ResponseCache
    private var restored = false
    private var refreshRun = 0
    private var queues: [ArrApp: [ArrQueueRecord]] = [:]

    static func cacheKey(_ app: ArrApp) -> String { "\(app.rawValue)-queue" }

    /// Cheap; the cache is read in `restore()`.
    public init(cache: ResponseCache = .shared) {
        self.cache = cache
    }

    /// Shows the last queues from disk, once. With both on disk the list
    /// counts as loaded: a cached "nothing downloading" shows as that, not
    /// as a spinner until the Arrs answer.
    public func restore() {
        guard !restored else { return }
        restored = true
        var found = 0
        for app in [ArrApp.radarr, .sonarr] {
            if let page = cache.decoded(ArrPage<ArrQueueRecord>.self, Self.cacheKey(app)) {
                queues[app] = page.records
                found += 1
            }
        }
        if found == 2 { loaded = true }
        rebuild()
    }

    public func refresh(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        async let radarrCall = client.arrQueue(.radarr)
        async let sonarrCall = client.arrQueue(.sonarr)
        let radarr: Result<(ArrPage<ArrQueueRecord>, Data), any Error>
        do { radarr = .success(try await radarrCall) } catch { radarr = .failure(error) }
        let sonarr: Result<(ArrPage<ArrQueueRecord>, Data), any Error>
        do { sonarr = .success(try await sonarrCall) } catch { sonarr = .failure(error) }
        // A newer refresh (say, after a pause) started while this one was waiting.
        guard run == refreshRun else { return }
        var failure: (any Error)?
        do {
            let (page, data) = try radarr.get()
            queues[.radarr] = page.records
            cache.write(Self.cacheKey(.radarr), data)
        } catch {
            failure = error
        }
        do {
            let (page, data) = try sonarr.get()
            queues[.sonarr] = page.records
            cache.write(Self.cacheKey(.sonarr), data)
        } catch {
            failure = failure ?? error
        }
        rebuild()
        if let failure {
            if let apiError = context.report(failure) { error = apiError }
        } else {
            error = context.report(nil)
        }
        loaded = true
    }

    /// Pauses or resumes the torrent behind a download.
    public func togglePause(_ item: DownloadItem, _ context: GatewayContext) async {
        guard let hash = item.torrentHash else { return }
        let action: TorrentAction = item.isPaused ? .resume : .pause
        working.insert(item.id)
        defer { working.remove(item.id) }
        let result = await context.write(
            "\(action.label) \(shortName(item.title))", done: "\(action.done) \(shortName(item.title))"
        ) { client in
            try await client.torrents(action, hashes: [hash])
        }
        guard let result else { return }
        outcome = result
        if result.succeeded {
            // The Arrs read the client's state on their own schedule; give them a moment.
            try? await Task.sleep(for: .seconds(2))
            await refresh(context)
        }
    }

    /// The other rows of the same download: a season pack is one torrent with a
    /// row per episode, and deleting it deletes them all.
    public func sharing(_ item: DownloadItem) -> [DownloadItem] {
        guard let download = item.record.downloadId.nonEmpty else { return [] }
        return items.filter { $0.id != item.id && $0.app == item.app && $0.record.downloadId == download }
    }

    /// Takes a download off the Arr's list. `remove` also deletes the torrent
    /// and what it downloaded, `block` marks the release as bad, and `search`
    /// then looks for another.
    public func takeOff(
        _ item: DownloadItem, remove: Bool, block: Bool, search: Bool, _ context: GatewayContext
    ) async -> Bool {
        working.insert(item.id)
        defer { working.remove(item.id) }
        let name = shortName(item.title)
        let search = block && search
        let others = sharing(item).count
        let reason = remove
            ? "Delete the download of \(name)" + (others > 0 ? " and \(others) more in it" : "")
            : "Take \(name) off the list"
        let done = search ? "Looking for another \(name)" : remove ? "Deleted the download of \(name)" : "Took \(name) off the list"
        let result = await context.write(reason, done: done) { client in
            // The server goes by the row's number alone, so make sure it still
            // means the download that was on screen.
            let now = try await client.arrQueue(item.app).0.records
            let download = item.record.downloadId.nonEmpty
            guard let row = now.first(where: { $0.id == item.queueId }),
                row.downloadId.nonEmpty == download, row.title == item.record.title,
                download == nil || now.count(where: { $0.downloadId == download }) <= others + 1
            else {
                throw APIError.server(
                    status: 409, code: "queue_changed", message: "The list changed, so nothing was done. Look again.")
            }
            try await client.arrUnqueue(item.app, queueId: item.queueId, remove: remove, block: block, search: search)
        }
        guard let result else { return false }
        outcome = result
        await refresh(context)
        return result.succeeded
    }

    /// Shows how an import went, and what's left.
    public func changed(_ outcome: WriteOutcome?, _ context: GatewayContext) async {
        if let outcome { self.outcome = outcome }
        await refresh(context)
    }

    private func rebuild() {
        let merged = DownloadItem.merge(radarr: queues[.radarr] ?? [], sonarr: queues[.sonarr] ?? [])
        items = switch order {
        case .progress: merged
        case .added: merged.sorted { ($0.record.added ?? "") > ($1.record.added ?? "") }
        case .title: merged.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }
}

/// Activity → Torrents: qBittorrent's list with pause, resume, recheck and
/// reannounce, one torrent at a time.
@MainActor
@Observable
public final class TorrentsModel {
    public var filter: TorrentFilter = .all
    public private(set) var torrents: [Torrent] = []
    /// The filter `torrents` was loaded with.
    public private(set) var shown: TorrentFilter?
    public private(set) var error: APIError?
    public private(set) var outcome: WriteOutcome?
    /// Hashes with an action in flight.
    public private(set) var working: Set<String> = []

    private let cache: ResponseCache
    private var restored = false
    private var refreshRun = 0

    static func cacheKey(_ filter: TorrentFilter) -> String { "qbit-torrents-\(filter.rawValue)" }

    /// Cheap; the cache is read in `restore()`.
    public init(cache: ResponseCache = .shared) {
        self.cache = cache
    }

    /// Shows the last list from disk, once.
    public func restore() {
        guard !restored else { return }
        restored = true
        showCached()
    }

    public var downloadSpeed: Double { torrents.reduce(0) { $0 + $1.dlspeed } }
    public var uploadSpeed: Double { torrents.reduce(0) { $0 + $1.upspeed } }

    /// Shows the cached list for the current filter, if there is one.
    public func showCached() {
        if let cached = cache.decoded([Torrent].self, Self.cacheKey(filter)) {
            torrents = cached
            shown = filter
        }
    }

    public func refresh(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        let requested = filter
        do {
            let (list, data) = try await client.torrents(requested)
            // Dropped if the filter changed or a newer refresh started meanwhile.
            guard requested == filter, run == refreshRun else { return }
            torrents = list
            shown = requested
            cache.write(Self.cacheKey(requested), data)
            error = context.report(nil)
        } catch {
            guard run == refreshRun else { return }
            if let apiError = context.report(error) { self.error = apiError }
        }
    }

    public func perform(_ action: TorrentAction, on torrent: Torrent, _ context: GatewayContext) async {
        let hash = torrent.hash
        working.insert(hash)
        defer { working.remove(hash) }
        let name = shortName(torrent.name)
        let result = await context.write("\(action.label) \(name)", done: "\(action.done) \(name)") { client in
            try await client.torrents(action, hashes: [hash])
        }
        guard let result else { return }
        outcome = result
        if result.succeeded {
            // qBittorrent applies actions asynchronously.
            try? await Task.sleep(for: .seconds(1))
            await refresh(context)
        }
    }
}

/// Activity → Missing: monitored movies without a file and aired episodes
/// without one, each with a Search button.
@MainActor
@Observable
public final class MissingModel {
    public private(set) var movies: [ArrMovie] = []
    public private(set) var episodes: [ArrEpisode] = []
    public private(set) var totalMovies = 0
    public private(set) var totalEpisodes = 0
    public private(set) var error: APIError?
    public private(set) var loaded = false
    public private(set) var outcome: WriteOutcome?
    /// `movie-<id>` / `episode-<id>` while a search is being started.
    public private(set) var working: Set<String> = []
    /// Searches started this session, so the button can say so.
    public private(set) var searched: Set<String> = []

    private let cache: ResponseCache
    private var restored = false
    private var refreshRun = 0

    static let moviesKey = "radarr-missing"
    static let episodesKey = "sonarr-missing"

    /// Cheap; the cache is read in `restore()`.
    public init(cache: ResponseCache = .shared) {
        self.cache = cache
    }

    /// Shows the last lists from disk, once.
    public func restore() {
        guard !restored else { return }
        restored = true
        if let page = cache.decoded(ArrPage<ArrMovie>.self, Self.moviesKey) {
            movies = Self.sorted(page.records)
            totalMovies = page.totalRecords ?? page.records.count
        }
        if let page = cache.decoded(ArrPage<ArrEpisode>.self, Self.episodesKey) {
            episodes = page.records
            totalEpisodes = page.totalRecords ?? page.records.count
            // Both lists on disk: "Nothing missing" can show straight away.
            if cache.decoded(ArrPage<ArrMovie>.self, Self.moviesKey) != nil { loaded = true }
        }
    }

    /// Released movies first (those are worth searching for), then upcoming.
    nonisolated static func sorted(_ movies: [ArrMovie]) -> [ArrMovie] {
        movies.sorted { a, b in
            let aReady = a.isAvailable ?? true
            let bReady = b.isAvailable ?? true
            if aReady != bReady { return aReady }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    public func refresh(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        async let movieCall = client.radarrMissing()
        async let episodeCall = client.sonarrMissing()
        let movieResult: Result<(ArrPage<ArrMovie>, Data), any Error>
        do { movieResult = .success(try await movieCall) } catch { movieResult = .failure(error) }
        let episodeResult: Result<(ArrPage<ArrEpisode>, Data), any Error>
        do { episodeResult = .success(try await episodeCall) } catch { episodeResult = .failure(error) }
        guard run == refreshRun else { return }
        var failure: (any Error)?
        do {
            let (page, data) = try movieResult.get()
            movies = Self.sorted(page.records)
            totalMovies = page.totalRecords ?? page.records.count
            cache.write(Self.moviesKey, data)
        } catch {
            failure = error
        }
        do {
            let (page, data) = try episodeResult.get()
            episodes = page.records
            totalEpisodes = page.totalRecords ?? page.records.count
            cache.write(Self.episodesKey, data)
        } catch {
            failure = failure ?? error
        }
        if let failure {
            if let apiError = context.report(failure) { error = apiError }
        } else {
            error = context.report(nil)
        }
        loaded = true
    }

    public func search(_ movie: ArrMovie, _ context: GatewayContext) async {
        await search("movie-\(movie.id)", movie.title, .moviesSearch(movieIds: [movie.id]), context)
    }

    public func search(_ episode: ArrEpisode, _ context: GatewayContext) async {
        let name = [episode.series?.title, episode.code].compactMap { $0 }.joined(separator: " ")
        await search("episode-\(episode.id)", name, .episodeSearch(episodeIds: [episode.id]), context)
    }

    private func search(_ key: String, _ name: String, _ command: ArrCommand, _ context: GatewayContext) async {
        working.insert(key)
        defer { working.remove(key) }
        let result = await context.write("Search for \(name)", done: "Searching for \(name)") { client in
            try await client.arrCommand(command)
        }
        guard let result else { return }
        outcome = result
        if result.succeeded { searched.insert(key) }
    }
}
