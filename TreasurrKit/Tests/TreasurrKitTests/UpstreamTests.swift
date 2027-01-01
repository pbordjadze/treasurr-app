import Foundation
import Testing
@testable import TreasurrKit

// Seerr, Radarr, Sonarr and qBittorrent shapes as they come through the
// passthrough. The fixtures are written from the upstream APIs' documented
// shapes, not captured (see Fixtures.swift).

@Suite("Seerr")
struct SeerrTests {
    @Test func search() throws {
        let page = Fixtures.load(SeerrPage<SeerrResult>.self, "seerr-search")
        #expect(page.totalPages == 3)
        let results = page.results.filter { $0.kind != nil }
        #expect(results.map(\.id) == ["movie-27205", "tv-1396", "tv-60059"])
        #expect(results[0].displayTitle == "Inception" && results[0].year == "2010")
        #expect(results[0].mediaInfo?.state == MediaState("Ready to watch", .ready))
        #expect(results[1].displayTitle == "Breaking Bad" && results[1].mediaInfo == nil)
        #expect(results[0].byline == "2010 · Movie" && results[1].byline == "2008 · Show")
        #expect(results[2].mediaInfo?.state?.label == "Partly available")
        #expect(TMDB.poster(results[0].posterPath) == "https://image.tmdb.org/t/p/w342/oYuLEt3zVCKq57qu2F8dT7NIa6f.jpg")
        #expect(TMDB.poster(results[2].posterPath) == nil)
    }

    @Test func requests() {
        let page = Fixtures.load(SeerrRequestPage.self, "seerr-requests")
        #expect(page.pageInfo?.results == 3)
        let (pending, downloading, declined) = (page.results[0], page.results[1], page.results[2])

        #expect(pending.isPending && pending.kind == .movie && pending.mediaKey == "movie-693134")
        #expect(pending.state == MediaState("Waiting for approval", .waiting))
        #expect(pending.requestedBy?.name == "sam")
        #expect(pending.created != nil)
        #expect(pending.seasonsLabel == nil)

        #expect(downloading.kind == .tv && downloading.seasonsLabel == "Season 6")
        #expect(downloading.state.label == "Downloading 45%")
        #expect(abs((downloading.state.progress ?? 0) - 0.45) < 0.001)

        #expect(declined.state == MediaState("Declined", .problem))
        #expect(declined.requestedBy?.name == "jo")
    }

    @Test func movieDetail() {
        let detail = MediaDetail(movie: Fixtures.load(SeerrMovie.self, "seerr-movie"))
        #expect(detail.title == "Dune: Part Two" && detail.year == "2024")
        #expect(detail.facts == ["2h 47m", "Science Fiction", "Adventure"])
        #expect(detail.tagline == "Long live the fighters.")
        #expect(!detail.canRequest)
        #expect(detail.pendingRequests.map(\.id) == [41])
        #expect(detail.mediaInfo?.state?.label == "Waiting for approval")
    }

    @Test func showDetail() {
        let detail = MediaDetail(tv: Fixtures.load(SeerrTV.self, "seerr-tv"))
        #expect(detail.title == "Sherlock Holmes" && detail.kind == .tv)
        #expect(detail.seasons == [1, 2, 3, 4, 5])
        #expect(detail.tvdbId == 393264)
        #expect(detail.tagline == nil)
        #expect(detail.facts.first == "5 seasons")
        // 1 and 2 are in the library, 3 is requested; the declined request for 4
        // and the 4K one for 5 don't count.
        #expect(detail.requestableSeasons == [4, 5])
        #expect(detail.canRequest)
        #expect(detail.mediaInfo?.externalServiceId == 12)
    }

    @Test func requestableSeasons() throws {
        #expect(Seerr.requestableSeasons([0, 1, 2], media: nil) == [1, 2])
        // Seerr's rules: deleted seasons and completed requests free a season up;
        // a blocked season stays taken.
        let media = try APIClient.decode(SeerrMediaInfo.self, from: Data("""
            {"status": 4, "seasons": [{"seasonNumber": 1, "status": 7}, {"seasonNumber": 2, "status": 6}, {"seasonNumber": 3, "status": 5}],
             "requests": [{"id": 1, "status": 5, "seasons": [{"seasonNumber": 1}]}, {"id": 2, "status": 4, "seasons": [{"seasonNumber": 4}]}]}
            """.utf8))
        #expect(Seerr.requestableSeasons([1, 2, 3, 4, 5], media: media) == [1, 5])
        #expect(Seerr.seasonsLabel([3, 1, 2]) == "Seasons 1–3")
        #expect(Seerr.seasonsLabel([1, 3, 5]) == "Seasons 1, 3, 5")
        #expect(Seerr.seasonsLabel([]) == nil)
    }

