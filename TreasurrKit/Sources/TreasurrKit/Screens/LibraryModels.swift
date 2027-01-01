import Foundation
import Observation

/// A Radarr movie: its file state, the monitor switch and a search button.
@MainActor
@Observable
public final class ArrMovieModel {
    public let id: Int
    public private(set) var movie: ArrMovie?
    public private(set) var error: APIError?
    public private(set) var working = false
    public private(set) var outcome: WriteOutcome?

    public init(id: Int) {
        self.id = id
    }

    public func load(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        do {
            movie = try await client.radarrMovie(id)
            error = context.report(nil)
        } catch {
            if let apiError = context.report(error) { self.error = apiError }
        }
    }

    public func setMonitored(_ monitored: Bool, _ context: GatewayContext) async {
        guard let title = movie?.title else { return }
        let id = id
        working = true
        defer { working = false }
        let result = await context.write(
            monitored ? "Monitor \(title)" : "Stop monitoring \(title)",
            done: monitored ? "Monitoring \(title)" : "Stopped monitoring \(title)"
        ) { client in
            try await client.radarrSetMonitored(movieIds: [id], monitored)
        }
        guard let result else { return }
        outcome = result
        if result.succeeded { movie?.monitored = monitored }
    }

    public func search(_ context: GatewayContext) async {
        guard let title = movie?.title else { return }
        let id = id
        working = true
        defer { working = false }
        let result = await context.write("Search for \(title)", done: "Searching for \(title)") { client in
            try await client.arrCommand(.moviesSearch(movieIds: [id]))
        }
        if let result { outcome = result }
    }
}

/// A season of a Sonarr series, for the episode list.
public struct ArrSeasonGroup: Sendable, Hashable, Identifiable {
    public let number: Int
    public let episodes: [ArrEpisode]

    public var id: Int { number }
    public var title: String { number == 0 ? "Specials" : "Season \(number)" }
    public var downloaded: Int { episodes.filter { $0.hasFile == true }.count }

    /// Seasons newest first, episodes in order; specials last.
    public static func group(_ episodes: [ArrEpisode]) -> [ArrSeasonGroup] {
        Dictionary(grouping: episodes, by: \.seasonNumber)
            .map { ArrSeasonGroup(number: $0.key, episodes: $0.value.sorted { $0.episodeNumber < $1.episodeNumber }) }
            .sorted { a, b in
                if (a.number == 0) != (b.number == 0) { return b.number == 0 }
                return a.number > b.number
            }
    }
}

/// A Sonarr series: monitor switches for the show and each episode, and
/// searches for the show, a season or an episode.
@MainActor
@Observable
public final class ArrSeriesModel {
    public let id: Int
    public private(set) var series: ArrSeries?
    public private(set) var seasons: [ArrSeasonGroup] = []
    public private(set) var error: APIError?
    public private(set) var outcome: WriteOutcome?
    /// `series`, `season-<n>`, `monitor-<episode id>` or `search-<episode id>`
    /// while a write is in flight.
    public private(set) var working: Set<String> = []

    public init(id: Int) {
        self.id = id
    }

    public func load(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        let id = id
        async let seriesCall = client.sonarrSeries(id)
        async let episodesCall = client.sonarrEpisodes(seriesId: id)
        do {
            let (loadedSeries, episodes) = try await (seriesCall, episodesCall)
            series = loadedSeries
            seasons = ArrSeasonGroup.group(episodes)
            error = context.report(nil)
        } catch {
            if let apiError = context.report(error) { self.error = apiError }
        }
    }

    public func setMonitored(_ monitored: Bool, _ context: GatewayContext) async {
        guard let title = series?.title else { return }
        let id = id
        working.insert("series")
        defer { working.remove("series") }
        let result = await context.write(
            monitored ? "Monitor \(title)" : "Stop monitoring \(title)",
            done: monitored ? "Monitoring \(title)" : "Stopped monitoring \(title)"
        ) { client in
            try await client.sonarrSetMonitored(seriesIds: [id], monitored)
        }
        guard let result else { return }
        outcome = result
        if result.succeeded { series?.monitored = monitored }
    }

    public func setMonitored(_ episode: ArrEpisode, _ monitored: Bool, _ context: GatewayContext) async {
        let episodeId = episode.id
        let key = "monitor-\(episodeId)"
        working.insert(key)
        defer { working.remove(key) }
        let result = await context.write(
            monitored ? "Monitor \(episode.code)" : "Stop monitoring \(episode.code)",
            done: monitored ? "Monitoring \(episode.code)" : "Stopped monitoring \(episode.code)"
        ) { client in
            try await client.sonarrSetMonitored(episodeIds: [episodeId], monitored)
        }
        guard let result else { return }
        outcome = result
        if result.succeeded { update(episodeId) { $0.monitored = monitored } }
    }

    public func searchSeries(_ context: GatewayContext) async {
        guard let title = series?.title else { return }
        await search("series", "missing episodes of \(title)", .seriesSearch(seriesId: id), context)
    }

    public func searchSeason(_ number: Int, _ context: GatewayContext) async {
        guard let title = series?.title else { return }
        await search("season-\(number)", "\(title) season \(number)", .seasonSearch(seriesId: id, seasonNumber: number), context)
    }

    public func searchEpisode(_ episode: ArrEpisode, _ context: GatewayContext) async {
        let name = [series?.title, episode.code].compactMap { $0 }.joined(separator: " ")
        await search("search-\(episode.id)", name, .episodeSearch(episodeIds: [episode.id]), context)
    }

    private func search(_ key: String, _ name: String, _ command: ArrCommand, _ context: GatewayContext) async {
        working.insert(key)
        defer { working.remove(key) }
        let result = await context.write("Search for \(name)", done: "Searching for \(name)") { client in
            try await client.arrCommand(command)
        }
        if let result { outcome = result }
    }

    private func update(_ episodeId: Int, _ change: (inout ArrEpisode) -> Void) {
        for (s, season) in seasons.enumerated() {
            guard let e = season.episodes.firstIndex(where: { $0.id == episodeId }) else { continue }
            var episodes = season.episodes
            change(&episodes[e])
            seasons[s] = ArrSeasonGroup(number: season.number, episodes: episodes)
            return
        }
    }
}
