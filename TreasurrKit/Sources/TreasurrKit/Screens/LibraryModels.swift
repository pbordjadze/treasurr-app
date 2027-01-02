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
    /// The movie's files with what's inside them, once they're read.
    public private(set) var files: [ArrFile] = []
    /// Subtitles and other files beside it.
    public private(set) var extras: [ArrExtraFile] = []
    /// Names for the quality profile and tags.
    public private(set) var options: ArrOptions?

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
            return
        }
        // The page is already useful; these fill in.
        let id = id
        async let filesCall = client.radarrFiles(movieId: id)
        async let extrasCall = client.radarrExtraFiles(movieId: id)
        async let optionsCall = client.arrOptions(.radarr)
        if let files = try? await filesCall { self.files = files }
        if let extras = try? await extrasCall { self.extras = extras }
        if let options = try? await optionsCall { self.options = options }
    }

    /// Radarr reads the movie again from TMDB and the disk; then so does the page.
    public func rescan(_ context: GatewayContext) async {
        guard let title = movie?.title else { return }
        let id = id
        working = true
        defer { working = false }
        let result = await context.write("Refresh \(title)", done: "Refreshing \(title)") { client in
            try await client.arrCommand(.refreshMovie(movieIds: [id]))
        }
        guard let result else { return }
        outcome = result
        guard result.succeeded else { return }
        try? await Task.sleep(for: .seconds(3))
        await load(context)
    }

    /// Takes the movie out of Radarr. True when it's gone.
    public func delete(files: Bool, exclude: Bool, _ context: GatewayContext) async -> Bool {
        guard let title = movie?.title else { return false }
        let id = id
        working = true
        defer { working = false }
        let result = await context.write(
            files ? "Delete \(title) and its files" : "Remove \(title) from Radarr", done: "Deleted \(title)"
        ) { client in
            try await client.arrDelete(.radarr, id: id, title: title, files: files, exclude: exclude)
        }
        guard let result else { return false }
        outcome = result
        return result.succeeded
    }

    /// Deletes one file. Without `unmonitor`, Radarr may download it again.
    public func delete(_ file: ArrFile, unmonitor: Bool, _ context: GatewayContext) async {
        guard let title = movie?.title else { return }
        let id = id
        working = true
        defer { working = false }
        let result = await context.write("Delete the file of \(title)", done: "Deleted the file of \(title)") { client in
            try await client.arrDeleteFiles(.radarr, id: id, title: title, files: [file.id])
            guard unmonitor else { return }
            try await stillMonitored { try await client.radarrSetMonitored(movieIds: [id], false) }
        }
        guard let result else { return }
        outcome = result
        if result.succeeded { files.removeAll { $0.id == file.id } }
        await load(context)
    }

    /// Shows how something done on a sheet went, and loads what it changed.
    public func changed(_ outcome: WriteOutcome?, _ context: GatewayContext) async {
        if let outcome { self.outcome = outcome }
        await load(context)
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

/// Monitoring goes off after the files are gone, so a refused delete changes
/// nothing. When only this half fails, say which half.
private func stillMonitored(_ call: () async throws -> Void) async throws {
    do {
        try await call()
    } catch {
        throw APIError.server(
            status: 502, code: "still_monitored", message: "Deleted, but it's still monitored. Switch that off by hand.")
    }
}

/// A season of a Sonarr series, for the episode list.
public struct ArrSeasonGroup: Sendable, Hashable, Identifiable {
    public let number: Int
    public let episodes: [ArrEpisode]
    /// Sonarr's switch for the season; nil when it didn't say.
    public var monitored: Bool?
    public var sizeOnDisk: Double?

    public init(number: Int, episodes: [ArrEpisode], monitored: Bool? = nil, sizeOnDisk: Double? = nil) {
        self.number = number
        self.episodes = episodes
        self.monitored = monitored
        self.sizeOnDisk = sizeOnDisk
    }

    public var id: Int { number }
    public var title: String { number == 0 ? "Specials" : "Season \(number)" }
    public var downloaded: Int { episodes.filter { $0.hasFile == true }.count }

    /// Seasons newest first, episodes in order; specials last.
    public static func group(_ episodes: [ArrEpisode], _ seasons: [ArrSeason] = []) -> [ArrSeasonGroup] {
        let known = Dictionary(seasons.map { ($0.seasonNumber, $0) }, uniquingKeysWith: { a, _ in a })
        return Dictionary(grouping: episodes, by: \.seasonNumber)
            .map { number, episodes in
                ArrSeasonGroup(
                    number: number, episodes: episodes.sorted { $0.episodeNumber < $1.episodeNumber },
                    monitored: known[number]?.monitored, sizeOnDisk: known[number]?.statistics?.sizeOnDisk)
            }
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
    /// `series`, `season-<n>`, `monitor-season-<n>`, `monitor-<episode id>` or `search-<episode id>`
    /// while a write is in flight.
    public private(set) var working: Set<String> = []
    public private(set) var options: ArrOptions?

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
            seasons = ArrSeasonGroup.group(episodes, loadedSeries.seasons)
            error = context.report(nil)
        } catch {
            if let apiError = context.report(error) { self.error = apiError }
            return
        }
        if options == nil { options = try? await client.arrOptions(.sonarr) }
    }

    /// Sonarr reads the show again from TVDB and the disk; then so does the page.
    public func rescan(_ context: GatewayContext) async {
        guard let title = series?.title else { return }
        let id = id
        working.insert("series")
        defer { working.remove("series") }
        let result = await context.write("Refresh \(title)", done: "Refreshing \(title)") { client in
            try await client.arrCommand(.refreshSeries(seriesId: id))
        }
        guard let result else { return }
        outcome = result
        guard result.succeeded else { return }
        try? await Task.sleep(for: .seconds(3))
        await load(context)
    }

    /// Shows how something done on a sheet went, and loads what it changed.
    public func changed(_ outcome: WriteOutcome?, _ context: GatewayContext) async {
        if let outcome { self.outcome = outcome }
        await load(context)
    }

    /// Takes the show out of Sonarr. True when it's gone.
    public func delete(files: Bool, exclude: Bool, _ context: GatewayContext) async -> Bool {
        guard let title = series?.title else { return false }
        let id = id
        working.insert("series")
        defer { working.remove("series") }
        let result = await context.write(
            files ? "Delete \(title) and its files" : "Remove \(title) from Sonarr", done: "Deleted \(title)"
        ) { client in
            try await client.arrDelete(.sonarr, id: id, title: title, files: files, exclude: exclude)
        }
        guard let result else { return false }
        outcome = result
        return result.succeeded
    }

    /// Every episode in these episodes' files: two can share one, and then both lose it.
    public func sharing(_ episodes: [ArrEpisode]) -> [ArrEpisode] {
        let files = Set(episodes.compactMap { $0.episodeFile?.id }.filter { $0 > 0 })
        return seasons.flatMap(\.episodes).filter { $0.episodeFile.map { files.contains($0.id) } == true }
    }

    /// Deletes these episodes' files. `name` says which: "S02E03", "season 2".
    /// With `season`, unmonitoring covers all of it, episodes without a file too.
    public func deleteFiles(
        of episodes: [ArrEpisode], named name: String, season: Int? = nil, unmonitor: Bool, _ context: GatewayContext
    ) async {
        guard let title = series?.title else { return }
        let losing = sharing(episodes)
        let files = Set(losing.compactMap { $0.episodeFile?.id }).sorted()
        guard !files.isEmpty else { return }
        let losingIds = losing.map(\.id)
        let id = id
        working.insert("series")
        defer { working.remove("series") }
        let what = files.count == 1 ? "the file" : "\(files.count) files"
        let result = await context.write(
            "Delete \(what) of \(title) \(name)", done: "Deleted \(what) of \(title) \(name)"
        ) { client in
            try await client.arrDeleteFiles(.sonarr, id: id, title: title, files: files)
            guard unmonitor else { return }
            try await stillMonitored {
                if let season { try await client.sonarrSetMonitored(seriesId: id, season: season, false) }
                try await client.sonarrSetMonitored(episodeIds: losingIds, false)
            }
        }
        guard let result else { return }
        outcome = result
        await load(context)
    }

    /// A whole season at once; its episodes follow.
    public func setMonitored(season: Int, _ monitored: Bool, _ context: GatewayContext) async {
        guard let title = series?.title else { return }
        let id = id
        let key = "monitor-season-\(season)"
        working.insert(key)
        defer { working.remove(key) }
        let name = season == 0 ? "\(title) specials" : "\(title) season \(season)"
        let result = await context.write(
            monitored ? "Monitor \(name)" : "Stop monitoring \(name)",
            done: monitored ? "Monitoring \(name)" : "Stopped monitoring \(name)"
        ) { client in
            try await client.sonarrSetMonitored(seriesId: id, season: season, monitored)
        }
        guard let result else { return }
        outcome = result
        guard result.succeeded, let index = seasons.firstIndex(where: { $0.number == season }) else { return }
        var episodes = seasons[index].episodes
        for e in episodes.indices { episodes[e].monitored = monitored }
        seasons[index] = ArrSeasonGroup(
            number: season, episodes: episodes, monitored: monitored, sizeOnDisk: seasons[index].sizeOnDisk)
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
            seasons[s] = ArrSeasonGroup(
                number: season.number, episodes: episodes, monitored: season.monitored, sizeOnDisk: season.sizeOnDisk)
            return
        }
    }
}
