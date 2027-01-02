import Foundation
import Testing
@testable import TreasurrKit

@Suite("Family: leaving soon and sending")
@MainActor
struct FamilyShareTests {
    nonisolated static let leaving = #"""
        {"titles": [{"kind": "movie", "tmdbId": 7, "title": "Film 7", "year": "1963", "itemId": "abc", "status": {"stage": "ready"}, "goes": "2027-01-15"}]}
        """#
    nonisolated static let sent = #"""
        {"sent": [
          {"id": "s2", "from": "Ada", "at": "2027-01-02T03:00:00Z", "title": {"kind": "tv", "tmdbId": 8, "title": "Show 8", "status": {"stage": "none"}}},
          {"id": "s1", "from": "Bo", "at": "2027-01-01T03:00:00Z", "title": {"kind": "movie", "tmdbId": 9, "title": "Film 9", "status": {"stage": "ready"}}}]}
        """#
    nonisolated static let friends = #"{"people": [{"id": "p1", "name": "Ada"}, {"id": "p2", "name": "Bo"}]}"#

    nonisolated static func gateway(write: FakeGateway.Reply = .empty(204), friends: FakeGateway.Reply = .body(200, Self.friends)) -> FakeGateway {
        FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/family/leaving"): .body(200, Self.leaving)
            case ("GET", "/v1/family/sent"): .body(200, Self.sent)
            case ("GET", "/v1/family/friends"): friends
            case ("GET", _): .empty(404)
            default: write
            }
        }
    }

    @Test func showsAndRemembers() async {
        let cache = FamilyHomeTests.cache()
        defer { cache.clear() }
        let model = FamilyShareModel(cache: cache)
        await model.refresh(FakeContext(Self.gateway()))
        #expect(model.leaving.map(\.title.title) == ["Film 7"] && model.leaving[0].goes == "2027-01-15")
        #expect(model.sent.map(\.from) == ["Ada", "Bo"] && model.friends.count == 2)
        #expect(model.leaving(model.leaving[0].title) != nil && model.leaving(model.sent[0].title) == nil)

        // An older server, or none: the last copy stays.
        let again = FamilyShareModel(cache: cache)
        await again.refresh(FakeContext(FakeGateway { _, _, _ in .empty(404) }))
        #expect(again.leaving.count == 1 && again.sent.count == 2 && again.friends.count == 2)
        // One that fails doesn't hide the others.
        let some = FamilyShareModel(cache: .disabled)
        await some.refresh(FakeContext(Self.gateway(friends: .empty(503))))
        #expect(some.leaving.count == 1 && some.sent.count == 2 && some.friends.isEmpty)
    }

    @Test func says() {
        let title = FamilyTitle(kind: .movie, tmdbId: 7, title: "Film 7", status: FamilyStatus(stage: .ready))
        let item = FamilyLeaving(title: title, goes: "2027-01-15")
        #expect(item.sentence(now: GatewayDay.parse("2027-01-02")!) == "Goes around \(FamilyTitleDetail.day("2027-01-15", now: GatewayDay.parse("2027-01-02")!)!)")
        #expect(item.sentence(now: GatewayDay.parse("2026-12-30")!).contains("2027"))
        #expect(item.sentence(now: GatewayDay.parse("2027-01-16")!) == "Goes any day now")
        #expect(FamilyLeaving(title: title, goes: nil).sentence() == "Goes soon")
    }

    @Test func keeps() async {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = FamilyShareModel(cache: .disabled)
        await model.refresh(context)
        #expect(await model.keep(model.leaving[0], context))
        #expect(model.kept == ["movie-7"] && model.keeping.isEmpty && model.problem == nil)
        #expect(await fake.recorder.requests.last?.url?.path.hasSuffix("/v1/family/leaving/abc/keep") == true)
        let count = await fake.recorder.requests.count
        await model.keep(model.leaving[0], context) // once is enough
        #expect(await fake.recorder.requests.count == count)

        let gone = FamilyShareModel(cache: .disabled)
        let refused = FakeContext(Self.gateway(write: .empty(404)))
        await gone.refresh(refused)
        #expect(await !gone.keep(gone.leaving[0], refused))
        #expect(gone.kept.isEmpty && gone.leaving.isEmpty && gone.problem == nil)
        let down = FakeContext(Self.gateway(write: .empty(503)))
        await gone.refresh(down)
        #expect(await !gone.keep(gone.leaving[0], down))
        #expect(gone.problem?.id == "movie-7" && gone.leaving.count == 1)
    }

    @Test func forgets() async {
        let context = FakeContext(Self.gateway())
        let model = FamilyShareModel(cache: .disabled)
        await model.refresh(context)
        await model.forget(model.sent[0], context)
        #expect(model.sent.map(\.id) == ["s1"])

        let failing = FakeContext(Self.gateway(write: .empty(503)))
        await model.refresh(failing)
        await model.forget(model.sent[0], failing)
        #expect(model.sent.map(\.id) == ["s2", "s1"])
        // Somebody's other phone did it already.
        await model.forget(model.sent[0], FakeContext(Self.gateway(write: .empty(404))))
        #expect(model.sent.map(\.id) == ["s1"])
    }

    @Test func sends() async throws {
        let title = FamilyTitle(kind: .movie, tmdbId: 7, title: "Film 7", status: FamilyStatus(stage: .ready))
        let ada = try APIClient.decode(FamilyFriend.self, from: Data(#"{"id": "p1", "name": "Ada"}"#.utf8))
        let model = FamilySendModel(title)
        await model.send(to: ada, FakeContext(Self.gateway(write: .empty(429))))
        #expect(model.done.isEmpty && model.problem == "That's a lot for one day. Try again tomorrow.")
        let fake = Self.gateway()
        await model.send(to: ada, FakeContext(fake))
        #expect(model.done == ["p1"] && model.problem == nil && model.sending == nil)
        let request = await fake.recorder.requests.last
        #expect(request?.url?.path.hasSuffix("/v1/family/sent") == true && request?.httpMethod == "POST")
    }

    @Test func refs() {
        #expect(FamilyTitleRef("movie-949")?.tmdbId == 949 && FamilyTitleRef("tv-1")?.kind == .tv)
        for bad in ["", "movie", "movie-", "movie--4", "film-3", "movie-3-4", "movie-0"] {
            #expect(FamilyTitleRef(bad) == nil)
        }
    }
}
