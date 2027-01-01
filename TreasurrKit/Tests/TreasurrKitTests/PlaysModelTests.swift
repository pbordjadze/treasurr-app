import Foundation
import Testing
@testable import TreasurrKit

@Suite("Recently watched")
@MainActor
struct PlaysModelTests {
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    static func gateway() -> FakeGateway {
        FakeGateway { _, path, _ in
            path == "/v1/stats/plays" ? .fixture("stat-plays") : .empty(404)
        }
    }

    @Test func loadsAndGroupsByDay() async {
        let context = FakeContext(Self.gateway())
        let model = PlaysModel(cache: .disabled, calendar: Self.utc)
        await model.refresh(context)
        #expect(model.loaded && !model.unavailable && model.error == nil && context.successes == 1)
        #expect(model.days.count == 2)
        #expect(model.days[0].plays.map(\.title) == ["Heat", "Bleak House"])
        #expect(model.days[0].plays[0].media == MediaRef(kind: .movie, tmdbId: 949))
        #expect(model.days[0].plays[1].media == MediaRef(kind: .tv, tmdbId: 62852))
        #expect(model.days[1].plays.map(\.kind) == ["other"])
        #expect(model.days[1].plays[0].media == nil)
    }

    @Test func groupsInThePhonesTimeZone() {
        // 23:30 and 00:30 UTC are the same evening in New York.
        let late = Date(timeIntervalSince1970: 1_791_243_000)  // 2026-10-05 23:30 UTC
        let plays = [late, late.addingTimeInterval(3600)].map {
            RecentPlay(
                user: "viewer1", title: "Heat", subtitle: nil, kind: "movie", start: $0, minutes: 60,
                poster: nil, mediaType: nil, tmdbId: nil)
        }
        var newYork = Self.utc
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        #expect(PlayDay.group(plays, calendar: Self.utc).count == 2)
        #expect(PlayDay.group(plays, calendar: newYork).count == 1)
        #expect(PlayDay.group(plays, calendar: newYork)[0].plays.first?.start == late.addingTimeInterval(3600))
    }

    @Test func olderGatewayIsUnavailableNotAnError() async {
        let context = FakeContext(FakeGateway { _, _, _ in
            .body(404, #"{"error": {"code": "not_found", "message": "Not found."}}"#)
        })
        let model = PlaysModel(cache: .disabled, calendar: Self.utc)
        await model.refresh(context)
        #expect(model.loaded && model.unavailable && model.days.isEmpty)
        #expect(model.error == nil && context.errors.isEmpty)
    }

    @Test func keepsTheCachedPlaysWhenARefreshFails() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: "treasurr-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ResponseCache(directory: directory)
        await PlaysModel(cache: cache, calendar: Self.utc).refresh(FakeContext(Self.gateway()))

        let model = PlaysModel(cache: cache, calendar: Self.utc)
        model.restore()
        #expect(model.days.flatMap(\.plays).count == 3)
        #expect(model.loaded)  // the last copy is an answer: no spinner

        let offline = FakeContext(FakeGateway { _, _, _ in
            .body(502, #"{"error": {"code": "upstream_down", "message": "jellyfin did not respond"}}"#)
        })
        await model.refresh(offline)
        #expect(model.days.flatMap(\.plays).count == 3)
        #expect(model.error != nil && offline.errors.count == 1)
    }
}