    @Test func tmdbImages() {
        #expect(TMDB.backdrop("/x.jpg") == "https://image.tmdb.org/t/p/w780/x.jpg")
        #expect(TMDB.poster("x.jpg") == nil)
        #expect(TMDB.poster("/../x.jpg") == nil)
        #expect(TMDB.poster("/x.jpg?y=1") == nil)
        #expect(TMDB.isImageURL("https://image.tmdb.org/t/p/w342/x.jpg"))
        #expect(!TMDB.isImageURL("http://image.tmdb.org/t/p/w342/x.jpg"))
        #expect(!TMDB.isImageURL("https://image.tmdb.org.evil.example/x.jpg"))
        #expect(!TMDB.isImageURL("/v1/img/jellyfin/Items/x/Images/Primary"))
    }
}

@Suite("Radarr and Sonarr")
struct ArrTests {
    @Test func queues() {
        let radarr = Fixtures.load(ArrPage<ArrQueueRecord>.self, "radarr-queue").records
        let sonarr = Fixtures.load(ArrPage<ArrQueueRecord>.self, "sonarr-queue").records
        let items = DownloadItem.merge(radarr: radarr, sonarr: sonarr)
        #expect(items.count == 4)

        let blocked = items[0]
        #expect(blocked.title == "Some Movie" && blocked.status == "Can't import")
        #expect(blocked.problem?.hasPrefix("Not an upgrade") == true)
        #expect(blocked.torrentHash == nil)

        let dune = items[1]
        #expect(dune.title == "Dune: Part Two" && dune.subtitle == "2024")
        #expect(dune.detail == "75% · 12m left")
        #expect(dune.poster == "/v1/img/radarr/api/v3/mediacover/42/poster-500.jpg")
        #expect(dune.torrentHash == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4")
        #expect(dune.movieId == 42 && dune.problem == nil)

        let episode = items[2]
        #expect(episode.subtitle == "S06E04 · A Study in Scarlet")
        #expect(episode.isPaused && episode.detail == "Paused · 45%")
        #expect(episode.poster == "/v1/img/sonarr/api/v3/mediacover/12/poster-500.jpg")
        #expect(episode.seriesId == 12)

        let queued = items[3]
        #expect(queued.subtitle == "S01E01" && queued.status == "Queued" && queued.progress == 0)
    }

    @Test func posters() {
        #expect(ArrPoster.path(.radarr, id: 7, []) == nil)
        #expect(ArrPoster.path(.radarr, id: 7, [ArrImage(coverType: "fanart", url: "/MediaCover/7/fanart.jpg")]) == nil)
        // The queue, calendar and wanted lists carry remote URLs; the id is what counts.
        #expect(ArrPoster.path(.sonarr, id: 12, [ArrImage(coverType: "poster", url: "https://artworks.thetvdb.com/banners/x.jpg")])
            == "/v1/img/sonarr/api/v3/mediacover/12/poster-500.jpg")
        #expect(ArrPoster.path(.radarr, id: 7, [ArrImage(coverType: "poster", url: "/radarr/MediaCover/7/poster.jpg?lastWrite=1")])
            == "/v1/img/radarr/api/v3/mediacover/7/poster-500.jpg")
    }

    @Test func movie() {
        let movie = Fixtures.load(ArrMovie.self, "radarr-movie")
        #expect(movie.title == "Inception" && !movie.isMonitored)
        #expect(movie.fileState == MediaState("Downloaded · Bluray-1080p", .ready))
        #expect(movie.poster == "/v1/img/radarr/api/v3/mediacover/3/poster-500.jpg")
        #expect(movie.facts == ["2010", "148 min"])
        #expect(movie.missingLine == "2010 · Downloaded · Bluray-1080p")
    }

    @Test func missing() {
        let movies = MissingModel.sorted(Fixtures.load(ArrPage<ArrMovie>.self, "radarr-missing").records)
        #expect(movies.map(\.title) == ["Arrival", "Zodiac", "Avatar: Fire and Ash"])
        #expect(movies[0].fileState == MediaState("Missing", .waiting))
        #expect(movies[2].fileState.label.hasPrefix("Out "))

        let episodes = Fixtures.load(ArrPage<ArrEpisode>.self, "sonarr-missing")
        #expect(episodes.totalRecords == 57)
        #expect(episodes.records[0].series?.title == "Sherlock Holmes")
        #expect(episodes.records[0].aired != nil)
        #expect(episodes.records[0].missingLine.hasPrefix("S06E04 · A Study in Scarlet · "))
        #expect(movies[0].missingLine == "2016 · Missing")
    }

    @Test func series() {
        let series = Fixtures.load(ArrSeries.self, "sonarr-series")
        #expect(series.isMonitored && series.network == "Apple TV+")
        #expect(series.statistics?.episodeFileCount == 9)
        #expect(series.facts == ["2022", "Apple TV+", "Continuing"])
        #expect(series.episodesState == MediaState("9 of 10 episodes downloaded", .working, progress: 0.9))
        let seasons = ArrSeasonGroup.group(Fixtures.load([ArrEpisode].self, "sonarr-episodes"))
        #expect(seasons.map(\.number) == [6, 5, 0])
        #expect(seasons[1].episodes.map(\.episodeNumber) == [1, 2])
        #expect(seasons[1].downloaded == 2 && seasons[0].downloaded == 0)
        #expect(seasons[2].title == "Specials")
    }
}

