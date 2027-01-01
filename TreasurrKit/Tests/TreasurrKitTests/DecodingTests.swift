import Foundation
import Testing
@testable import TreasurrKit

@Suite("Gateway responses decode")
struct DecodingTests {
    @Test func dashboard() {
        let d = Fixtures.dashboard
        #expect(d.servicesTotal >= d.servicesUp)
        #expect(!d.services.isEmpty)
        #expect(d.transfer != nil)
        #expect(d.queue?.items.count == 3)
        #expect(d.streams.count == 2)
        #expect(d.streams[0].playMethod == "transcode")
        #expect(d.streams[0].transcodeReasons == ["Subtitles burned in"])
        #expect(d.streams[1].transcodeReasons.isEmpty)
        #expect(d.disk.map { $0.ratio > 0 && $0.ratio < 1 } == true)
        #expect(!d.recentlyAdded.isEmpty)
        #expect(d.highlights.contains { $0.id == "watch-streak" })
        #expect(d.freshness["transfer"] != nil)
        #expect(d.isStale("transfer") == false)
    }

    @Test func everyStat() {
        #expect(!Fixtures.watch.data.days.isEmpty)
        #expect(Fixtures.watch.data.range == "30d")
        #expect(!Fixtures.topShows.data.isEmpty)
        #expect(!Fixtures.topMovies.data.isEmpty)
        #expect(!Fixtures.users.data.isEmpty)
        #expect(Fixtures.heatmap.data.hours.count == 7)
        #expect(Fixtures.heatmap.data.hours.allSatisfy { $0.count == 24 })
        #expect(Fixtures.heatmap.data.rows.first == "Mon")
        #expect(Fixtures.streaks.data.longest >= Fixtures.streaks.data.current)
        #expect(Fixtures.library.data.movies > 0)
        #expect(!Fixtures.growth.data.bytes.isEmpty)
        #expect(!Fixtures.upcoming.data.isEmpty)
        #expect(Fixtures.torrents.data.summary.count > 0)
        #expect(Fixtures.disk.data.current != nil)
        #expect(!Fixtures.uptime.data.services.isEmpty)
        #expect(Fixtures.me.scopes.contains("admin"))
    }

    @Test func playback() throws {
        let p = Fixtures.playback.data
        #expect(p.since == "2026-10-05")
        #expect(p.days.count == 3)
        #expect(abs(p.totals.totalHours - 11.8) < 0.001)
        #expect(p.reasons.first?.label == "Subtitles burned in")
        #expect(p.clients.count == 3)
        #expect(p.titles.first?.title == "Around the World")

        // Live response before anything was sampled: no `since`, empty lists.
        let empty = try APIClient.decode(Envelope<PlaybackStats>.self, from: Fixtures.data("stat-playback-empty"))
        #expect(empty.data.since == nil)
        #expect(empty.data.days.isEmpty)
        #expect(empty.data.totals.totalHours == 0)
    }

