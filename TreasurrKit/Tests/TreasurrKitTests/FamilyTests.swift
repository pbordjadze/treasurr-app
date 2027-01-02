import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import TreasurrKit

// Paul's TV: joining, home, titles, search, Live TV. The fixtures were written
// by hand from treasurr-api's family routes (API.md, "Family app") on
// 2026-10-06, before they were deployed; names are made up.

@Suite("Family: invites and errors")
struct FamilyInviteTests {
    @Test func readsBothKindsOfLink() throws {
        let web = try #require(FamilyInvite(scanned: " https://example.com/treasurr/join/ABCDEFGHIJKLMNOPQRSTUVWXYZ \n"))
        #expect(web.baseURL.absoluteString == "https://example.com/treasurr")
        #expect(web.code == "abcdefghijklmnopqrstuvwxyz")

        let app = try #require(FamilyInvite(scanned: "paulstv://join?url=https%3A%2F%2Fexample.com%2Ftreasurr&code=abcde-fghij-klmno-pqrst-uvwxyz"))
        #expect(app == web)

        let root = try #require(FamilyInvite(scanned: "https://example.com/join/abcdefghijklmnopqrstuvwx23"))
        #expect(root.baseURL.absoluteString == "https://example.com")
    }

    @Test func refusesWhatIsntAnInvite() {
        #expect(FamilyInvite(scanned: "http://example.com/treasurr/join/abcdefghijklmnopqrstuvwxyz") == nil)  // not https
        #expect(FamilyInvite(scanned: "https://example.com/treasurr/join/abc") == nil)  // too short
        #expect(FamilyInvite(scanned: "https://example.com/treasurr/join/abcdefghijklmnopqrstuvwxy1") == nil)  // not base32
        #expect(FamilyInvite(scanned: "https://example.com/treasurr/pair/abcdefghijklmnopqrstuvwxyz") == nil)
        #expect(FamilyInvite(scanned: "treasurr://pair?url=https%3A%2F%2Fexample.com&code=ABCDE23456") == nil)
        #expect(FamilyInvite(scanned: "paulstv://join?url=http%3A%2F%2Fexample.com&code=abcdefghijklmnopqrstuvwxyz") == nil)
        #expect(FamilyInvite(scanned: "paulstv://other?url=https%3A%2F%2Fexample.com&code=abcdefghijklmnopqrstuvwxyz") == nil)
    }

    @Test @MainActor func problemsClearForTheNextWayIn() async {
        let join = FamilyJoinModel()
        #expect(await join.open(scanned: "not an invite") == false)
        #expect(join.problem != nil)
        join.clearProblem()
        #expect(join.problem == nil)
    }

    @Test func errorsInPlainWords() {
        let wrong = APIError.server(status: 401, code: "unauthorized", message: "wrong username or password")
        #expect(wrong.familyMessage == "Wrong username or password.")
        let revoked = APIError.server(status: 401, code: "unauthorized", message: "missing or invalid device token")
        #expect(revoked.familyMessage == "You've been signed out. Sign in again to keep going.")
        #expect(APIError.server(status: 429, code: "rate_limited", message: "slow down").familyMessage
            == "That's a lot of tries in a short time. Wait a minute, then try again.")
        #expect(APIError.server(status: 429, code: "rate_limited", message: "a check is already running; it takes a minute or two").familyMessage
            == "A check is already running; it takes a minute or two.")
        #expect(APIError.server(status: 502, code: "upstream_down", message: "Seerr didn't answer; try again in a minute").familyMessage
            == "Paul's TV isn't answering right now. Try again in a minute.")
        #expect(APIError.server(status: 403, code: "limit", message: "that's your 1 season for 7 days; you can ask for more later").familyMessage
            == "That's your 1 season for 7 days; you can ask for more later.")
        #expect(APIError.server(status: 409, code: "no_seerr_account", message: "").familyMessage.hasPrefix("Paul still needs"))
        // Wi-Fi only when it's the connection.
        #expect(APIError.transport("offline").familySymbol == "wifi.exclamationmark")
        #expect(APIError.decoding("bad").familySymbol == "exclamationmark.circle")
        #expect(wrong.familySymbol == "exclamationmark.circle")
        // A paused account keeps its device: the message says so, it isn't a sign-out.
        let paused = APIError.server(status: 403, code: "account", message: "your account is paused right now; ask Paul to turn it back on")
        #expect(!paused.isUnauthorized && paused.familyMessage == "Your account is paused right now; ask Paul to turn it back on.")
        #expect(APIError.server(status: 403, code: "forbidden_scope", message: "Live TV isn't turned on for your account").familyMessage
            == "Live TV isn't turned on for your account.")
        #expect(APIError.transport("The Internet connection appears to be offline.").familyMessage.hasPrefix("Can't reach Paul's TV"))
        for error in [wrong, revoked, APIError.decoding("x"), APIError.server(status: 500, code: "internal", message: "boom")] {
            for word in ["Seerr", "token", "gateway", "HTTP", "Jellyfin"] {
                if error == wrong { continue }
                #expect(!error.familyMessage.contains(word))
            }
        }
    }
}

/// Clients without a token, as the join model makes them.
private func joinClient(_ fake: FakeGateway) -> @Sendable (URL) -> APIClient {
    { base in fake.client(token: nil, base: base) }
}