@Suite("qBittorrent")
struct QBitTests {
    @Test func torrents() {
        let list = Fixtures.load([Torrent].self, "qbit-torrents")
        #expect(list.count == 4)
        let (downloading, seeding, paused, broken) = (list[0], list[1], list[2], list[3])
        #expect(downloading.phase == .downloading && downloading.etaLabel == "12m")
        #expect(downloading.actions == [.pause, .recheck, .reannounce])
        #expect(downloading.added != nil)
        #expect(seeding.phase == .seeding && seeding.etaLabel == nil)
        #expect(paused.isPaused && paused.phase == .paused && paused.actions == [.resume, .recheck])
        #expect(broken.phase == .error && broken.category == nil)
    }

    @Test func actionBodies() {
        let hash = "E3B0C44298FC1C149AFBF4C8996FB92427AE41E4"
        #expect(TorrentAction.body(hashes: [hash]).map { String(decoding: $0, as: UTF8.self) }
            == "hashes=e3b0c44298fc1c149afbf4c8996fb92427ae41e4")
        #expect(TorrentAction.body(hashes: ["all"]) == nil)
        #expect(TorrentAction.body(hashes: []) == nil)
        #expect(TorrentAction.body(hashes: Array(repeating: hash.lowercased(), count: 101)) == nil)
        #expect(TorrentPhase(state: "stoppedDL") == .paused)
        #expect(TorrentPhase(state: "forcedMetaDL") == .downloading)
    }
}