    @Test func notes() throws {
        let list = try APIClient.decode(NoteList.self, from: Fixtures.data("notes")).notes
        #expect(list.count == 2)
        #expect(list[0].screen == "stats" && list[0].done == nil)
        #expect(list[1].done != nil && list[1].outcome?.hasPrefix("Added") == true)
        #expect(list[1].text.contains("\n"))
        let empty = try APIClient.decode(NoteList.self, from: Data(#"{"notes": null}"#.utf8))
        #expect(empty.notes.isEmpty)
    }

    @Test func pairResult() throws {
        let result = try APIClient.decode(PairResult.self, from: Fixtures.data("claim"))
        #expect(result.token.hasPrefix("tsr_"))
        #expect(result.device.scopes == ["read", "write", "admin"])
    }

    @Test func nullAndMissingCollectionsAreEmpty() throws {
        let json = """
        {"asOf": "2026-10-04T18:11:46Z", "stale": true, "freshness": null,
         "services": null, "servicesUp": 0, "servicesTotal": 0,
         "transfer": null, "queue": {"total": 0, "downloading": 0, "importing": 0, "items": null},
         "disk": null, "recentlyAdded": null}
        """
        let d = try APIClient.decode(Dashboard.self, from: Data(json.utf8))
        #expect(d.stale)
        #expect(d.services.isEmpty)
        #expect(d.streams.isEmpty)
        #expect(d.highlights.isEmpty)
        #expect(d.freshness.isEmpty)
        #expect(d.queue?.items.isEmpty == true)
        #expect(d.transfer == nil)
    }

    @Test func nullListStatIsEmpty() throws {
        let json = #"{"asOf": "2026-10-04T18:14:08.947154298Z", "stale": false, "data": null}"#
        let env = try APIClient.decode(Envelope<[Ranked]>.self, from: Data(json.utf8))
        #expect(env.data.isEmpty)
    }

    @Test func nullObjectStatFails() {
        let json = #"{"asOf": "2026-10-04T18:14:08Z", "stale": false, "data": null}"#
        #expect(throws: APIError.self) {
            try APIClient.decode(Envelope<Streaks>.self, from: Data(json.utf8))
        }
    }

    @Test(arguments: [
        ("2026-10-04T18:11:46Z", 0.0),
        ("2026-10-04T18:11:46.5Z", 0.5),
        ("2026-10-04T18:11:46.582Z", 0.582),
        ("2026-10-04T02:27:03.4204716Z", 0.4204716),
        ("2026-10-04T18:11:46.582245461Z", 0.582245461),
    ])
    func dates(text: String, fraction: Double) throws {
        let date = try #require(GatewayDate.parse(text))
        let whole = try #require(GatewayDate.parse("2026-10-04T18:11:46Z"))
        if text.hasPrefix("2026-10-04T18:11:46") {
            #expect(abs(date.timeIntervalSince(whole) - fraction) < 0.000_001)
        }
        #expect(date.timeIntervalSince1970 > 1_790_000_000)
    }

    @Test func badDates() {
        #expect(GatewayDate.parse("yesterday") == nil)
        #expect(GatewayDate.parse("") == nil)
    }

    @Test func dayKeys() throws {
        let date = try #require(GatewayDay.parse("2026-10-04"))
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour], from: date)
        #expect(parts.year == 2026 && parts.month == 10 && parts.day == 4 && parts.hour == 12)
        #expect(GatewayDay.parse("Mon") == nil)
        #expect(Point(x: "2026-10-04", y: 1).date == date)
    }

    @Test func errorBody() {
        let body = Data(#"{"error": {"code": "not_allowed", "message": "not on the allowlist"}}"#.utf8)
        let error = APIError.from(status: 403, data: body)
        #expect(error == .server(status: 403, code: "not_allowed", message: "not on the allowlist"))
        #expect(!error.isUnauthorized)
        #expect(APIError.from(status: 401, data: Data(#"{"error": {"code": "unauthorized", "message": "bad token"}}"#.utf8)).isUnauthorized)
        // A 401 passed through from an upstream isn't about this phone's token.
        #expect(!APIError.from(status: 401, data: Data()).isUnauthorized)
        #expect(!APIError.from(status: 401, data: Data(#"{"message": "Unauthorized"}"#.utf8)).isUnauthorized)
        #expect(APIError.from(status: 404, data: Data()).localizedDescription.contains("HTTP 404"))
        #expect(APIError.from(status: 502, data: Data("<html>".utf8)) == .server(status: 502, code: "http_502", message: ""))
        #expect(APIError.server(status: 503, code: "upstream_down", message: "").isTransient)
    }

    @Test func requestShape() throws {
        let client = APIClient(baseURL: URL(string: "https://example.com/treasurr/")!, token: "tsr_x")
        let request = try client.makeRequest("/v1/stats/top", query: ["range": "7d", "kind": "shows"], method: "GET", body: nil)
        #expect(request.url?.absoluteString == "https://example.com/treasurr/v1/stats/top?kind=shows&range=7d")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tsr_x")

        let image = try client.makeRequest("/v1/img/jellyfin/Items/abc/Images/Primary?maxWidth=400", query: [:], method: "GET", body: nil)
        #expect(image.url?.absoluteString == "https://example.com/treasurr/v1/img/jellyfin/Items/abc/Images/Primary?maxWidth=400")

        let anonymous = APIClient(baseURL: URL(string: "https://example.com/treasurr")!, token: nil)
        let claim = try anonymous.makeRequest("/v1/pair/claim", query: [:], method: "POST", body: Data("{}".utf8))
        #expect(claim.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(claim.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }

    @Test func plays() {
        let plays = Fixtures.plays.data
        #expect(plays.map(\.kind) == ["movie", "episode", "other"])
        #expect(plays[0].media == MediaRef(kind: .movie, tmdbId: 949))
        #expect(plays[1].media == MediaRef(kind: .tv, tmdbId: 62852))
        #expect(plays[1].subtitle == "S02E05 · Pilot")
        #expect(plays[2].media == nil && plays[2].poster == nil)
        #expect(plays[0].end == plays[0].start.addingTimeInterval(7200))
    }

    @Test func suggestions() {
        let s = Fixtures.suggestions.data
        #expect(s.seeds.map(\.title) == ["Bleak House", "Heat"])
        #expect(s.results.map(\.result.displayTitle) == ["Margin Call", "Succession", "Ronin"])
        #expect(s.results[0].result.kind == .movie && s.results[0].result.tmdbId == 50839)
        #expect(s.results[0].reason == "Because you watched Heat and Bleak House")
        #expect(s.results[1].reason == "Because you watched Bleak House")
        #expect(s.results[2].reason == "Because you watched Heat, Bleak House and Ozark")
        #expect(s.results[1].result.byline == "2018 · Show")
    }

    @Test func channelRequests() throws {
        let list = try APIClient.decode(ChannelRequestList.self, from: Fixtures.data("channel-requests"))
        #expect(list.pending == 1)
        #expect(list.requests.map(\.status) == [.pending, .approved, .unknown])
        #expect(list.requests[0].selectionRule == #"^US: FOX 99 \(WXXX\) SPRING HD$"#)
        #expect(list.requests[1].selectionRule == nil)
        #expect(list.requests[1].reply == "This weekend" && list.requests[1].status.isOpen)
        let entry = try APIClient.decode(ChannelEntry.self, from: Data(#"{"id":"1","name":"US: A+E [HD] (East)","onJellyfin":false}"#.utf8))
        #expect(entry.selectionRule == #"^US: A\+E \[HD\] \(East\)$"#)
    }

    @Test func decideChannelRequestBody() async throws {
        let fake = FakeGateway { method, path, _ in
            method == "POST" && path == "/v1/channels/requests/a1b2c3d4e5f6"
                ? .body(200, #"{"id":"a1b2c3d4e5f6","created":"2026-10-06T01:20:00Z","updated":"2026-10-06T01:21:00Z","userId":"u","userName":"v","channel":"x","status":"declined","reply":"Not on the provider"}"#)
                : .empty(404)
        }
        let r = try await fake.client.decideChannelRequest(id: "a1b2c3d4e5f6", .declined, reply: "Not on the provider")
        #expect(r.status == .declined)
        let body = try #require(await fake.recorder.writes.first?.httpBody)
        let sent = try JSONDecoder().decode([String: String].self, from: body)
        #expect(sent == ["status": "declined", "reply": "Not on the provider"])
    }

    /// Live TV in Now watching: the programme, the channel, and whether another channel can start.
    @Test func liveTV() throws {
        #expect(Fixtures.dashboard.liveTV == nil)
        #expect(Fixtures.dashboard.streams.allSatisfy { $0.live == nil })
        let stream = try APIClient.decode(NowPlaying.self, from: Data(#"""
            {"user": "sam", "title": "Live: College Football", "subtitle": "US: ESPN HD", "progress": 0.33,
             "paused": false, "device": "Living Room", "playMethod": "directStream",
             "live": {"channel": "US: ESPN HD", "start": "2026-10-17T16:00:00Z", "end": "2026-10-17T19:00:00Z"}}
            """#.utf8))
        #expect(stream.live?.channel == "US: ESPN HD" && stream.live?.end != nil && stream.live?.replay == nil)
        let busy = try APIClient.decode(LiveTVNow.self, from: Data(#"{"streams": 1, "channels": ["US: ESPN HD"]}"#.utf8))
        #expect(busy.canStartAnother == false)
        let replayOnly = try APIClient.decode(LiveTVNow.self, from: Data(#"{"streams": 1, "channels": []}"#.utf8))
        #expect(replayOnly.canStartAnother == true)
        let unknown = try APIClient.decode(LiveTVNow.self, from: Data(#"{"streams": 0, "channels": null}"#.utf8))
        #expect(unknown.canStartAnother == nil)
    }

    /// Items say which title they are, for opening them; older gateways leave it out.
    @Test func mediaRefs() throws {
        #expect(Fixtures.dashboard.queue?.items.allSatisfy { $0.media == nil && $0.arrId == nil } == true)
        let json = Data(#"""
            {"app": "sonarr", "title": "Sherlock Holmes", "date": "2026-10-08T01:00:00Z", "kind": "episode",
             "hasFile": false, "arrId": 12, "mediaType": "tv", "tmdbId": 95480}
            """#.utf8)
        let item = try APIClient.decode(UpcomingItem.self, from: json)
        #expect(item.media == MediaRef(kind: .tv, tmdbId: 95480) && item.arrId == 12)
        let odd = try APIClient.decode(Ranked.self, from: Data(#"{"id": "u", "title": "x", "hours": 1, "plays": 1, "mediaType": "person", "tmdbId": 3}"#.utf8))
        #expect(odd.media == nil)
    }

    /// The dashboard and watch stats are bucketed in the phone's zone (gateway D19).
    @Test func sendsTheTimeZone() async throws {
        let fake = FakeGateway { _, path, _ in
            switch path {
            case "/v1/dashboard": .fixture("dashboard")
            case "/v1/stats/heatmap": .fixture("stat-heatmap")
            default: .fixture("stat-library")
            }
        }
        let client = fake.client
        _ = try await client.dashboard()
        _ = try await client.heatmap(.month)
        _ = try await client.library()
        _ = try await client.statData("heatmap", ["range": "7d"])
        let queries = await fake.recorder.requests.map { request in
            URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        }
        let zone = URLQueryItem(name: "tz", value: TimeZone.current.identifier)
        #expect(queries[0].contains(zone))
        #expect(queries[1].contains(zone))
        #expect(!queries[2].contains { $0.name == "tz" })
        #expect(queries[3].contains(zone) && queries[3].contains(URLQueryItem(name: "range", value: "7d")))
    }
}
