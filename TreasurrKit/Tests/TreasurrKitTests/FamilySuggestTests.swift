import Foundation
import Testing
@testable import TreasurrKit

@Suite("Family: suggestions")
@MainActor
struct FamilySuggestTests {
    nonisolated static func title(_ id: Int) -> String {
        #"{"kind": "movie", "tmdbId": \#(id), "title": "Film \#(id)", "status": {"stage": "none"}}"#
    }

    nonisolated static let rows = """
        {"rows": [{"titles": [\(title(1)), \(title(2))]}, {"because": "Film 9", "titles": [\(title(3))]},
                  {"because": "Film 8", "loved": true, "titles": [\(title(4))]}]}
        """

    nonisolated static func gateway(write: FakeGateway.Reply = .empty(204)) -> FakeGateway {
        FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/family/suggestions"): .body(200, Self.rows)
            case ("GET", "/v1/family/titles/movie/1/similar"): .body(200, #"{"titles": [\#(Self.title(5))]}"#)
            case ("GET", _): .empty(404)
            default: write
            }
        }
    }

    @Test func rowsSayWhy() async {
        let cache = FamilyHomeTests.cache()
        defer { cache.clear() }
        let model = FamilySuggestModel(cache: cache)
        let fake = Self.gateway()
        await model.refresh(FakeContext(fake))
        #expect(model.rows.map(\.heading) == ["You might like", "Because you watched Film 9", "Because you love Film 8"])
        await model.refresh(FakeContext(fake))  // not again so soon
        #expect(await fake.recorder.requests.count == 1)
        await model.refresh(FakeContext(fake), now: true)
        #expect(await fake.recorder.requests.count == 2)

        let again = FamilySuggestModel(cache: cache)
        await again.refresh(FakeContext(FakeGateway { _, _, _ in .empty(502) }))
        #expect(again.rows.count == 3)
    }

    @Test func whatIsHereHasItsOwnRow() async {
        let cache = FamilyHomeTests.cache()
        defer { cache.clear() }
        let model = FamilySuggestModel(cache: cache)
        let fake = FakeGateway { _, _, _ in
            .body(200, #"{"rows": [{"titles": [\#(Self.title(1))]}, {"here": true, "titles": [\#(Self.title(2)), \#(Self.title(3))]}]}"#)
        }
        await model.refresh(FakeContext(fake))
        #expect(model.rows.map(\.heading) == ["You might like", "Here, and new to you"])
        #expect(model.rows[1].with([]).here)
        #expect(await fake.recorder.requests.first?.url?.query == "here=1")
    }

    @Test func notForMe() async {
        let model = FamilySuggestModel(cache: .disabled)
        let fake = Self.gateway()
        let context = FakeContext(fake)
        await model.refresh(context)
        let film = model.rows[1].titles[0]
        #expect(model.has(film))
        await model.notForMe(film, context)
        #expect(model.rows.count == 2 && !model.has(film) && model.undo?.id == film.id)
        #expect(await fake.recorder.requests.last?.httpMethod == "PUT")
        #expect(await fake.recorder.requests.last?.url?.path.hasSuffix("/suggestions/not/movie/3") == true)
        await model.refresh(context, now: true)  // an answer from before
        #expect(!model.has(film))
        await model.takeBack(context)
        #expect(model.has(film) && model.undo == nil)
        #expect(await fake.recorder.requests.last?.httpMethod == "DELETE")

        await model.notForMe(film, FakeContext(Self.gateway(write: .empty(503))))
        #expect(model.has(film) && model.undo == nil && model.problem != nil)
        await model.notForMe(film, context)
        model.forgetUndo(film)
        #expect(model.undo == nil && !model.has(film) && model.problem == nil)
    }

    @Test func undoComesAfter() async {
        let cache = FamilyHomeTests.cache()
        defer { cache.clear() }
        let fake = FakeGateway { method, _, _ in
            method == "GET" ? .body(200, Self.rows) : method == "PUT" ? .slow(.empty(204)) : .empty(204)
        }
        let context = FakeContext(fake)
        let model = FamilySuggestModel(cache: cache)
        await model.refresh(context)
        #expect(Set(model.rows.map(\.id)).count == 3)
        let film = model.rows[1].titles[0]
        async let no: Void = model.notForMe(film, context)
        try? await Task.sleep(for: .milliseconds(20))
        await model.takeBack(context)
        await no
        #expect(await fake.recorder.requests.map(\.httpMethod) == ["GET", "PUT", "DELETE"])
        #expect(model.has(film))

        // The last copy doesn't bring back what they said no to.
        await model.notForMe(film, context)
        let again = FamilySuggestModel(cache: cache)
        again.restore()
        #expect(again.rows.count == 2 && !again.has(film))
    }

    @Test func failuresAreTakenBack() async {
        // Only the first of two fails: that one comes back, the other stays away.
        let one = FakeGateway { method, path, _ in
            method == "GET" ? .body(200, Self.rows) : path.hasSuffix("/3") ? .slow(.empty(503)) : .empty(204)
        }
        let model = FamilySuggestModel(cache: .disabled)
        await model.refresh(FakeContext(one))
        let first = model.rows[1].titles[0], second = model.rows[2].titles[0]
        async let no: Void = model.notForMe(first, FakeContext(one))
        try? await Task.sleep(for: .milliseconds(20))
        await model.notForMe(second, FakeContext(one))
        await no
        #expect(model.has(first) && !model.has(second) && model.undo?.id == second.id && model.problem != nil)

        // Offline, "Not for me" and then Undo: as it was.
        let down = FakeContext(FakeGateway { _, _, _ in .slow(.empty(503)) })
        async let again: Void = model.notForMe(first, down)
        try? await Task.sleep(for: .milliseconds(20))
        await model.takeBack(down)
        await again
        #expect(model.has(first) && model.undo == nil)
    }

    @Test func askedAndSimilar() async throws {
        let model = FamilySuggestModel(cache: .disabled)
        let context = FakeContext(Self.gateway())
        await model.refresh(context)
        let request = try APIClient.decode(FamilyRequest.self, from: Data(#"""
        {"id": 1, "kind": "movie", "tmdbId": 2, "title": "Film 2", "created": "2026-10-06T03:00:00Z", "status": {"stage": "waiting"}}
        """#.utf8))
        model.asked(request)
        #expect(model.rows[0].titles.map(\.status.stage) == [.none, .waiting])

        let similar = FamilySimilarModel()
        await similar.load(model.rows[0].titles[0], context)
        #expect(similar.titles.map(\.tmdbId) == [5])
        let none = FamilySimilarModel()
        await none.load(model.rows[0].titles[1], context)
        #expect(none.titles.isEmpty)
    }
}
