import Foundation
import Testing
@testable import TreasurrKit

@Suite("Screen models")
@MainActor
struct ScreenModelTests {
    static func seerr() -> FakeGateway {
        FakeGateway { method, path, query in
            switch (method, path) {
            case ("GET", "/v1/seerr/api/v1/request"):
                query["filter"] == "pending"
                    ? .body(200, #"{"pageInfo": {"results": 1}, "results": [{"id": 41, "status": 1, "type": "movie", "media": {"tmdbId": 693134, "status": 2}}]}"#)
                    : .fixture("seerr-requests")
            case ("GET", "/v1/seerr/api/v1/discover/trending"): .fixture("seerr-search")
            case ("GET", "/v1/seerr/api/v1/search"): .fixture("seerr-search")
            case ("GET", "/v1/seerr/api/v1/movie/693134"): .fixture("seerr-movie")
            case ("GET", "/v1/seerr/api/v1/tv/95480"): .fixture("seerr-tv")
            case ("GET", "/v1/seerr/api/v1/request/count"): .body(200, #"{"total": 12, "pending": 4}"#)
            case ("POST", _): .body(201, #"{"id": 60, "status": 2}"#)
            default: .empty(404)
            }
        }
    }

    @Test func requestsLoadAndDecide() async throws {
        let fake = Self.seerr()
        let context = FakeContext(fake)
        let model = RequestsModel(cache: .disabled)
        await model.refresh(context)
        #expect(model.loaded && model.error == nil && context.successes == 1)
        #expect(model.pending.map(\.id) == [41] && model.pendingCount == 1)
        #expect(model.decided.map(\.id) == [40, 39])
        #expect(model.trending.count == 3)

        await model.loadSummary(model.pending[0], context)
        #expect(model.summary(model.pending[0])?.title == "Dune: Part Two")

        // Face ID cancelled: nothing is sent.
        context.allowWrites = false
        await model.decide(model.pending[0], approve: true, context)
        #expect(await fake.recorder.writes.isEmpty)
        #expect(model.outcome == nil)

        context.allowWrites = true
        await model.decide(model.pending[0], approve: true, context)
        #expect(context.prompts.last == "Approve Dune: Part Two")
        #expect(await fake.recorder.writes.map(\.gatewayPath) == ["/v1/seerr/api/v1/request/41/approve"])
        #expect(model.outcome?.succeeded == true && model.outcome?.message == "Approved Dune: Part Two")
        #expect(model.deciding.isEmpty)

        await model.refreshBadge(context)
        #expect(model.pendingCount == 4)
    }

    @Test func search() async {
        let model = RequestsModel(cache: .disabled)
        let context = FakeContext(Self.seerr())
        model.query = "  inception "
        await model.search(context)
        #expect(model.resultsFor == "inception" && model.results.count == 3 && !model.searching)
        model.query = ""
        await model.search(context)
        #expect(model.results.isEmpty && model.resultsFor.isEmpty)
    }

    @Test func requestSeasons() async {
        let fake = Self.seerr()
        let context = FakeContext(fake)
        let model = MediaDetailModel(kind: .tv, tmdbId: 95480, preview: MediaSummary(title: "Sherlock Holmes", year: nil, posterPath: nil))
        #expect(model.title == "Sherlock Holmes")
        await model.load(context)
        let seasons = model.detail?.requestableSeasons ?? []
        #expect(seasons == [4, 5])
        await model.request(seasons: [], context)
        #expect(await fake.recorder.writes.isEmpty)
        await model.request(seasons: seasons, context)
        let body = await fake.recorder.writes.first?.bodyText
        #expect(body == #"{"mediaId":95480,"mediaType":"tv","seasons":[4,5],"tvdbId":393264}"#)
        #expect(context.prompts == ["Request Sherlock Holmes, Seasons 4–5"])
        #expect(model.outcome?.succeeded == true && !model.working)
    }

    @Test func failedWriteIsReported() async {
        let fake = FakeGateway { method, _, _ in
            method == "POST"
                ? .body(409, #"{"message": "Request for this media already exists."}"#)
                : .fixture("seerr-movie")
        }
        let context = FakeContext(fake)
        let model = MediaDetailModel(kind: .movie, tmdbId: 693134)
        await model.load(context)
        await model.request(context)
        #expect(model.outcome?.succeeded == false)
        #expect(model.outcome?.message == "Request for this media already exists.")
        #expect(context.errors.count == 1)
    }

    @Test func downloadsKeepWhatWorked() async {
        let fake = FakeGateway { _, path, _ in
            path == "/v1/radarr/api/v3/queue" ? .fixture("radarr-queue") : .body(502, #"{"error": {"code": "upstream_down", "message": "sonarr did not respond"}}"#)
        }
        let context = FakeContext(fake)
        let model = DownloadsModel(cache: .disabled)
        await model.refresh(context)
        #expect(model.items.map(\.app) == [.radarr, .radarr])
        #expect(model.error?.isTransient == true)
        #expect(model.loaded)

        let dune = model.items[1]
        await model.togglePause(dune, context)
        let write = await fake.recorder.writes.first
        #expect(write?.gatewayPath == "/v1/qbit/api/v2/torrents/pause")
        #expect(write?.bodyText == "hashes=e3b0c44298fc1c149afbf4c8996fb92427ae41e4")
        // qBittorrent (behind the same fake) didn't answer: the failure is shown, not swallowed.
        #expect(model.outcome?.succeeded == false)
    }

    @Test func torrentActions() async {
        let fake = FakeGateway { method, _, _ in method == "GET" ? .fixture("qbit-torrents") : .empty(200) }
        let context = FakeContext(fake)
        let model = TorrentsModel(cache: .disabled)
        model.filter = .downloading
        await model.refresh(context)
        #expect(model.shown == .downloading && model.torrents.count == 4)
        #expect(model.downloadSpeed == 3940392)
        await model.perform(.recheck, on: model.torrents[2], context)
        #expect(context.prompts == ["Recheck Some.Movie.2023.720p.WEB-DL"])
        #expect(model.outcome?.message == "Rechecking Some.Movie.2023.720p.WEB-DL")
        #expect(await fake.recorder.writes.map(\.gatewayPath) == ["/v1/qbit/api/v2/torrents/recheck"])
        #expect(model.working.isEmpty)
    }

    /// Face ID restarts a screen's refresh while a write's own refresh runs; a
    /// slow older answer must not replace a newer one.
    @Test func newestRefreshWins() async throws {
        let calls = Counter()
        let fake = FakeGateway { _, _, _ in
            calls.next() == 1 ? .slow(.fixture("qbit-torrents")) : .body(200, "[]")
        }
        let context = FakeContext(fake)
        let model = TorrentsModel(cache: .disabled)
        let older = Task { await model.refresh(context) }
        try await Task.sleep(for: .milliseconds(50))
        await model.refresh(context)
        await older.value
        #expect(model.torrents.isEmpty && model.shown == .all)
    }

    @Test func missingAndSeries() async {
        let fake = FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/radarr/api/v3/wanted/missing"): .fixture("radarr-missing")
            case ("GET", "/v1/sonarr/api/v3/wanted/missing"): .fixture("sonarr-missing")
            case ("GET", "/v1/sonarr/api/v3/series/12"): .fixture("sonarr-series")
            case ("GET", "/v1/sonarr/api/v3/episode"): .fixture("sonarr-episodes")
            case ("POST", _): .body(201, #"{"id": 1}"#)
            case ("PUT", _): .body(202, "[]")
            default: .empty(404)
            }
        }
        let context = FakeContext(fake)
        let missing = MissingModel(cache: .disabled)
        await missing.refresh(context)
        #expect(missing.movies.first?.title == "Arrival" && missing.totalMovies == 3 && missing.totalEpisodes == 57)
        await missing.search(missing.episodes[0], context)
        #expect(missing.searched == ["episode-501"])
        #expect(context.prompts == ["Search for Sherlock Holmes S06E04"])

        let series = ArrSeriesModel(id: 12)
        await series.load(context)
        #expect(series.series?.title == "Sherlock Holmes" && series.seasons.map(\.number) == [6, 5, 0])
        let episode = series.seasons[0].episodes[0]
        #expect(episode.isMonitored)
        await series.setMonitored(episode, false, context)
        #expect(series.seasons[0].episodes[0].isMonitored == false)
        await series.setMonitored(false, context)
        #expect(series.series?.isMonitored == false)
        await series.searchSeason(6, context)
        let bodies = await fake.recorder.writes.map(\.bodyText)
        #expect(bodies.last == #"{"name":"SeasonSearch","seasonNumber":6,"seriesId":12}"#)
    }

    @Test func cachedFirst() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "treasurr-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ResponseCache(directory: directory)
        let context = FakeContext(Self.seerr())
        let first = RequestsModel(cache: cache)
        #expect(first.recent.isEmpty)
        await first.refresh(context)
        await first.loadSummary(first.pending[0], context)

        // A new model (the next launch) shows the last lists and titles before any call.
        let next = RequestsModel(cache: cache)
        #expect(next.recent.isEmpty)
        next.restore()
        #expect(next.recent.map(\.id) == [41, 40, 39])
        #expect(next.pending.map(\.id) == [41])
        #expect(next.summary(next.pending[0])?.title == "Dune: Part Two")
        #expect(!next.loaded)

        cache.clear()
        let cleared = RequestsModel(cache: cache)
        cleared.restore()
        #expect(cleared.recent.isEmpty)
    }
}
