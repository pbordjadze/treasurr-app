import Foundation
import Testing
@testable import TreasurrKit

private func decode<T: Decodable>(_ json: String, as type: T.Type = T.self) throws -> T {
    try APIClient.decode(T.self, from: Data(json.utf8))
}

private let movies = #"""
[{"id":1,"title":"The Ächo","sortTitle":"acho","year":1990,"monitored":true,"hasFile":true,"isAvailable":true,"sizeOnDisk":50,
  "added":"2026-01-02T00:00:00Z","rootFolderPath":"/one/","qualityProfileId":4,"tags":[7],"ratings":{"imdb":{"value":8.0},"rottenTomatoes":{"value":60}},
  "images":[{"coverType":"poster"}],"movieFile":{"id":9,"size":50,"dateAdded":"2026-03-01T00:00:00Z","quality":{"quality":{"name":"WEBDL-1080p"}}}},
 {"id":2,"title":"Beta","sortTitle":"beta","year":2020,"monitored":true,"hasFile":false,"isAvailable":true,"sizeOnDisk":0,
  "added":"2026-01-03T00:00:00Z","rootFolderPath":"/one","qualityProfileId":5,"tags":[],"images":null},
 {"id":3,"title":"Gamma","sortTitle":"gamma","year":2030,"monitored":true,"hasFile":false,"isAvailable":false,"added":"2026-01-01T00:00:00Z","rootFolderPath":"/two"},
 {"id":4,"title":"Delta","sortTitle":"delta","year":2000,"monitored":false,"hasFile":false,"isAvailable":true,"added":"2025-01-01T00:00:00Z","rootFolderPath":"/two"}]
"""#

private let options = #"""
{"profiles":[{"id":4,"name":"HD"},{"id":5,"name":"UHD"}],"folders":[{"id":1,"path":"/one/","freeSpace":5,"accessible":true},{"id":2,"path":"/two","accessible":true}],
 "tags":[{"id":7,"label":"kids"}]}