// The exact calls the app makes. treasurr-api's TestAppWriteBodies feeds the
// same method, path, content type and body to the gateway's validators, so a
// change on either side that breaks the other fails a test.
@Suite("Passthrough calls")
struct PassthroughTests {
    static func gateway() -> FakeGateway {
        FakeGateway { method, path, _ in
            switch (method, path) {
            case ("POST", "/v1/seerr/api/v1/request"):
                .body(201, #"{"id": 50, "status": 2, "type": "tv", "seasons": []}"#)
            case ("POST", "/v1/radarr/api/v3/command"), ("POST", "/v1/sonarr/api/v3/command"):
                .body(201, #"{"id": 9001, "name": "x", "status": "queued"}"#)
            case ("PUT", _):
                .body(202, "[]")
            default:
                .empty(200)
            }
        }
    }

    @Test func writes() async throws {
        let fake = Self.gateway()
        let client = fake.client
        try await client.seerrRequest(.movie(693134))
        try await client.seerrRequest(.tv(95480, tvdbId: 393264, seasons: [5, 4]))
        try await client.seerrRequest(.tv(95480, tvdbId: nil, seasons: [1]))
        try await client.seerrApprove(41)
        try await client.seerrDecline(41)
        try await client.arrCommand(.moviesSearch(movieIds: [42]))
        try await client.arrCommand(.seriesSearch(seriesId: 12))
        try await client.arrCommand(.seasonSearch(seriesId: 12, seasonNumber: 6))
        let command = try await client.arrCommand(.episodeSearch(episodeIds: [501]))
        try await client.radarrSetMonitored(movieIds: [3], false)
        try await client.sonarrSetMonitored(seriesIds: [12], true)
        try await client.sonarrSetMonitored(episodeIds: [501, 502], false)
        for action in TorrentAction.allCases {
            try await client.torrents(action, hashes: ["E3B0C44298FC1C149AFBF4C8996FB92427AE41E4"])
        }
        #expect(command.id == 9001)

        let seen = await fake.recorder.writes.map { request in
            [request.httpMethod ?? "", request.gatewayPath, request.value(forHTTPHeaderField: "Content-Type") ?? "", request.bodyText]
        }
        let json = "application/json"
        let form = "application/x-www-form-urlencoded"
        let hash = "hashes=e3b0c44298fc1c149afbf4c8996fb92427ae41e4"
        #expect(seen == [
            ["POST", "/v1/seerr/api/v1/request", json, #"{"mediaId":693134,"mediaType":"movie"}"#],
            ["POST", "/v1/seerr/api/v1/request", json, #"{"mediaId":95480,"mediaType":"tv","seasons":[4,5],"tvdbId":393264}"#],
            ["POST", "/v1/seerr/api/v1/request", json, #"{"mediaId":95480,"mediaType":"tv","seasons":[1]}"#],
            ["POST", "/v1/seerr/api/v1/request/41/approve", "", ""],
            ["POST", "/v1/seerr/api/v1/request/41/decline", "", ""],
            ["POST", "/v1/radarr/api/v3/command", json, #"{"movieIds":[42],"name":"MoviesSearch"}"#],
            ["POST", "/v1/sonarr/api/v3/command", json, #"{"name":"SeriesSearch","seriesId":12}"#],
            ["POST", "/v1/sonarr/api/v3/command", json, #"{"name":"SeasonSearch","seasonNumber":6,"seriesId":12}"#],
            ["POST", "/v1/sonarr/api/v3/command", json, #"{"episodeIds":[501],"name":"EpisodeSearch"}"#],
            ["PUT", "/v1/radarr/api/v3/movie/editor", json, #"{"monitored":false,"movieIds":[3]}"#],
            ["PUT", "/v1/sonarr/api/v3/series/editor", json, #"{"monitored":true,"seriesIds":[12]}"#],
            ["PUT", "/v1/sonarr/api/v3/episode/monitor", json, #"{"episodeIds":[501,502],"monitored":false}"#],
            ["POST", "/v1/qbit/api/v2/torrents/pause", form, hash],
            ["POST", "/v1/qbit/api/v2/torrents/resume", form, hash],
            ["POST", "/v1/qbit/api/v2/torrents/recheck", form, hash],
            ["POST", "/v1/qbit/api/v2/torrents/reannounce", form, hash],
        ])
        // Writes never carry a query string (the gateway refuses them).
        #expect(await fake.recorder.writes.allSatisfy { $0.url?.query == nil })
    }

    @Test func reads() async throws {
        let fake = FakeGateway { _, path, _ in
            switch path {
            case "/v1/seerr/api/v1/search": .fixture("seerr-search")
            case "/v1/qbit/api/v2/torrents/info": .fixture("qbit-torrents")
            case "/v1/sonarr/api/v3/wanted/missing": .fixture("sonarr-missing")
            default: .empty(404)
            }
        }
        let client = fake.client
        _ = try await client.seerrSearch("Romeo + Juliet's (1996)")
        _ = try await client.torrents(.paused)
        _ = try await client.sonarrMissing()
        let urls = await fake.recorder.requests.map { $0.url?.absoluteString ?? "" }
        #expect(urls == [
            "https://example.com/treasurr/v1/seerr/api/v1/search?page=1&query=Romeo%20%2B%20Juliet%27s%20%281996%29",
            "https://example.com/treasurr/v1/qbit/api/v2/torrents/info?filter=paused&reverse=true&sort=added_on",
            "https://example.com/treasurr/v1/sonarr/api/v3/wanted/missing?includeSeries=true&monitored=true&page=1&pageSize=50&sortDirection=descending&sortKey=episodes.airDateUtc",
        ])
    }

    @Test func nothingLeftToRequest() async {
        let fake = FakeGateway { _, _, _ in .body(202, #"{"message": "No seasons available to request"}"#) }
        await #expect(throws: APIError.server(status: 202, code: "not_requested", message: "No seasons available to request")) {
            try await fake.client.seerrRequest(.tv(1, tvdbId: nil, seasons: [1]))
        }
    }

    @Test func upstreamErrors() {
        let conflict = APIError.from(status: 409, data: Data(#"{"message": "Request for this media already exists."}"#.utf8))
        #expect(conflict == .server(status: 409, code: "http_409", message: "Request for this media already exists."))
        #expect(conflict.localizedDescription == "Request for this media already exists.")
        let validation = APIError.from(status: 400, data: Data(#"[{"propertyName": "MovieIds", "errorMessage": "Must not be empty."}]"#.utf8))
        #expect(validation == .server(status: 400, code: "http_400", message: "Must not be empty."))
        // The gateway's own shape still wins.
        let gateway = APIError.from(status: 403, data: Data(#"{"error": {"code": "not_allowed", "message": "no"}}"#.utf8))
        #expect(gateway == .server(status: 403, code: "not_allowed", message: "no"))
        #expect(APIError.from(CancellationError()) == nil)
    }
}