@Suite("Family: joining")
@MainActor
struct FamilyJoinTests {
    static let invite = FamilyInvite(baseURL: FakeGateway.base, code: "abcdefghijklmnopqrstuvwxyz")
    static let joined = #"""
    {"token": "tsr_family", "person": {"id": "0123456789abcdef0123456789abcdef", "name": "Viewer One"},
     "device": {"id": "dev123", "name": "Viewer One's phone"}}
    """#

    static func gateway() -> FakeGateway {
        let joined = Self.joined
        return FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/family/join/abcdefghijklmnopqrstuvwxyz"):
                .body(200, #"{"person": {"name": "Viewer One"}, "expires": "2026-10-13T00:00:00Z"}"#)
            case ("GET", _) where path.hasPrefix("/v1/family/join/"):
                .body(404, #"{"error": {"code": "not_found", "message": "this invite has expired or was already used"}}"#)
            case ("POST", "/v1/family/join"), ("POST", "/v1/family/signin"):
                .body(201, joined)
            default: .empty(404)
            }
        }
    }

    static func model(_ fake: FakeGateway) -> FamilyJoinModel {
        FamilyJoinModel(makeClient: joinClient(fake))
    }

    @Test func joinWithAnInvite() async throws {
        let fake = Self.gateway()
        let model = Self.model(fake)
        await model.open(Self.invite)
        #expect(model.preview?.person.firstName == "Viewer" && model.problem == nil && !model.checking)

        let account = try #require(await model.join())
        #expect(account.baseURL == FakeGateway.base && account.token == "tsr_family")
        #expect(account.person.name == "Viewer One" && account.device.id == "dev123")
        let body = try #require(await fake.recorder.writes.last?.httpBody)
        #expect(try JSONDecoder().decode([String: String].self, from: body) == ["code": "abcdefghijklmnopqrstuvwxyz"])
        #expect(await fake.recorder.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    @Test func usedInvitesSaySo() async {
        let model = Self.model(Self.gateway())
        await model.open(FamilyInvite(baseURL: FakeGateway.base, code: "zzzzzzzzzzzzzzzzzzzzzzzzzz"))
        #expect(model.preview == nil)
        #expect(model.problem == "This invite has expired or was already used. Ask Paul for a new one.")
        #expect(await model.open(scanned: "https://example.com/some/page") == false)
        #expect(model.problem?.contains("isn't an invite") == true)
    }

    @Test func signIn() async throws {
        let fake = Self.gateway()
        let model = Self.model(fake)
        #expect(!model.canSignIn)
        model.username = "  viewer1 "
        model.password = "secret"
        let account = try #require(await model.signIn(server: FakeGateway.base, deviceName: "Viewer One's iPad"))
        #expect(account.token == "tsr_family" && model.password.isEmpty)
        let body = try #require(await fake.recorder.writes.last?.httpBody)
        #expect(try JSONDecoder().decode([String: String].self, from: body)
            == ["username": "viewer1", "password": "secret", "deviceName": "Viewer One's iPad"])
    }

    @Test func wrongPassword() async {
        let fake = FakeGateway { _, _, _ in
            .body(401, #"{"error": {"code": "unauthorized", "message": "wrong username or password"}}"#)
        }
        let model = FamilyJoinModel(makeClient: joinClient(fake))
        model.username = "viewer1"
        model.password = "nope"
        #expect(await model.signIn(server: FakeGateway.base) == nil)
        #expect(model.problem == "Wrong username or password.")
        #expect(model.password == "nope")  // left for another try
    }
}

@Suite("Family: home")
@MainActor
struct FamilyHomeTests {
    static func gateway(home: String = "family-home", homeBody: String? = nil) -> FakeGateway {
        FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/family/me"): .fixture("family-me")
            case ("GET", "/v1/family/home"): homeBody.map { .body(200, $0) } ?? .fixture(home)
            default: .empty(404)
            }
        }
    }

    static func defaults() -> UserDefaults {
        UserDefaults(suiteName: "family-tests-\(UUID().uuidString)")!
    }

    static func cache() -> ResponseCache {
        ResponseCache(directory: FileManager.default.temporaryDirectory.appending(path: "family-tests-\(UUID().uuidString)"))
    }

    @Test func readyFirstThenWhatsMoving() async {
        let context = FakeContext(Self.gateway())
        let model = FamilyHomeModel(cache: .disabled, defaults: Self.defaults())
        await model.refresh(context)
        #expect(model.loaded && model.error == nil && context.successes == 1)
        #expect(model.requests.map(\.id) == [41, 43, 39, 42, 40])
        #expect(model.requests.map(\.status.label) == [
            "Ready to watch", "Downloading · 45%", "On its way", "Waiting for Paul", "Paul said no this time",
        ])
        #expect(model.picks.count == 2 && model.new.count == 1)
        #expect(model.new[0].posterURL == "/v1/img/jellyfin/Items/6c8a8e0f6f1e4c0e9b1a3d5f7e9c1b2a/Images/Primary?maxWidth=400")
        #expect(model.picks[0].posterURL == "https://image.tmdb.org/t/p/w342/gEU2QniE6E77NI6lCU6MxlNBvIx.jpg")
        #expect(model.picks[1].posterURL == nil)
        #expect(model.canRequest && model.hasLiveTV)
    }

    @Test func opensOnTheLastCopy() async {
        let cache = Self.cache()
        defer { cache.clear() }
        let first = FamilyHomeModel(cache: cache, defaults: Self.defaults())
        await first.refresh(FakeContext(Self.gateway()))

        let offline = FakeGateway { _, _, _ in .empty(503) }
        let second = FamilyHomeModel(cache: cache, defaults: Self.defaults())
        second.restore()
        #expect(second.requests.map(\.id) == [41, 43, 39, 42, 40] && second.me?.person.name == "Viewer One")
        #expect(second.loaded)
        await second.refresh(FakeContext(offline))
        #expect(second.requests.count == 5 && second.error != nil)
    }

    @Test func keepsRequestsWhenSeerrDidntAnswer() async {
        let cache = Self.cache()
        defer { cache.clear() }
        let model = FamilyHomeModel(cache: cache, defaults: Self.defaults())
        await model.refresh(FakeContext(Self.gateway()))
        await model.refresh(FakeContext(Self.gateway(homeBody: #"{"picks": [], "new": []}"#)))
        #expect(model.requests.count == 5 && model.picks.isEmpty)
        // And the cached copy still has them.
        let again = FamilyHomeModel(cache: cache, defaults: Self.defaults())
        again.restore()
        #expect(again.requests.count == 5)
    }

    @Test func celebratesWhatBecameReady() async {
        let defaults = Self.defaults()
        let model = FamilyHomeModel(cache: .disabled, defaults: defaults)
        // Just joined: what's ready already isn't news.
        await model.refresh(FakeContext(Self.gateway()))
        #expect(model.newlyReady.isEmpty)

        let later = #"""
        {"requests": [
          {"id": 43, "kind": "tv", "tmdbId": 1396, "title": "Breaking Bad", "created": "2026-10-06T01:00:00Z", "status": {"stage": "ready"}},
          {"id": 41, "kind": "movie", "tmdbId": 1184918, "title": "The Wild Robot", "created": "2026-10-05T18:00:00Z", "status": {"stage": "ready"}}
        ], "picks": [], "new": []}
        """#
        await model.refresh(FakeContext(Self.gateway(homeBody: later)))
        #expect(model.newlyReady.map(\.id) == [43])
        model.celebrated([99])  // something else: 43 is still news
        #expect(model.newlyReady.map(\.id) == [43])
        model.celebrated([43])
        #expect(model.newlyReady.isEmpty)

        // A new launch doesn't celebrate it again.
        let next = FamilyHomeModel(cache: .disabled, defaults: defaults)
        await next.refresh(FakeContext(Self.gateway(homeBody: later)))
        #expect(next.newlyReady.isEmpty)
    }

    @Test func homeShowsAShortList() async {
        let defaults = Self.defaults()
        let model = FamilyHomeModel(cache: .disabled, defaults: defaults)
        await model.refresh(FakeContext(Self.gateway()))
        let day = 86_400.0
        let oct7 = GatewayDate.parse("2026-10-07T12:00:00Z")!
        // On its way first (newest first), then the rest of the last two
        // weeks.
        #expect(model.recent(now: oct7).map(\.id) == [43, 39, 42, 41, 40])
        // A month on, only what's still on its way.
        #expect(model.recent(now: oct7.addingTimeInterval(30 * day)).map(\.id) == [43, 39, 42])

        // Something that just became ready goes first, even if asked for long ago.
        let later = #"""
        {"requests": [
          {"id": 43, "kind": "tv", "tmdbId": 1396, "title": "Breaking Bad", "created": "2026-10-06T01:00:00Z", "status": {"stage": "ready"}},
          {"id": 30, "kind": "movie", "tmdbId": 1, "title": "Old One", "created": "2025-01-01T00:00:00Z", "status": {"stage": "declined"}},
          {"id": 41, "kind": "movie", "tmdbId": 1184918, "title": "The Wild Robot", "created": "2026-10-05T18:00:00Z", "status": {"stage": "ready"}},
          {"id": 40, "kind": "movie", "tmdbId": 603, "title": "The Matrix", "created": "2026-10-01T20:00:00Z", "status": {"stage": "declined"}}
        ], "picks": [], "new": []}
        """#
        await model.refresh(FakeContext(Self.gateway(homeBody: later)))
        #expect(model.newlyReady.map(\.id) == [43])
        #expect(model.recent(now: oct7).map(\.id) == [43, 41, 40])
        model.celebrated()
        #expect(model.recent(now: oct7.addingTimeInterval(30 * day)).isEmpty)

        // "See all": ready, on its way, didn't work out; newest first.
        let all = FamilyHomeModel(cache: .disabled, defaults: Self.defaults())
        await all.refresh(FakeContext(Self.gateway()))
        #expect(all.requestGroups.map(\.title) == ["Ready to watch", "On its way", "Didn't work out"])
        #expect(all.requestGroups.map { $0.requests.map(\.id) } == [[41], [43, 42, 39], [40]])
    }

    @Test func askedShowsUpRightAway() async throws {
        let model = FamilyHomeModel(cache: .disabled, defaults: Self.defaults())
        await model.refresh(FakeContext(Self.gateway()))
        let request = try APIClient.decode(FamilyRequest.self, from: Data(#"""
        {"id": 44, "kind": "movie", "tmdbId": 157336, "title": "Interstellar", "created": "2026-10-06T03:00:00Z",
         "status": {"stage": "approved"}}
        """#.utf8))
        model.asked(request)
        #expect(model.requests.map(\.id) == [41, 43, 44, 39, 42, 40])
        // A list that doesn't know yet follows the request; what's here stays so.
        func listed(_ id: Int, _ stage: FamilyStatus.Stage) -> FamilyStatus.Stage {
            model.status(of: FamilyTitle(kind: .movie, tmdbId: id, title: "", status: FamilyStatus(stage: stage))).stage
        }
        #expect(listed(157336, .none) == .approved && listed(157336, .ready) == .ready && listed(603, .none) == .none && model.hasMoving)
        #expect(model.picks[0].status.stage == .approved && model.picks[1].status.stage == FamilyStatus.Stage.none)
    }

    @Test func signedOutIsNoted() async {
        let fake = FakeGateway { _, _, _ in
            .body(401, #"{"error": {"code": "unauthorized", "message": "this account can't use Paul's TV any more"}}"#)
        }
        let context = FakeContext(fake)
        let model = FamilyHomeModel(cache: .disabled, defaults: Self.defaults())
        await model.refresh(context)
        #expect((context.errors.first as? APIError)?.isUnauthorized == true)
        #expect(model.error?.familyMessage == "This account can't use Paul's TV any more.")
    }
}

@Suite("Family: the library")
@MainActor
struct FamilyLibraryTests {
    nonisolated static func title(_ id: Int, _ stage: String = "none") -> String {
        #"{"kind": "movie", "tmdbId": \#(id), "title": "Film \#(id)", "status": {"stage": "\#(stage)"}}"#
    }

    nonisolated static func page(_ ids: [Int], next: Int? = nil) -> FakeGateway.Reply {
        .body(200, #"{"titles": [\#(ids.map { title($0) }.joined(separator: ","))]\#(next.map { #", "next": \#($0)"# } ?? "")}"#)
    }

    @Test func goesOnAsTheyScroll() async {
        let fake = FakeGateway { _, _, query in
            switch query["page"] {
            case nil: Self.page([1, 2, 2], next: 2)
            case "2": Self.page([], next: 3)  // empty, but not the end
            case "3": Self.page([2, 3], next: 4)
            default: .body(502, #"{"error": {"code": "upstream_down", "message": "no"}}"#)
            }
        }
        let context = FakeContext(fake)
        let model = FamilyLibraryModel(cache: .disabled)
        await model.more(context)  // nothing yet to go on from
        #expect(await fake.recorder.requests.isEmpty)
        await model.refresh(context)
        #expect(model.titles.map(\.tmdbId) == [1, 2] && model.next == 2 && model.loaded)
        await model.more(context)
        #expect(model.titles.map(\.tmdbId) == [1, 2, 3] && model.next == 4 && !model.loading)
        // A page that fails keeps the rest, and can be tried again.
        await model.more(context)
        #expect(model.titles.count == 3 && model.next == 4 && model.error != nil && !model.loading)
        // Coming back keeps their place; pulling down starts over.
        await model.refresh(context)
        #expect(model.titles.count == 3 && model.next == 4 && model.error == nil)
        await model.refresh(context, startOver: true)
        #expect(model.titles.count == 2 && model.next == 2)
    }

    @Test func choices() async {
        let fake = FakeGateway { _, _, query in
            // "Everything" answers late, after the choice was made.
            query.isEmpty ? .slow(Self.page([1])) : Self.page([9])
        }
        let context = FakeContext(fake)
        let model = FamilyLibraryModel(cache: .disabled)
        async let first: Void = model.refresh(context)
        try? await Task.sleep(for: .milliseconds(50))
        await model.show(FamilyLibraryFilter(kind: .tv, genre: .scifi, readyOnly: true), context)
        await first
        #expect(model.titles.map(\.tmdbId) == [9] && model.next == nil && !model.loading)
        let url = await fake.recorder.requests.last?.url
        let items = URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(Set(items.map { "\($0.name)=\($0.value ?? "")" }) == ["kind=tv", "genre=scifi", "ready=1"])

        #expect(FamilyLibraryFilter().heading == "Everything" && FamilyLibraryFilter(readyOnly: true).heading == "Ready now")
        #expect(FamilyLibraryFilter(kind: .movie).heading == "Movies")
        #expect(FamilyLibraryFilter(kind: .tv, genre: .scifi, readyOnly: true).heading == "Sci-fi shows, ready now")
        #expect(FamilyLibraryFilter(genre: .documentary).heading == "Documentary movies and shows")
    }

    @Test func opensOnTheLastCopy() async throws {
        let cache = FamilyHomeTests.cache()
        defer { cache.clear() }
        let model = FamilyLibraryModel(cache: cache)
        await model.refresh(FakeContext(FakeGateway { _, _, _ in Self.page([1, 2]) }))
        let again = FamilyLibraryModel(cache: cache)
        again.restore()
        #expect(again.titles.count == 2 && again.loaded)
        await again.refresh(FakeContext(FakeGateway { _, _, _ in .empty(503) }))
        #expect(again.titles.count == 2 && again.error != nil)

        let request = try APIClient.decode(FamilyRequest.self, from: Data(#"""
        {"id": 1, "kind": "movie", "tmdbId": 2, "title": "Film 2", "created": "2026-10-06T03:00:00Z", "status": {"stage": "downloading", "progress": 0.45}}
        """#.utf8))
        again.asked(request)
        #expect(again.titles.map(\.status.short) == ["Request", "45%"])
    }
}

@Suite("Family: titles and search")
@MainActor
struct FamilyTitleTests {
    static func gateway(request: FakeGateway.Reply = .body(201, #"""
        {"id": 50, "kind": "tv", "tmdbId": 1396, "title": "Breaking Bad", "created": "2026-10-06T03:00:00Z",
         "seasons": "All seasons", "status": {"stage": "waiting"}}
        """#)) -> FakeGateway {
        FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/family/titles/tv/1396"): .fixture("family-title-tv")
            case ("GET", "/v1/family/titles/movie/1061474"): .fixture("family-title-movie")
            case ("POST", "/v1/family/requests"): request
            case ("GET", "/v1/family/search"): .fixture("family-search")
            default: .empty(404)
            }
        }
    }

    static let show = FamilyTitle(kind: .tv, tmdbId: 1396, title: "Breaking Bad", status: FamilyStatus(stage: .none))

    static func me(movies: Int? = nil, seasons: Int? = nil, canRequest: Bool = true) -> FamilyMe {
        FamilyMe(person: FamilyPerson(id: nil, name: "Viewer One"), liveTV: false, canRequest: canRequest,
                 limits: FamilyLimits(movies: movies.map { .init(left: $0, of: 3, days: 7) }, seasons: seasons.map { .init(left: $0, of: 1, days: 7) }))
    }

    /// A show's page as the gateway sends it, with the given seasons.
    static func page(_ stage: String, _ seasons: String, more: String = "") -> String {
        """
        {"kind": "tv", "tmdbId": 1396, "title": "Harbor Lane", "status": {"stage": "\(stage)"}, "genres": [], "requestedByYou": false,
         "seasonList": [\(seasons)]\(more)}
        """
    }

    @Test func detailAndTheBigButton() async {
        let model = FamilyTitleModel(Self.show)
        #expect(model.action(nil) == .ask("Request"))
        #expect(model.action(Self.me(canRequest: false)) == .notSetUp)
        await model.load(FakeContext(Self.gateway()))
        #expect(model.detail?.facts == "2008 · Show · 5 seasons")
        #expect(model.detail?.backdropURL == "https://image.tmdb.org/t/p/w780/tsRy63Mu5cu8etL1X7ZLyf7UP1M.jpg")
        #expect(model.seasons.isEmpty && model.canAskForNewest)
        // Five seasons don't fit in a limit of one.
        #expect(model.canAskForAll(nil) && !model.canAskForAll(Self.me(seasons: 1)))

        let movie = FamilyTitleModel(FamilyTitle(kind: .movie, tmdbId: 1061474, title: "Superman", status: FamilyStatus(stage: .none)))
        await movie.load(FakeContext(Self.gateway()))
        #expect(movie.detail?.facts == "2026 · Movie · 2 h 10 min")
        // "Comes out December 18" or "Comes out 18 December", by locale.
        #expect(movie.detail?.comesOut?.hasPrefix("Comes out ") == true && movie.detail?.comesOut?.contains("December") == true)
        #expect(movie.action(Self.me(movies: 2, seasons: 0)) == .ask("Request"))
        #expect(movie.action(Self.me(movies: 0)) == .limit("You've used your 3 movies for this week. You can ask for more in a few days."))

        let ready = FamilyTitleModel(FamilyTitle(kind: .movie, tmdbId: 27205, title: "Inception", status: FamilyStatus(stage: .ready)))
        #expect(ready.action(nil) == .none && ready.steps.isEmpty && !ready.isMoving)
        #expect(ready.status.explanation.contains("Open Jellyfin on your TV"))
    }

    @Test func seasonsOneByOne() async {
        let body = Self.page("partial", """
            {"number": 1, "episodes": 10, "ready": 10, "status": {"stage": "ready"}},
            {"number": 2, "episodes": 8, "ready": 5, "status": {"stage": "partial"}},
            {"number": 3, "episodes": 8, "ready": 0, "status": {"stage": "approved"}},
            {"number": 4, "episodes": 0, "ready": 0, "status": {"stage": "none"}},
            {"number": 5, "episodes": 1, "ready": 0, "status": {"stage": "none"}}
            """)
        let fake = FakeGateway { method, _, _ in
            method == "POST"
                ? .body(201, #"{"id": 50, "kind": "tv", "tmdbId": 1396, "title": "Harbor Lane", "created": "2026-10-06T03:00:00Z", "seasons": "Season 4", "status": {"stage": "approved"}}"#)
                : .body(200, body)
        }
        let model = FamilyTitleModel(Self.show)
        await model.load(FakeContext(fake))
        #expect(model.seasons.map(\.facts) == ["All 10 episodes are ready", "5 of 8 episodes are ready", "On its way", "No episodes yet", "1 episode"])
        #expect(model.action(nil) == .ask("Request the rest"))
        #expect(model.canAskForAll(Self.me(seasons: 2)) && !model.canAskForAll(Self.me(seasons: 1)))
        // Season 3 is on its way, so the page keeps looking.
        #expect(model.isMoving && model.steps.isEmpty)
        #expect(model.seasons.map { model.canAsk(for: $0, nil) } == [false, false, false, true, true])
        #expect(!model.canAsk(for: model.seasons[3], Self.me(seasons: 0)))

        await model.ask(.number(4), FakeContext(fake))
        #expect(await fake.recorder.writes.last?.bodyText.contains(#""seasons":"4""#) == true)
        // More of it right after: the rest, or one more; not one that's here.
        #expect(await model.ask(.number(1), FakeContext(fake)) == nil)
        #expect(await model.ask(.number(5), FakeContext(fake)) != nil)
        #expect(await model.ask(.all, FakeContext(fake)) != nil)
        #expect(await fake.recorder.writes.count == 3)
    }

    @Test func tooMuchAtOnceMeansPickingASeason() async {
        let body = Self.page("partial", """
            {"number": 1, "episodes": 8, "ready": 0, "status": {"stage": "none"}},
            {"number": 2, "episodes": 8, "ready": 0, "status": {"stage": "none"}},
            {"number": 3, "episodes": 8, "ready": 8, "status": {"stage": "ready"}}
            """)
        let model = FamilyTitleModel(Self.show)
        await model.load(FakeContext(FakeGateway { _, _, _ in .body(200, body) }))
        #expect(model.action(Self.me(seasons: 1)) == .pickSeason && model.action(Self.me(seasons: 2)) == .ask("Request the rest"))
        #expect(model.canAsk(for: model.seasons[0], Self.me(seasons: 1)))
    }

    @Test func followsItUntilItsReady() async throws {
        let count = Counter()
        let fake = FakeGateway { _, _, _ in
            let status = switch count.next() {
            case 1: #"{"stage": "approved"}, "why": "no_copy""#
            case 2: #"{"stage": "downloading", "progress": 0.45}"#
            default: #"{"stage": "ready"}, "itemId": "abc""#
            }
            return .body(200, #"{"kind": "movie", "tmdbId": 7, "title": "Paper Boats", "genres": [], "requestedByYou": true, "status": \#(status)}"#)
        }
        let model = FamilyTitleModel(FamilyTitle(kind: .movie, tmdbId: 7, title: "Paper Boats", status: FamilyStatus(stage: .approved)))
        await model.load(FakeContext(fake))
        #expect(model.steps.map(\.state) == [.done, .now, .later] && model.steps[1].title == "Finding a copy")
        #expect(model.detail?.reason?.hasPrefix("No good copy") == true)
        await model.load(FakeContext(fake))
        #expect(model.steps[1].title == "Downloading · 45%" && model.steps[1].progress == 0.45 && model.detail?.reason == nil)

        let follow = Task { await model.follow(FakeContext(fake), every: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(200))
        follow.cancel()
        await follow.value
        // Ready: it asked once more and then left it alone.
        #expect(model.status.stage == .ready && model.detail?.asTitle.itemId == "abc" && !model.isMoving)
        #expect(await fake.recorder.requests.count == 3)
    }

    @Test func reasonsInPlainWords() throws {
        func reason(_ why: String) throws -> String? {
            try APIClient.decode(FamilyTitleDetail.self, from: Data(Self.page("none", "", more: ", " + why).utf8)).reason
        }
        let notOut = try reason(#""why": "not_out", "whyDate": "2031-03-12""#)
        #expect(notOut?.contains("March") == true && notOut?.contains("2031") == true)
        #expect(try reason(#""why": "in_cinemas""#) == "It's only in cinemas for now. There's no date for home yet.")
        #expect(try reason(#""why": "something_new""#) == nil)
        #expect(FamilyTitleDetail.day("2031-03-12", now: GatewayDate.parse("2031-01-01T12:00:00Z")!)?.contains("2031") == false)
        #expect(Self.me(movies: 1).limits?.sentence(for: .movie) == "You can request 1 more movie this week.")
        #expect(Self.me(seasons: 2).limits?.sentence(for: .tv) == "You can request 2 more seasons this week.")
        #expect(Self.me(seasons: 0).limits?.sentence(for: .tv) == "You've used your 1 season for this week. You can ask for more in a few days.")
        #expect(Self.me().limits?.sentence(for: .tv) == nil)
    }

    @Test func askForTheNewestSeason() async throws {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = FamilyTitleModel(Self.show)
        let request = try #require(await model.ask(.latest, context))
        #expect(request.id == 50 && model.status.stage == .waiting)
        #expect(model.action(nil) == .none)
        #expect(model.steps.map(\.state) == [.now, .later, .later])
        #expect(context.prompts.isEmpty)  // no Face ID in Paul's TV
        let body = try #require(await fake.recorder.writes.last?.httpBody)
        let sent = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        #expect(sent?["kind"] as? String == "tv" && sent?["tmdbId"] as? Int == 1396 && sent?["seasons"] as? String == "latest")

        // Asking twice from the same page does nothing.
        #expect(await model.ask(.all, context) == nil)
        #expect(await fake.recorder.writes.count == 1)
    }

    @Test func moviesSendNoSeasons() async throws {
        let fake = Self.gateway(request: .body(201, #"""
            {"id": 51, "kind": "movie", "tmdbId": 1061474, "title": "Superman", "created": "2026-10-06T03:00:00Z",
             "status": {"stage": "approved"}}
            """#))
        let model = FamilyTitleModel(FamilyTitle(kind: .movie, tmdbId: 1061474, title: "Superman", status: FamilyStatus(stage: .none)))
        await model.ask(.latest, FakeContext(fake))
        let body = try #require(await fake.recorder.writes.last?.httpBody)
        #expect(String(decoding: body, as: UTF8.self).contains("seasons") == false)
        #expect(model.status.stage == .approved && model.steps.map(\.state) == [.done, .now, .later])
    }

    @Test func alreadyAskedForIsGoodNews() async {
        let fake = Self.gateway(request: .body(409, #"{"error": {"code": "already_requested", "message": "it's already here or asked for"}}"#))
        let model = FamilyTitleModel(Self.show)
        #expect(await model.ask(.all, FakeContext(fake)) == nil)
        #expect(model.problem == "Good news: it's already here or on its way.")
        #expect(model.detail != nil)  // reloaded to show where it's at
    }

    @Test func notSetUpYet() async {
        let fake = Self.gateway(request: .body(409, #"{"error": {"code": "no_seerr_account", "message": "Paul still needs to finish setting you up"}}"#))
        let model = FamilyTitleModel(Self.show)
        await model.ask(.all, FakeContext(fake))
        #expect(model.problem == "Paul still needs to finish setting you up. Let him know, then try again.")
    }

    @Test func declinedStaysDeclined() async {
        let model = FamilyTitleModel(FamilyTitle(kind: .tv, tmdbId: 1396, title: "Breaking Bad", status: FamilyStatus(stage: .declined)))
        await model.load(FakeContext(Self.gateway()))
        #expect(model.status.stage == .declined && model.action(nil) == .none)
        // Nor season by season.
        let season = FamilySeason(number: 1, episodes: 8, ready: 0, status: FamilyStatus(stage: .none))
        #expect(!model.canAsk(for: season, nil))
    }

    @Test func search() async {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = FamilySearchModel()
        model.query = "  Romeo + Juliet "
        await model.search(context)
        #expect(model.resultsFor == "Romeo + Juliet" && model.results.map(\.title) == ["Inception", "Breaking Bad", "Better Call Saul"])
        let url = await fake.recorder.requests.last?.url?.absoluteString
        #expect(url?.hasSuffix("/v1/family/search?q=Romeo%20%2B%20Juliet") == true)

        let request = try? APIClient.decode(FamilyRequest.self, from: Data(#"""
        {"id": 52, "kind": "tv", "tmdbId": 1396, "title": "Breaking Bad", "created": "2026-10-06T03:00:00Z", "status": {"stage": "waiting"}}
        """#.utf8))
        model.asked(request!)
        #expect(model.results[1].status.stage == .waiting && model.results[0].status.stage == .ready)

        // The Library's choices narrow what was found.
        #expect(model.results(FamilyLibraryFilter(kind: .tv)).map(\.title) == ["Breaking Bad", "Better Call Saul"])
        #expect(model.results(FamilyLibraryFilter(kind: .movie, readyOnly: true)).map(\.title) == ["Inception"])

        model.query = " "
        await model.search(context)
        #expect(model.results.isEmpty && model.resultsFor.isEmpty)
    }
}

@Suite("Family: Live TV")
@MainActor
struct FamilyLiveTVTests {
    static let created = #"""
    {"id": "d4e5f6a1b2c3", "created": "2026-10-06T03:00:00Z", "updated": "2026-10-06T03:00:00Z",
     "userId": "0123456789abcdef0123456789abcdef", "userName": "viewer1", "channel": "Golf Channel", "streamId": "222", "group": "US| SPORTS", "note": "Ryder Cup", "status": "pending"}
    """#

    static func gateway() -> FakeGateway {
        let created = Self.created
        return FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/family/channels"): .fixture("channel-requests")
            case ("POST", "/v1/family/channels"): .body(201, created)
            case ("POST", "/v1/family/channels/a1b2c3d4e5f6/withdraw"): .empty(204)
            case ("GET", "/v1/family/channels/search"):
                .body(200, #"{"channels": [{"id": "222", "name": "Golf Channel", "group": "US| SPORTS", "onJellyfin": false}]}"#)
            default: .empty(404)
            }
        }
    }

    static func body(_ request: URLRequest?) -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: request?.httpBody ?? Data())) ?? [:]
    }

    @Test func channelRequests() async {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = FamilyChannelsModel(cache: .disabled)
        await model.refresh(context)
        #expect(model.open.map(\.channel) == ["Golf Channel", "US: FOX 99 (WXXX) SPRING HD"])
        #expect(model.answered.isEmpty)
        #expect(ChannelRequest.Status.approved.familyLabel == "Paul's setting it up")

        model.query = "golf"
        await model.search(context)
        #expect(model.results.map(\.name) == ["Golf Channel"])
        #expect(await model.ask(model.results[0], note: "  Ryder Cup ", context))
        #expect(Self.body(await fake.recorder.writes.last) == ["streamId": "222", "note": "Ryder Cup"])
        #expect(model.requests.first?.id == "d4e5f6a1b2c3")
        #expect(model.outcome?.message == "Asked for Golf Channel. Paul will let you know.")
        #expect(model.hasAsked(model.results[0]))

        #expect(await model.ask(name: "  BBC One ", note: "", context))
        #expect(Self.body(await fake.recorder.writes.last) == ["channel": "BBC One"])
        #expect(await model.ask(name: "   ", note: "x", context) == false)
        #expect(context.prompts.isEmpty)
    }

    @Test func withdraw() async {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = FamilyChannelsModel(cache: .disabled)
        await model.refresh(context)
        let pending = model.requests.first { $0.status == .pending }!
        await model.withdraw(pending, context)
        #expect(await fake.recorder.writes.map(\.gatewayPath) == ["/v1/family/channels/a1b2c3d4e5f6/withdraw"])
        #expect(model.outcome?.succeeded == true)
        // Only pending ones can be taken back.
        let approved = model.requests.first { $0.status == .approved }!
        await model.withdraw(approved, context)
        #expect(await fake.recorder.writes.count == 1)
    }

    @Test func helperChecksThenAnswers() async {
        let polls = Counter()
        let fake = FakeGateway { method, path, _ in
            switch (method, path) {
            case ("POST", "/v1/family/livetv/help"):
                return .body(202, #"{"id": "abc123", "status": "checking", "fixed": false, "created": "2026-10-06T03:00:00Z"}"#)
            case ("GET", "/v1/family/livetv/help/abc123"):
                if polls.next() < 3 {
                    return .body(200, #"{"id": "abc123", "status": "checking", "fixed": false, "created": "2026-10-06T03:00:00Z"}"#)
                }
                return .body(200, #"""
                    {"id": "abc123", "status": "done", "fixed": true, "created": "2026-10-06T03:00:00Z",
                     "finished": "2026-10-06T03:01:00Z", "message": "Found it: the channel was stuck. I restarted it, try again now."}
                    """#)
            default:
                return .empty(404)
            }
        }
        let context = FakeContext(fake)
        let model = FamilyHelpModel(pollEvery: .milliseconds(5))
        #expect(model.phase == .choosing)
        await model.start(context)  // no problem picked: nothing happens
        #expect(await fake.recorder.requests.isEmpty)

        model.problem = .buffering
        model.note = " the news "
        await model.start(context)
        #expect(model.phase == .answered(message: "Found it: the channel was stuck. I restarted it, try again now.", fixed: true))
        #expect(Self.body(await fake.recorder.writes.first) == ["problem": "buffering", "note": "the news"])
        #expect(await fake.recorder.requests.count == 4)
        #expect(context.prompts.isEmpty)

        model.reset()
        #expect(model.phase == .choosing && model.problem == nil && model.note.isEmpty)
    }

    @Test func helperBusyOrOff() async {
        let fake = FakeGateway { _, _, _ in
            .body(429, #"{"error": {"code": "rate_limited", "message": "that's a lot of checks for one day; Paul has the details"}}"#)
        }
        let model = FamilyHelpModel(pollEvery: .milliseconds(5))
        model.problem = .slow
        await model.start(FakeContext(fake))
        #expect(model.phase == .choosing)
        #expect(model.trouble == "That's a lot of checks for one day; Paul has the details.")
    }

    @Test func helperFailedCheck() async {
        let fake = FakeGateway { method, _, _ in
            method == "POST"
                ? .body(202, #"{"id": "abc123", "status": "checking", "fixed": false, "created": "2026-10-06T03:00:00Z"}"#)
                : .body(200, #"{"id": "abc123", "status": "failed", "fixed": false, "created": "2026-10-06T03:00:00Z"}"#)
        }
        let model = FamilyHelpModel(pollEvery: .milliseconds(5))
        model.problem = .wontplay
        await model.start(FakeContext(fake))
        #expect(model.phase == .answered(message: "Sorry, I couldn't finish checking. Paul has the details.", fixed: false))
    }

    @Test func helperGivesUpWaiting() async {
        let fake = FakeGateway { _, _, _ in
            .body(200, #"{"id": "abc123", "status": "checking", "fixed": false, "created": "2026-10-06T03:00:00Z"}"#)
        }
        let model = FamilyHelpModel(pollEvery: .milliseconds(5), giveUpAfter: .milliseconds(40))
        model.problem = .quality
        await model.start(FakeContext(fake))
        #expect(model.phase == .checking)
        #expect(model.trouble?.contains("longer than usual") == true)
    }
}

@Suite("Family: Paul's side")
@MainActor
struct FamilyOwnerTests {
    static let invite = #"""
    {"code": "abcdefghijklmnopqrstuvwxyz", "url": "https://example.com/treasurr/join/abcdefghijklmnopqrstuvwxyz",
     "appUrl": "paulstv://join?url=https%3A%2F%2Fexample.com%2Ftreasurr&code=abcdefghijklmnopqrstuvwxyz",
     "expires": "2026-10-13T03:00:00Z", "person": {"id": "fedcba9876543210fedcba9876543210", "name": "Viewer Two"}}
    """#

    static func gateway() -> FakeGateway {
        let invite = Self.invite
        return FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/family/people"): .fixture("family-people")
            case ("POST", "/v1/family/invites"): .body(201, invite)
            case ("GET", "/v1/livetv/help"): .fixture("helper-reports")
            default: .empty(404)
            }
        }
    }

    @Test func peopleAndInvites() async throws {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = FamilyPeopleModel(cache: .disabled)
        await model.refresh(context)
        #expect(model.invitable.map(\.name) == ["Viewer One", "Viewer Two"])
        #expect(model.homeOnly.map(\.name) == ["Living Room"])
        #expect(model.needSeerr.map(\.name) == ["Viewer Two"])

        context.allowWrites = false
        await model.invite(model.invitable[1], context)
        #expect(model.invite == nil)
        #expect(await fake.recorder.writes.isEmpty)

        context.allowWrites = true
        await model.invite(model.invitable[1], hours: 48, context)
        #expect(context.prompts.last == "Invite Viewer Two to Paul's TV")
        let link = try #require(model.invite)
        #expect(FamilyInvite(scanned: link.url)?.code == link.code)
        #expect(FamilyInvite(scanned: link.appUrl)?.code == link.code)
        let body = try #require(await fake.recorder.writes.last?.httpBody)
        let sent = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        #expect(sent?["personId"] as? String == "fedcba9876543210fedcba9876543210" && sent?["hours"] as? Int == 48)
    }

    @Test func previewSignsInAsThatPerson() async throws {
        let joined = #"""
        {"token": "tsr_preview", "person": {"id": "0123456789abcdef0123456789abcdef", "name": "Viewer One"},
         "device": {"id": "dev9", "name": "Treasurr preview"}}
        """#
        let invite = Self.invite
        let fake = FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/family/people"): .fixture("family-people")
            case ("POST", "/v1/family/invites"): .body(201, invite)
            case ("POST", "/v1/family/join"): .body(201, joined)
            default: .empty(404)
            }
        }
        let context = FakeContext(fake)
        let model = FamilyPeopleModel(cache: .disabled) { base in fake.client(token: nil, base: base) }
        await model.refresh(context)
        let me = model.invitable[0]

        context.allowWrites = false
        #expect(await model.previewAccount(as: me, context) == nil)
        #expect(await fake.recorder.writes.isEmpty)

        context.allowWrites = true
        let account = try #require(await model.previewAccount(as: me, context))
        #expect(account.token == "tsr_preview" && account.baseURL == FakeGateway.base && account.device.name == "Treasurr preview")
        #expect(context.prompts.last == "Preview Paul's TV as Viewer One")
        let writes = await fake.recorder.writes
        #expect(writes.map(\.gatewayPath) == ["/v1/family/invites", "/v1/family/join"])
        let sent = try JSONSerialization.jsonObject(with: writes[0].httpBody ?? Data()) as? [String: Any]
        #expect(sent?["hours"] as? Int == 1)
        #expect(writes[1].value(forHTTPHeaderField: "Authorization") == nil)
        #expect(String(decoding: writes[1].httpBody ?? Data(), as: UTF8.self).contains("Treasurr preview"))
        #expect(model.previewing == nil && model.invite == nil)
    }

    @Test func helperReports() async throws {
        let model = HelperReportsModel(cache: .disabled)
        await model.refresh(FakeContext(Self.gateway()))
        #expect(model.reports.map(\.status) == ["checking", "done", "failed"])
        let fixed = try #require(model.report(id: "1a2b3c4d5e6f"))
        #expect(fixed.problemLabel == "Won't play" && fixed.fixed)
        #expect(fixed.actions.map(\.label) == ["Rebuilt the channel list"])
        #expect(model.reports[2].findings.isEmpty && model.reports[2].error == "the check took too long")
    }

    @Test func olderGatewayHidesTheScreens() async {
        let fake = FakeGateway { _, _, _ in .body(404, #"{"error": {"code": "not_found", "message": "no such route"}}"#) }
        let people = FamilyPeopleModel(cache: .disabled)
        await people.refresh(FakeContext(fake))
        #expect(people.unavailable && people.error == nil)
        let reports = HelperReportsModel(cache: .disabled)
        await reports.refresh(FakeContext(fake))
        #expect(reports.unavailable)
    }
}