"""#

/// A release as the gateway sends it, with some fields changed (`extra` is JSON).
private func release(_ id: String, _ extra: String) -> String {
    let base = #"{"title":"Show.S01.1080p-GRP","size":5,"ageMinutes":90,"protocol":"torrent","indexer":"T","quality":"WEBDL-1080p","resolution":1080,"proper":false,"repack":false,"languages":["English"],"formats":[],"score":0,"flags":[],"rejections":[],"rejected":false,"allowed":true,"weight":1,"fullSeason":false,"seasons":[1],"episodes":[2]}"#
    func object(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
    }
    var merged = object(base).merging(object(extra)) { _, new in new }
    merged["id"] = id
    return String(decoding: (try? JSONSerialization.data(withJSONObject: merged)) ?? Data(), as: UTF8.self)
}

private func page(_ records: [String], full: Bool) -> String {
    #"{"page":1,"pageSize":\#(full ? records.count : 50),"totalRecords":99,"records":[\#(records.joined(separator: ","))]}"#
}
private func event(_ id: Int, _ date: String, _ type: String = "grabbed") -> String {
    #"{"id":\#(id),"eventType":"\#(type)","date":"\#(date)T00:00:00Z","sourceTitle":"/x/y/File \#(id)","data":{"indexer":"T (Prowlarr)","downloadUrl":"https://secret.example","torrentInfoHash":null}}"#
}

@MainActor
struct ArrManageTests {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "treasurr-\(UUID().uuidString)")! }

    @Test func librarySortsAndFilters() throws {
        let all: [ArrMovie] = try decode(movies)
        func ids(_ change: (inout LibraryChoices<ArrMovie>) -> Void, _ search: String = "") -> [Int] {
            var choices = LibraryChoices<ArrMovie>()
            change(&choices)
            return choices.apply(all, search: search).map(\.id)
        }
        #expect(ids { _ in } == [2, 1, 3, 4])
        #expect(ids { $0.order = .byTitle; $0.ascending = true } == [1, 2, 4, 3])
        #expect(ids { $0.order = .byYear } == [3, 2, 4, 1])
        #expect(ids { $0.order = .byRating }.first == 1)
        #expect(ids { $0.order = .byGrabbed }.first == 1)
        #expect(ids { $0.filter = .missing } == [2])
        #expect(ids { $0.filter = .wanted } == [2, 3])
        #expect(ids { $0.filter = .dangling } == [4])
        #expect(ids { $0.filter = .downloaded } == [1])
        #expect(ids { $0.folder = "/one" } == [2, 1])
        #expect(ids { $0.tag = 7 } == [1])
        #expect(ids { $0.profile = 5 } == [2])
        #expect(ids({ _ in }, "the acho") == [1])
        #expect(all[0].ratings?.movieScore == 7)
    }

    @Test func showOrders() throws {
        let shows: [ArrSeries] = try decode(#"""
        [{"id":1,"title":"A","monitored":true,"status":"ended","statistics":{"episodeCount":4,"episodeFileCount":4}},
         {"id":2,"title":"B","monitored":true,"status":"continuing","nextAiring":"2027-03-01T00:00:00Z","statistics":{"episodeCount":4,"episodeFileCount":1}},
         {"id":3,"title":"C","monitored":false,"status":"continuing","nextAiring":"2027-02-01T00:00:00Z","statistics":{"episodeCount":0,"episodeFileCount":0}}]
        """#)
        var choices = LibraryChoices<ArrSeries>()
        choices.order = .byNextAiring
        #expect(choices.apply(shows).map(\.id) == [3, 2, 1])
        choices.filter = .missing
        #expect(choices.apply(shows).map(\.id) == [2])
        choices.filter = .dangling
        #expect(choices.apply(shows).map(\.id) == [3])
        choices.filter = .ended
        #expect(choices.apply(shows).map(\.id) == [1])
    }

    @Test func libraryRemembersItsOrderAndKeepsTheLastCopy() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "treasurr-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ResponseCache(directory: directory)
        let settings = defaults()
        let context = FakeContext(FakeGateway { _, path, _ in
            path.hasSuffix("/library") ? .body(200, movies) : .body(200, options)
        })
        let model = LibraryModel<ArrMovie>(cache: cache, settings: settings)
        await model.refresh(context)
        #expect(model.summary == "4 movies" && model.options?.profileName(5) == "UHD" && model.folders == ["/one", "/two"])
        model.choices.filter = .wanted
        #expect(model.visible.map(\.id) == [2, 3] && model.summary == "2 of 4 movies")

        let next = LibraryModel<ArrMovie>(cache: cache, settings: settings)
        #expect(next.choices.filter == .wanted)
        await next.refresh(FakeContext(FakeGateway { _, _, _ in .empty(502) }))
        #expect(next.visible.map(\.id) == [2, 3] && next.error != nil)
    }

    @Test func adding() async throws {
        let fake = FakeGateway { method, path, query in
            switch (method, path) {
            case ("GET", "/v1/radarr/api/v3/movie/lookup"):
                .body(200, query["term"] == "beta" ? #"""
                [{"title":"Beta","tmdbId":12,"year":2020,"remotePoster":"https://image.tmdb.org/t/p/original/b.jpg","ratings":{"imdb":{"value":5}}},
                 {"id":2,"title":"Beta 2","tmdbId":13,"year":2024,"remotePoster":"https://elsewhere.example/x.jpg"},{"title":"No id","tmdbId":0}]
                """# : "[]")
            case ("GET", "/v1/arr/radarr/options"): .body(200, options)
            case ("POST", "/v1/arr/radarr/add"): .body(200, #"{"id":77}"#)
            default: .empty(404)
            }
        }
        let context = FakeContext(fake)
        let settings = defaults()
        let model = AddTitleModel(.radarr, settings: settings)
        await model.search(" beta ", context)
        #expect(model.results.map(\.title) == ["Beta", "Beta 2"] && model.searched == "beta")
        #expect(model.results[0].poster == "https://image.tmdb.org/t/p/w342/b.jpg" && model.results[1].poster == nil)
        #expect(model.results[0].inLibrary == nil && model.results[1].inLibrary == 2)
        model.order = .year
        #expect(model.sorted.first?.title == "Beta 2")
        await model.loadOptions(context)
        #expect(model.choices.profileId == 4 && model.choices.folderId == 1)
        model.choices.profileId = 5
        model.choices.tags = [7]
        #expect(await model.add(model.results[0], context) == 77)
        #expect(context.prompts == ["Add Beta"])
        let body = await fake.recorder.writes.last?.bodyText
        #expect(body == #"{"availability":"released","folderId":1,"id":12,"monitor":"movieOnly","profileId":5,"search":true,"tags":[7]}"#)
        #expect(AddTitleModel(.radarr, settings: settings).choices.profileId == 5)
        #expect(AddTitleModel(.sonarr, settings: settings).choices.seriesType == .standard)
    }

    @Test func editingSendsOnlyWhatChanged() async throws {
        let fake = FakeGateway { method, _, _ in .body(200, method == "GET" ? options : #"{"ok":true}"#) }
        let context = FakeContext(fake)
        let all: [ArrMovie] = try decode(movies)
        let model = EditTitleModel(all[0])
        await model.load(context)
        #expect(model.folderId == 1 && !model.hasChanges)
        #expect(await model.save(context) == false)
        model.folderId = 2
        model.tags = []
        #expect(model.movesFiles)
        #expect(await model.save(context))
        #expect(await fake.recorder.writes.map(\.bodyText) == [#"{"folderId":2,"id":1,"tags":[]}"#])
        #expect(context.prompts == ["Change The Ächo and move its files"])
    }

    @Test func releasesArePolled() async throws {
        let counter = Counter()
        let fake = FakeGateway { method, path, query in
            if method == "POST" { return .body(200, #"{"title":"x"}"#) }
            #expect(path == "/v1/arr/sonarr/releases" && query["seriesId"] == "3" && query["season"] == "1")
            let n = counter.next()
            #expect((query["again"] == "1") == (n == 1))
            return .body(200, n < 3 ? #"{"state":"searching","releases":[]}"# : """
            {"state":"done","releases":[\(release("a", #"{"weight":2,"flags":["G_Freeleech"],"seeders":9}"#)),
             \(release("b", #"{"rejected":true,"rejections":["No"],"fullSeason":true,"episodes":[]}"#))]}
            """)
        }
        let context = FakeContext(fake)
        let settings = defaults()
        let model = ReleasesModel(.season(seriesId: 3, season: 1), settings: settings, pause: .milliseconds(1))
        await model.load(again: true, context)
        #expect(model.visible.map(\.id) == ["b", "a"] && !model.searching && model.loaded)
        #expect(model.releases[1].coverage == "S01 · whole season" && model.releases[0].coverage == "S01E02")
        model.choices.freeleechOnly = true
        #expect(model.visible.map(\.id) == ["a"])
        model.choices.clearFilters()
        model.choices.pack = .season
        #expect(model.visible.map(\.id) == ["b"])
        model.choices.clearFilters()
        model.choices.order = .bySeeders
        #expect(model.visible.map(\.id) == ["a", "b"])
        model.choices.approvedOnly = true
        #expect(model.visible.map(\.id) == ["a"])
        // The order is remembered, a filter isn't.
        let next = ReleasesModel(.movie(1), settings: settings)
        #expect(next.choices.order == .bySeeders && !next.choices.isFiltered)
        #expect(await model.grab(model.visible[0], context))
        #expect(model.grabbed == ["a"])
        #expect(await fake.recorder.writes.map(\.bodyText) == [#"{"id":"a"}"#])
    }

    @Test func failedReleaseSearch() async {
        let context = FakeContext(FakeGateway { _, _, _ in .body(200, #"{"state":"failed","error":"Nobody home","releases":[]}"#) })
        let model = ReleasesModel(.movie(1), settings: nil)
        await model.load(context)
        #expect(model.problem == "Nobody home" && !model.loaded)
    }

    @Test func historyMergesBothInOrder() async throws {
        let fake = FakeGateway { _, path, query in
            if path == "/v1/radarr/api/v3/history" {
                return query["page"] == "1"
                    ? .body(200, page([event(1, "2026-12-30"), event(2, "2026-12-20")], full: true))
                    : .body(200, page([event(3, "2026-12-10")], full: false))
            }
            return .body(200, page([event(1, "2026-12-25", "downloadFailed"), event(2, "2026-12-15")], full: false))
        }
        let context = FakeContext(fake)
        let model = ArrHistoryModel()
        await model.refresh(context)
        // Sonarr's older one waits until Radarr has caught up.
        #expect(model.items.map(\.id) == ["radarr-1", "sonarr-1", "radarr-2"] && model.hasMore)
        await model.more(context)
        #expect(model.items.map(\.id) == ["radarr-1", "sonarr-1", "radarr-2", "sonarr-2", "radarr-3"] && !model.hasMore)
        let first = model.items[0].event
        #expect(first.source == "File 1" && first.indexer == "T" && first.kind == .grabbed)
        #expect(!first.details.contains { $0.value.contains("secret") })
        #expect(await fake.recorder.requests.count == 3)
    }

    @Test func calendarGroupsByDay() async throws {
        let now = GatewayDate.parse("2027-01-10T12:00:00Z")!
        let fake = FakeGateway { _, path, _ in
            path.contains("radarr")
                ? .body(200, #"[{"id":1,"title":"Film","monitored":true,"inCinemas":"2020-01-01T00:00:00Z","digitalRelease":"2027-01-12T00:00:00Z"}]"#)
                : .body(200, #"""
                [{"id":5,"seasonNumber":1,"episodeNumber":1,"title":"Pilot","airDateUtc":"2027-01-11T17:00:00Z","monitored":true,"series":{"id":2,"title":"Show","monitored":true}},
                 {"id":6,"seasonNumber":0,"episodeNumber":3,"airDateUtc":"2027-01-11T16:00:00Z","monitored":false,"series":{"id":2,"title":"Show","monitored":true}}]
                """#)
        }
        let context = FakeContext(fake)
        let model = ArrCalendarModel(settings: nil, now: now)
        await model.refresh(context)
        #expect(model.days.map { $0.entries.map(\.id) } == [["episode-6", "episode-5"], ["movie-1-Digital release"]])
        #expect(model.days[0].entries[1].badge == "Series premiere")
        model.choices.hideSpecials = true
        #expect(model.days[0].entries.map(\.id) == ["episode-5"])
        model.choices.show = .movies
        #expect(model.days.count == 1)
        let end = model.end
        await model.later(context)
        #expect(model.end > end)
        let start = model.start
        await model.earlier(context)
        #expect(model.start < start)
    }

    @Test func queueAndImport() async throws {
        let blocked = Fixtures.data("radarr-queue")
        let text = String(decoding: blocked, as: UTF8.self)
            .replacingOccurrences(of: #""trackedDownloadState": "downloading""#, with: #""trackedDownloadState": "importBlocked""#)
        let fake = FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/radarr/api/v3/queue"): .body(200, text)
            case ("GET", "/v1/sonarr/api/v3/queue"): .fixture("sonarr-queue")
            case ("GET", "/v1/arr/radarr/import"): .body(200, #"""
                [{"id":1,"name":"a.mkv","size":5,"quality":"WEBDL-1080p","languages":["English"],"title":"Film","episodes":[],"rejections":[],"ready":true,"replaces":false},
                 {"id":2,"name":"b.mkv","size":5,"quality":"WEBDL-1080p","languages":[],"title":"Show","season":2,"episodes":[3],"rejections":[],"ready":true,"replaces":true},
                 {"id":3,"name":"c.mkv","size":5,"quality":"Unknown","languages":[],"episodes":[],"rejections":["Unknown movie"],"ready":false,"replaces":false}]
                """#)
            default: .body(200, #"{"ok":true}"#)
            }
        }
        let context = FakeContext(fake)
        let downloads = DownloadsModel(cache: .disabled)
        await downloads.refresh(context)
        let item = try #require(downloads.items.first { $0.needsImport })
        let model = ImportModel(item)
        await model.load(context)
        #expect(model.chosen == [1] && model.files[1].match == "Show S02E03" && model.files[2].match == nil)
        model.chosen = [1, 2]
        #expect(model.replacing == 1)
        #expect(await model.importChosen(context))
        #expect(await downloads.takeOff(item, remove: false, block: false, search: true, context))
        #expect(await downloads.takeOff(item, remove: true, block: true, search: true, context))
        let writes = await fake.recorder.writes
        #expect(writes.map(\.gatewayPath) == ["/v1/arr/radarr/import", "/v1/arr/radarr/queue/ignore", "/v1/arr/radarr/queue/remove"])
        #expect(writes[0].bodyText.contains(#""files":[1,2],"replace":true"#))
        #expect(writes[1].bodyText.contains(#""block":false"#) && writes[1].bodyText.contains(#""search":false"#))
        #expect(writes[2].bodyText.contains(#""search":true"#))
    }

    @Test func seasonsAndDeleting() async throws {
        let fake = FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/sonarr/api/v3/series/12"): .fixture("sonarr-series")
            case ("GET", "/v1/sonarr/api/v3/episode"): .body(200, #"""
                [{"id":1,"seasonNumber":5,"episodeNumber":1,"monitored":true,"hasFile":true,"episodeFile":{"id":30,"size":5}},
                 {"id":2,"seasonNumber":5,"episodeNumber":2,"monitored":true,"hasFile":true,"episodeFile":{"id":30,"size":5}},
                 {"id":3,"seasonNumber":5,"episodeNumber":3,"monitored":true,"hasFile":true,"episodeFile":{"id":31,"size":5}}]
                """#)
            case ("GET", "/v1/arr/sonarr/options"): .body(200, options)
            default: .body(200, #"{"ok":true}"#)
            }
        }
        let context = FakeContext(fake)
        let model = ArrSeriesModel(id: 12)
        await model.load(context)
        #expect(model.seasons[0].monitored == true && model.options?.folders.count == 2)
        await model.setMonitored(season: 5, false, context)
        #expect(model.seasons[0].monitored == false && model.seasons[0].episodes.allSatisfy { !$0.isMonitored })
        let first = model.seasons[0].episodes[0]
        #expect(model.sharing([first]).map(\.id) == [1, 2])
        await model.deleteFiles(of: [first], named: "S05E01", unmonitor: true, context)
        #expect(await model.delete(files: true, exclude: false, context))
        let writes = await fake.recorder.writes
        #expect(writes.map(\.bodyText) == [
            #"{"monitored":false,"season":5,"seriesId":12}"#,
            #"{"files":[30],"id":12,"title":"Sherlock Holmes"}"#,
            #"{"episodeIds":[1,2],"monitored":false}"#,
            #"{"exclude":false,"files":true,"id":12,"title":"Sherlock Holmes"}"#,
        ])
        // Without Face ID nothing goes out.
        context.allowWrites = false
        #expect(await model.delete(files: true, exclude: false, context) == false)
        #expect(await fake.recorder.writes.count == 4)
    }

    @Test func queueRowReused() async throws {
        let reads = Counter()
        let fake = FakeGateway { method, path, _ in
            guard method == "GET", path.contains("radarr") else { return .body(200, #"{"records":[]}"#) }
            let title = reads.next() == 1 ? "Film A" : "Film B"
            return .body(200, #"{"records":[{"id":7,"downloadId":"\#(title)","title":"\#(title)"}]}"#)
        }
        let context = FakeContext(fake)
        let downloads = DownloadsModel(cache: .disabled)
        await downloads.refresh(context)
        let item = try #require(downloads.items.first)
        #expect(await downloads.takeOff(item, remove: true, block: false, search: false, context) == false)
        #expect(await fake.recorder.writes.isEmpty)
    }

    @Test func refusedDeleteKeepsMonitoring() async throws {
        let fake = FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/radarr/api/v3/movie/1"): .body(200, #"{"id":1,"title":"Film","monitored":true}"#)
            case ("GET", _): .body(200, "[]")
            default: .body(409, #"{"error":{"code":"refused","message":"nothing was deleted"}}"#)
            }
        }
        let context = FakeContext(fake)
        let model = ArrMovieModel(id: 1)
        await model.load(context)
        await model.delete(try decode(#"{"id":9}"#), unmonitor: true, context)
        #expect(model.outcome?.message == "nothing was deleted" && model.movie?.isMonitored == true)
        #expect(await fake.recorder.writes.map(\.gatewayPath) == ["/v1/arr/radarr/files/delete"])
    }

    @Test func oneArrDown() async throws {
        let fake = FakeGateway { _, path, query in
            guard path.contains("radarr") else { return .empty(502) }
            if path.hasSuffix("calendar") { return .body(200, "[]") }
            let type = query["eventType"] == "4" ? "downloadFailed" : "grabbed"
            return .body(200, #"{"page":1,"pageSize":50,"records":[{"id":1,"eventType":"\#(type)","date":"2026-12-30T00:00:00Z"}]}"#)
        }
        let context = FakeContext(fake)
        let calendar = ArrCalendarModel(settings: nil)
        await calendar.refresh(context)
        let end = calendar.end
        await calendar.later(context)
        #expect(calendar.loaded && calendar.error != nil && calendar.end > end)
        let history = ArrHistoryModel()
        await history.refresh(context)
        history.kind = .failed
        await history.refresh(context)
        #expect(history.items.map(\.event.kind) == [.failed] && history.error != nil)
    }

    @Test func fileDetails() throws {
        let file: ArrFile = try decode(#"""
        {"id":9,"size":5000000000,"relativePath":"Season 1/a.mkv","quality":{"quality":{"name":"Bluray-1080p"}},"languages":[{"id":1,"name":"English"}],
         "mediaInfo":{"audioCodec":"EAC3","audioChannels":5.1,"audioLanguages":"eng/eng/spa","videoCodec":"x265","videoBitDepth":10,"videoBitrate":8000000,
         "videoFps":23.976,"videoDynamicRange":"HDR","videoDynamicRangeType":"DV HDR10Plus","subtitles":"eng"}}
        """#)
        #expect(file.name == "a.mkv" && file.mediaInfo?.audioLabel == "EAC3 5.1" && file.mediaInfo?.audioLanguageNames.count == 2)
        #expect(file.mediaInfo?.dynamicRangeLabel == "DV/HDR10+" && file.mediaInfo?.videoCodecLabel == "H.265")
        #expect(file.details.contains { $0.label == "Video bitrate" && $0.value == "8.0 Mbps" })
        let odd: ArrFile = try decode(#"{"size":5,"mediaInfo":{"videoFps":"odd"}}"#)
        #expect(odd.id == 0 && odd.mediaInfo == nil)
    }
}
