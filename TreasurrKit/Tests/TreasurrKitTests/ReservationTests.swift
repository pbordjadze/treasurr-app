import Foundation
import Testing
@testable import TreasurrKit

// Reserving Live TV. Everything here is invented.

@Suite("Live TV: reservations")
@MainActor
struct ReservationTests {
    nonisolated static let guide = """
        {"programmes":[
          {"title":"Late Film","start":"2026-12-05T22:00:00Z","end":"2026-12-06T00:30:00Z"},
          {"title":"Big Match","start":"2026-12-06T15:00:00Z","end":"2026-12-06T17:00:00Z"}]}
        """
    nonisolated static let taken = """
        {"reservations":[{"id":"r1","channelId":"c9","start":"2026-12-05T21:00:00Z","end":"2026-12-05T23:00:00Z","mine":false}]}
        """
    nonisolated static let channel = LiveChannel(id: "c1", name: "Goal TV")

    private func model() -> ReservationsModel {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return ReservationsModel(calendar: calendar) { Date(timeIntervalSince1970: 1_796_000_000) }
    }

    @Test func picksAndReserves() async throws {
        let gateway = FakeGateway { method, path, query in
            switch (method, path) {
            case ("GET", "/v1/family/livetv/guide"): query["channel"] == "c1" ? .body(200, Self.guide) : .empty(400)
            case ("POST", _): .body(201, #"{"id":"r2","channelId":"c1","title":"Big Match","start":"2026-12-06T15:00:00Z","end":"2026-12-06T17:00:00Z","mine":true}"#)
            case ("DELETE", _): .empty(204)
            default: .body(200, Self.taken)
            }
        }
        let context = FakeContext(gateway)
        let model = model()
        await model.refresh(context)
        await model.guide(Self.channel, context)
        #expect(model.days.map { $0.programmes.map(\.title) } == [["Late Film"], ["Big Match"]])
        #expect(model.taken(model.days[0].programmes[0])?.id == "r1")
        let match = model.days[1].programmes[0]
        #expect(model.taken(match) == nil)
        #expect(await model.reserve(match, context))
        #expect(model.reservations.map(\.id) == ["r1", "r2"])
        let sent = try #require(await gateway.recorder.writes.first).bodyText
        #expect(sent.contains(#""start":"2026-12-06T15:00:00Z""#))
        await model.cancel(model.reservations[1], context)
        #expect(model.reservations.map(\.id) == ["r1"])
    }

    @Test func whatCantBeReserved() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let model = model()
        func show(_ from: Double, _ to: Double) -> LiveProgramme {
            LiveProgramme(title: "x", start: now.addingTimeInterval(from * 60), end: now.addingTimeInterval(to * 60))
        }
        #expect(model.refusal(show(-30, 4)) == "Almost over")
        #expect(model.refusal(show(10, 400)) == "Too long to reserve")
        #expect(model.refusal(show(-30, 60)) == nil)
    }

    @Test func someoneWasFaster() async {
        let context = FakeContext(FakeGateway { method, path, _ in
            if method == "POST" { return .body(409, #"{"error":{"code":"reserved","message":"x"}}"#) }
            return .body(200, path.hasSuffix("guide") ? Self.guide : Self.taken)
        })
        let model = model()
        await model.guide(Self.channel, context)
        #expect(await model.reserve(model.days[0].programmes[0], context) == false)
        #expect(model.outcome?.message == "Someone else has reserved that time.")
        #expect(model.reservations.count == 1)
    }

    @Test func takingOver() async throws {
        let gateway = FakeGateway { method, _, _ in
            method == "GET"
                ? .body(200, #"{"holds":[{"id":"h1","userId":"u1","start":"2026-12-05T18:00:00Z","end":"2026-12-05T23:00:00Z","takeOver":true},{"id":"h2","userId":"u2","channelId":"c1","title":"Big Match","start":"2026-12-06T15:00:00Z","end":"2026-12-06T17:00:00Z"}]}"#)
                : .body(201, "{}")
        }
        let context = FakeContext(gateway)
        let model = LiveHoldsModel()
        #expect(model.unavailable)
        let person = try JSONDecoder().decode(
            FamilyPersonInfo.self, from: Data(#"{"id":"u1","name":"Alex","liveTV":true,"remote":true,"seerr":true,"devices":1}"#.utf8))
        await model.takeOver(for: person, context)
        #expect(context.prompts == ["Take over Live TV"])
        #expect(await gateway.recorder.writes.first?.bodyText == #"{"personId":"u1"}"#)
        #expect(model.takeOver?.id == "h1")
        #expect(model.reservations.map(\.id) == ["h2"])
        context.allowWrites = false
        await model.remove(model.holds[0], context)
        #expect(await gateway.recorder.writes.count == 1)
    }

    @Test func warnsAViewer() async {
        let context = FakeContext(FakeGateway { method, _, _ in
            method == "POST"
                ? .body(201, #"{"url":"https://example.com/w/index.m3u8","channelId":"c1","ends":"2030-01-01T00:00:00Z"}"#)
                : .body(200, #"{"channels":[{"id":"c1","name":"Goal TV"}],"warning":{"at":"2026-12-05T18:00:00Z","takeOver":true}}"#)
        })
        let model = FamilyWatchModel(cache: .disabled)
        await model.refresh(context)
        #expect(model.warningMessage == nil)  // nothing plays here
        await model.watch(Self.channel, context)
        #expect(model.warningMessage?.hasPrefix("Paul needs Live TV. This channel stops at") == true)
    }
}
