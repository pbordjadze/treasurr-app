import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import TreasurrKit

// Watch while recording (A26). `replay.json` and the shapes below were written
// by hand on 2026-10-06 from the contract the gateway is being built to
// (treasurr-api, API.md: GET /v1/replay), before it was deployed. Replace the
// fixture with an anonymized capture once it is. Names are made up.

private let matchID = "8f14e45fceea167a5a36dedd4bea2543"
private let newsID = "c9f0f895fb98ab9159f51fd0297e236d"
private let planetID = "45c48cce2e2d7fbdea1afc51c7c6ad26"
/// The fixture's `updated`: the models' clock stands still there.
private let fixtureRead = GatewayDate.parse("2026-10-06T20:31:05.123456789Z")!

/// The match after a seek, as the gateway answers it: with the channel's
/// state from before the seek.
private func landed(_ position: Int, state: String = "playing") -> String {
    #"""
    {"id": "\#(matchID)", "title": "Match of the Day", "channel": "UK: BBC One HD", "tvChannel": "Replay 1",
     "started": "2026-10-06T19:29:00Z", "recorded": 3725, "finished": false, "position": \#(position),
     "live": false, "state": "\#(state)", "viewers": [{"user": "Viewer One", "device": "Living Room"}]}
    """#
}

/// A revoked or unknown device token.
private let turnedDown = #"{"error": {"code": "unauthorized", "message": "missing or invalid device token"}}"#
/// Seeks too close together (about 2 a second per device, bursts of 5).
private let tooSoon = #"{"error": {"code": "rate_limited", "message": "one moment; that's a lot of skipping at once"}}"#

/// Waits (up to 5 seconds) until the fake gateway has seen `count` writes.
private func waitForWrites(_ fake: FakeGateway, _ count: Int) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while await fake.recorder.writes.count < count, ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
}

/// When each request reached the fake gateway, from inside its `@Sendable` route.
private final class Stamps: @unchecked Sendable {
    private let lock = NSLock()
    private var instants: [ContinuousClock.Instant] = []

    func mark() {
        lock.lock()
        defer { lock.unlock() }
        instants.append(.now)
    }

    /// The time from each request to the next.
    var gaps: [Duration] {
        lock.lock()
        defer { lock.unlock() }
        return zip(instants, instants.dropFirst()).map { $0.duration(to: $1) }
    }
}

private func gateway(seek: @escaping @Sendable () -> FakeGateway.Reply = { .body(200, landed(2450)) }) -> FakeGateway {
    FakeGateway { method, path, _ in
        if method == "GET", path == "/v1/replay" { return .fixture("replay") }
        if method == "POST", path == "/v1/replay/\(matchID)/seek" { return seek() }
        return .empty(404)
    }
}

/// A seek's body.
private struct Sent: Decodable, Equatable {
    var to: Int?
    var by: Int?
    var live: Bool?
}

private func sent(_ request: URLRequest) -> Sent? {
    try? JSONDecoder().decode(Sent.self, from: request.httpBody ?? Data())
}

@Suite("Replay: shapes and words")
struct ReplayShapeTests {
    static let start = GatewayDate.parse("2026-10-06T19:29:00Z")!

    static func recording(
        position: Int? = 2480, recorded: Int = 3725, live: Bool = false, finished: Bool = false,
        state: ReplayState = .playing, viewers: [ReplayViewer] = [], others: Int = 0, tv: String? = "Replay 1"
    ) -> ReplayRecording {
        ReplayRecording(
            id: "a", title: "Match of the Day", channel: "UK: BBC One HD", tvChannel: tv, started: start,
            recorded: recorded, finished: finished, position: position, live: live, state: state,
            viewers: viewers, others: others)
    }

    @Test func readsTheGatewaysShape() throws {
        let list = Fixtures.load(ReplayList.self, "replay")
        #expect(list.updated == fixtureRead)
        // Newest first, as the gateway sends them.
        #expect(list.recordings.map(\.id) == [planetID, newsID, matchID])

        let match = list.recordings[2]
        #expect(match.title == "Match of the Day" && match.subtitle == "Highlights" && match.channel == "UK: BBC One HD")
        #expect(match.tvChannel == "Replay 1" && match.state == .playing && match.isWatched)
        #expect(match.recorded == 3725 && match.position == 2480 && !match.live && !match.finished)
        #expect(match.started == Self.start && match.ends == GatewayDate.parse("2026-10-06T21:00:00Z"))
        #expect(match.viewers == [ReplayViewer(user: "Viewer One", device: "Living Room")])
        #expect(match.others == 0 && match.problem == nil && match.problemText == nil)

        // Missing is nil: nobody watching, no subtitle, no scheduled end.
        let news = list.recordings[1]
        #expect(news.subtitle == nil && news.ends == nil && news.position == nil && news.viewers.isEmpty)
        #expect(!news.isWatched && news.state == .idle && news.progress == 0)

        // Not on a Replay channel, with a problem for Paul.
        let planet = list.recordings[0]
        #expect(planet.tvChannel == nil && planet.viewers.isEmpty)
        #expect(planet.problemText == "The recording's folder isn't mapped.")

        // Fractions of a second, null lists, an unknown state or an end that
        // isn't one don't stop it reading.
        let odd = try APIClient.decode(ReplayRecording.self, from: Data(#"""
            {"id": "x", "started": "2026-10-06T20:00:00.1234567Z", "ends": "2026-10-06T20:00:00.1234567Z",
             "recorded": 61.9, "position": null, "state": "rewinding", "viewers": null, "problem": ""}
            """#.utf8))
        #expect(odd.recorded == 61 && odd.position == nil && odd.state == .unknown && odd.ends == nil)
        #expect(odd.title.isEmpty && odd.viewers.isEmpty && !odd.live && !odd.finished && odd.others == 0)
        #expect(odd.problemText == nil)
        // Nothing recording.
        let none = try APIClient.decode(ReplayList.self, from: Data(#"{"recordings": null, "updated": "2026-10-06T20:31:05Z"}"#.utf8))
        #expect(none.recordings.isEmpty && none.updated != nil)
    }

    @Test func clocksAndDurations() {
        #expect(Format.clock(0) == "0:00")
        #expect(Format.clock(59) == "0:59")
        #expect(Format.clock(2480) == "41:20")
        #expect(Format.clock(3600) == "1:00:00")
        #expect(Format.clock(3725) == "1:02:05")
        #expect(Format.clock(-5) == "0:00")
        #expect(Format.spokenDuration(30) == "under a minute")
        #expect(Format.spokenDuration(60) == "1 minute")
        #expect(Format.spokenDuration(2480) == "41 minutes")
        #expect(Format.spokenDuration(3600) == "1 hour")
        #expect(Format.spokenDuration(4320) == "1 hour 12 minutes")
        #expect(Format.spokenDuration(7380) == "2 hours 3 minutes")
        #expect(Format.spokenDuration(-1) == "under a minute")
        // For VoiceOver: a place in a recording in words.
        #expect(Format.spokenClock(0) == "0 seconds" && Format.spokenClock(-5) == "0 seconds")
        #expect(Format.spokenClock(1) == "1 second" && Format.spokenClock(59) == "59 seconds")
        #expect(Format.spokenClock(60) == "1 minute" && Format.spokenClock(2480) == "41 minutes 20 seconds")
        #expect(Format.spokenClock(3600) == "1 hour" && Format.spokenClock(3601) == "1 hour 1 second")
        #expect(Format.spokenClock(3725) == "1 hour 2 minutes 5 seconds")
    }

    @Test func seeksStayWithinWhatsRecorded() {
        let match = Self.recording()
        #expect(match.target(of: .by(-30)) == 2450 && match.target(of: .by(300)) == 2780)
        #expect(match.target(of: .by(-5000)) == 0 && match.target(of: .by(5000)) == 3725)
        #expect(match.target(of: .to(0)) == 0 && match.target(of: .to(99_999)) == 3725)
        #expect(match.target(of: .live) == 3715)
        #expect(abs(match.progress - 2480.0 / 3725.0) < 1e-9)
        #expect(match.allows(.live) && match.allows(.by(30)) && match.allows(.to(0)))

        // Nobody watching: nothing to move.
        let idle = Self.recording(position: nil, state: .idle)
        #expect(idle.target(of: .by(30)) == nil && !idle.allows(.to(0)) && !idle.allows(.live))
        // At an edge, that way doesn't move it.
        let atStart = Self.recording(position: 0)
        #expect(!atStart.allows(.by(-30)) && !atStart.allows(.to(0)) && atStart.allows(.by(30)))
        let atEnd = Self.recording(position: 3725, live: true)
        #expect(!atEnd.allows(.by(30)) && !atEnd.allows(.live) && atEnd.allows(.by(-30)))
        #expect(!Self.recording(finished: true).allows(.live))
    }

    @Test func scrubbing() {
        let match = Self.recording()  // 41:20 into 1:02:05, still recording
        // Letting go where it is (a touch, not a skip) doesn't move it.
        #expect(match.scrub(to: 2480) == nil && match.scrub(to: 2482) == nil && match.scrub(to: 2478) == nil)
        #expect(match.scrub(to: 2483) == .to(2483) && match.scrub(to: 600) == .to(600))
        #expect(match.scrub(to: -40) == .to(0))
        // The far end while it records is live, 10 seconds behind what's
        // recorded: the very end is the waiting card.
        #expect(match.scrub(to: 3725) == .live && match.scrub(to: 3715) == .live && match.target(of: .live) == 3715)
        #expect(match.scrub(to: 3714) == .to(3714))
        // Live already: the far end doesn't move it.
        let live = Self.recording(position: 3712, live: true)
        #expect(live.scrub(to: 3725) == nil && live.scrub(to: 3000) == .to(3000))
        // Over: the end is the end.
        let over = Self.recording(position: 3600, recorded: 3650, finished: true)
        #expect(over.scrub(to: 3650) == .to(3650) && over.scrub(to: 9999) == .to(3650))
        // Nobody watching: nothing to move.
        #expect(Self.recording(position: nil, state: .idle).scrub(to: 100) == nil)
    }

    @Test func aSeeksAnswerPlaysOnWhereThereIsRoom() {
        // The answer has the channel's state from before the seek: caught up
        // and skipped back, it plays on rather than stand still.
        let back = Self.recording(position: 3000, state: .waiting).afterSeek()
        #expect(back.state == .playing && back.position == 3000 && back.advanced(by: 4).position == 3004)
        // 5 seconds recorded ahead is room enough; closer, it waits for more.
        #expect(Self.recording(position: 3720, state: .waiting).afterSeek().state == .playing)
        #expect(Self.recording(position: 3721, state: .waiting).afterSeek().state == .waiting)
        #expect(Self.recording(position: 2000, state: .stalled).afterSeek().state == .playing)
        // Over: anywhere before the end plays; at the end it stays at the end.
        let over = Self.recording(position: 3600, recorded: 3650, finished: true, state: .finished)
        #expect(over.afterSeek().state == .playing && over.afterSeek().advanced(by: 100).position == 3650)
        #expect(Self.recording(position: 3650, recorded: 3650, finished: true, state: .finished).afterSeek().state == .finished)
        // Playing, or nobody on it: as it was.
        #expect(Self.recording().afterSeek() == Self.recording())
        #expect(Self.recording(position: nil, state: .idle).afterSeek().state == .idle)
    }

    @Test func pollsAsOftenAsThereIsSomethingToSee() {
        func pause(_ misses: Int, unavailable: Bool = false, empty: Bool = false) -> Duration {
            ReplayModel.pause(misses: misses, unavailable: unavailable, empty: empty, every: .seconds(5))
        }
        // Something recording: every 5 seconds. Nothing: every 15 (the gateway looks every 30).
        #expect(pause(0) == .seconds(5) && pause(0, empty: true) == .seconds(15))
        // No replays here at all: once a minute.
        #expect(pause(0, unavailable: true, empty: true) == .seconds(60) && pause(3, unavailable: true) == .seconds(60))
        // Reads failing in a row: twice as long each time from the second, up to 30 seconds.
        #expect([1, 2, 3, 4, 5, 1000].map { pause($0) } == [5, 10, 20, 30, 30, 30].map { Duration.seconds($0) })
        #expect([1, 2, 3].map { pause($0, empty: true) } == [15, 30, 30].map { Duration.seconds($0) })
    }

    @Test func movesOnAtNormalSpeed() {
        let match = Self.recording()
        #expect(match.advanced(by: 0.9) == match)  // not a whole second yet
        #expect(match.advanced(by: -5) == match)
        #expect(match.advanced(by: .nan) == match)
        let later = match.advanced(by: 10.5)
        #expect(later.recorded == 3735 && later.position == 2490 && !later.live)
        #expect(match.advanced(by: 59.999_999_9).position == 2540)

        // Live and keeping up stays live.
        let live = Self.recording(position: 3715, live: true).advanced(by: 60)
        #expect(live.recorded == 3785 && live.position == 3775 && live.live)
        // Caught up and waiting: the channel waits for more, still live.
        let waiting = Self.recording(position: 3725, live: true, state: .waiting).advanced(by: 8)
        #expect(waiting.recorded == 3733 && waiting.position == 3725 && waiting.live)
        // Over: nothing more is recorded, and the channel stops at the end.
        let over = Self.recording(position: 3600, recorded: 3650, finished: true).advanced(by: 120)
        #expect(over.recorded == 3650 && over.position == 3650 && !over.live)
        // Stalled: nothing more is recorded for now.
        let stalled = Self.recording(state: .stalled).advanced(by: 30)
        #expect(stalled.recorded == 3725 && stalled.position == 2480)
        // Nobody watching: only the recording grows.
        let idle = Self.recording(position: nil, state: .idle).advanced(by: 30)
        #expect(idle.recorded == 3755 && idle.position == nil && !idle.live)
    }

    @Test func seekBodies() throws {
        func json(_ seek: ReplaySeek) throws -> String {
            String(decoding: try JSONEncoder().encode(seek), as: UTF8.self)
        }
        #expect(try json(.to(120)) == #"{"to":120}"#)
        #expect(try json(.by(-30)) == #"{"by":-30}"#)
        #expect(try json(.live) == #"{"live":true}"#)
        #expect(ReplaySkip.allCases.map(\.seek) == [.by(-300), .by(-30), .by(30), .by(300)])
        #expect(ReplaySkip.familyOrder.map(\.label) == ["Back 30 seconds", "Ahead 30 seconds", "Back 5 minutes", "Ahead 5 minutes"])
    }

    @Test func whoIsWatching() {
        let one = ReplayViewer(user: "Viewer One", device: "Living Room")
        let two = ReplayViewer(user: "Viewer Two", device: "Bedroom")
        #expect(one.label == "Viewer One on Living Room")
        #expect(ReplayViewer(user: "", device: "Bedroom").label == "Bedroom")
        #expect(ReplayViewer(user: "Viewer Two", device: "").label == "Viewer Two")
        #expect(ReplayViewer(user: "", device: "").label == "Someone")
        #expect(Self.recording(viewers: [one, two]).watchingText == "Viewer One on Living Room, Viewer Two on Bedroom")
        #expect(Self.recording(position: nil, state: .idle).watchingText == "Nobody watching · pick Replay 1 on the TV")
        #expect(Self.recording().watchingText == "A TV is on Replay 1")
        #expect(Self.recording(position: nil, tv: nil).watchingText == "Not on a Replay channel: they're all in use")
    }

    @Test func familyWords() {
        let you = ReplayViewer(user: "Viewer One", device: "Living Room")
        let pick = Self.recording(position: nil, state: .idle)
        #expect(pick.familyMode == .pickIt)
        #expect(pick.familyHint == "To watch from the start, open Live TV on your TV and pick Replay 1.")
        let yours = Self.recording(viewers: [you])
        #expect(yours.familyMode == .yours && yours.familyHint == "Your TV is 41:20 in.")
        let caughtUp = Self.recording(position: 3715, live: true, viewers: [you])
        #expect(caughtUp.familyHint == "You're caught up.")
        let elsewhere = Self.recording(others: 1)
        #expect(elsewhere.familyMode == .someoneElse && elsewhere.familyHint == "Someone else is watching this on Replay 1.")
        let busy = Self.recording(position: nil, state: .idle, tv: nil)
        #expect(busy.familyMode == .noChannel)
        #expect(pick.familyStatus == "Recording · 1 hour 2 minutes so far")
        #expect(Self.recording(recorded: 2480).familyStatus == "Recording · 41 minutes so far")
        #expect(Self.recording(recorded: 4320, finished: true).familyStatus == "Finished · 1 hour 12 minutes")

        let notWatching = APIError.server(status: 409, code: "not_watching", message: "nobody is connected to its slot")
        #expect(notWatching.familyMessage == "Your TV isn't on the Replay channel right now.")
        let words = [pick, yours, caughtUp, elsewhere, busy].flatMap { [$0.familyHint, $0.familyStatus] }
            + ReplaySkip.allCases.map(\.label) + [notWatching.familyMessage]
        for text in words {
            for banned in ["jellyfin", "stream", "seek", "token", "playout", "gateway", "slot"] {
                #expect(!text.lowercased().contains(banned), "\(text)")
            }
        }
    }
}

@Suite("Replay: the remote")
@MainActor
struct ReplayModelTests {
    @Test func readsAndMovesOn() async {
        let context = FakeContext(gateway())
        let model = ReplayModel(cache: .disabled, now: { fixtureRead })
        await model.refresh(context)
        #expect(model.loaded && !model.unavailable && model.error == nil && context.successes == 1)
        #expect(model.recordings.count == 3 && model.updated == fixtureRead)
        #expect(model.displayed(matchID)?.position == 2480)
        // A minute on, by itself.
        let later = model.displayed(matchID, at: fixtureRead.addingTimeInterval(60))
        #expect(later?.position == 2540 && later?.recorded == 3785)
        #expect(model.displayed(newsID, at: fixtureRead.addingTimeInterval(60))?.position == nil)
        #expect(model.displayed("gone") == nil)
    }

    @Test func hiddenWithoutReplays() async {
        // An older gateway, or replays turned off.
        let model = ReplayModel(cache: .disabled)
        await model.refresh(FakeContext(FakeGateway { _, _, _ in
            .body(404, #"{"error": {"code": "not_found", "message": "no such route"}}"#)
        }))
        #expect(model.unavailable && model.error == nil && model.loaded && model.recordings.isEmpty)

        // A family device without Live TV.
        let family = ReplayModel(cache: .disabled, route: .family)
        await family.refresh(FakeContext(FakeGateway { _, _, _ in
            .body(403, #"{"error": {"code": "forbidden_scope", "message": "Live TV isn't turned on for your account"}}"#)
        }))
        #expect(family.unavailable && family.error == nil)

        // Other trouble shows, over what's there.
        let down = ReplayModel(cache: .disabled, now: { fixtureRead })
        await down.refresh(FakeContext(gateway()))
        await down.refresh(FakeContext(FakeGateway { _, _, _ in
            .body(503, #"{"error": {"code": "upstream_down", "message": "the playout service isn't answering"}}"#)
        }))
        #expect(!down.unavailable && down.error != nil && down.recordings.count == 3)
    }

    @Test func aSeekShowsWhereItLandsStraightAway() async throws {
        let fake = gateway(seek: { .slow(.body(200, landed(2450))) })
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, now: { fixtureRead })
        await model.refresh(context)
        let seek = Task { await model.seek(matchID, .by(-30), context) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.seeking.contains(matchID) && model.pending[matchID] == 2450)
        #expect(model.displayed(matchID)?.position == 2450)
        // A read that lands meanwhile doesn't move it back.
        await model.refresh(context)
        #expect(model.displayed(matchID)?.position == 2450)

        #expect(await seek.value)
        #expect(model.displayed(matchID)?.position == 2450)
        #expect(model.pending.isEmpty && model.queued.isEmpty && model.seeking.isEmpty)
        // A remote doesn't ask for Face ID, and there's nothing to say when it worked.
        #expect(context.prompts.isEmpty && model.outcome == nil)
        let writes = await fake.recorder.writes
        #expect(writes.map(\.gatewayPath) == ["/v1/replay/\(matchID)/seek"])
        #expect(writes.map(sent) == [Sent(by: -30)])
    }

    @Test func tapsWhileOneIsOnItsWayAddUp() async throws {
        let fake = gateway(seek: { .slow(.body(200, landed(2510))) })
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, now: { fixtureRead })
        await model.refresh(context)
        let first = Task { await model.seek(matchID, .by(30), context) }
        try await Task.sleep(for: .milliseconds(50))
        // Three more taps while it's on its way: they wait as one, from where it lands.
        #expect(await model.seek(matchID, .by(30), context))
        #expect(await model.seek(matchID, .by(30), context))
        #expect(await model.seek(matchID, .by(30), context))
        #expect(model.queued[matchID] == .to(2600) && model.displayed(matchID)?.position == 2600)

        #expect(await first.value)
        let writes = await fake.recorder.writes
        #expect(writes.map(sent) == [Sent(by: 30), Sent(to: 2600)])
        #expect(model.queued.isEmpty && model.pending.isEmpty && model.seeking.isEmpty)
        #expect(context.prompts.isEmpty)

        // "Live" waiting its turn stays "live": the gateway knows where that is now.
        let again = Task { await model.seek(matchID, .by(-30), context) }
        try await waitForWrites(fake, 3)  // on its way (half a second after the last)
        #expect(await model.seek(matchID, .live, context))
        #expect(model.queued[matchID] == .live)
        #expect(await again.value)
        #expect(await fake.recorder.writes.map(sent).suffix(2) == [Sent(by: -30), Sent(live: true)])
    }

    @Test func refusalsPutItBack() async {
        let attempts = Counter()
        let fake = gateway(seek: {
            attempts.next() == 1
                ? .body(409, #"{"error": {"code": "not_watching", "message": "nobody is watching it"}}"#)
                : .body(404, #"{"error": {"code": "not_found", "message": "that recording is over"}}"#)
        })
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, now: { fixtureRead })
        await model.refresh(context)

        // Nobody's TV is on it any more: back where it was, and why.
        #expect(await model.seek(matchID, .to(0), context) == false)
        #expect(model.pending.isEmpty && model.queued.isEmpty && model.displayed(matchID)?.position == 2480)
        #expect(model.outcome?.message == "No TV is on Replay 1 right now." && model.outcome?.succeeded == false)

        // Over: said so, and the list is read again (as after the 409).
        #expect(await model.seek(matchID, .live, context) == false)
        #expect(model.outcome?.message == "That recording is over.")
        #expect(await fake.recorder.requests.filter { $0.httpMethod == "GET" }.count == 3)

        // Nobody watching: nothing is sent.
        #expect(await model.seek(newsID, .by(30), context) == false)
        #expect(model.outcome?.message == "No TV is on Replay 2 right now.")
        #expect(await fake.recorder.writes.count == 2)
        #expect(context.prompts.isEmpty && model.seeking.isEmpty)
    }

    @Test func aTapAfterARefusalGoesItsOwnWay() async throws {
        let posts = Counter()
        let fake = FakeGateway { method, path, _ in
            if method == "GET", path == "/v1/replay" { return .slow(.fixture("replay")) }
            if method == "POST", path == "/v1/replay/\(matchID)/seek" {
                return posts.next() == 1
                    ? .body(409, #"{"error": {"code": "not_watching", "message": "nobody is watching it"}}"#)
                    : .body(200, landed(2510))
            }
            return .empty(404)
        }
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, now: { fixtureRead })
        await model.refresh(context)
        let refused = Task { await model.seek(matchID, .by(30), context) }
        try await Task.sleep(for: .milliseconds(150))
        // Refused, and reading the list again: a new tap doesn't wait behind it.
        #expect(model.seeking.isEmpty && model.pending.isEmpty)
        #expect(await model.seek(matchID, .by(30), context))
        #expect(await refused.value == false)
        #expect(await fake.recorder.writes.map(sent) == [Sent(by: 30), Sent(by: 30)])
        #expect(model.queued.isEmpty && model.pending.isEmpty && model.seeking.isEmpty)
    }

    @Test func familySeesTheirOwnTVs() async throws {
        let list = #"""
        {"recordings": [
          {"id": "f3", "title": "Planet Earth III", "channel": "UK: BBC Two HD", "tvChannel": "Replay 2",
           "started": "2026-10-06T20:25:00Z", "recorded": 365, "finished": false, "live": false,
           "state": "idle", "viewers": [], "others": 0},
          {"id": "f2", "title": "The News at Ten", "channel": "UK: ITV1 HD", "tvChannel": "Replay 3",
           "started": "2026-10-06T20:00:00Z", "recorded": 1865, "finished": false, "position": 600, "live": false,
           "state": "playing", "viewers": [], "others": 2},
          {"id": "f1", "title": "Match of the Day", "channel": "UK: BBC One HD", "tvChannel": "Replay 1",
           "started": "2026-10-06T19:29:00Z", "recorded": 3725, "finished": false, "position": 2480, "live": false,
           "state": "playing", "viewers": [{"user": "Viewer One", "device": "Living Room"}], "others": 1}
        ], "updated": "2026-10-06T20:31:05Z"}
        """#
        let fake = FakeGateway { method, path, _ in
            if method == "GET", path == "/v1/family/replay" { return .body(200, list) }
            if method == "POST", path == "/v1/family/replay/f1/seek" {
                return .body(409, #"{"error": {"code": "not_watching", "message": "none of your TVs is on it"}}"#)
            }
            return .empty(404)
        }
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, route: .family, now: { fixtureRead })
        await model.refresh(context)
        #expect(model.recordings.map(\.id) == ["f3", "f2", "f1"])
        let mine = try #require(model.displayed("f1"))
        #expect(mine.familyMode == .yours && mine.familyHint == "Your TV is 41:20 in." && mine.others == 1)
        #expect(model.displayed("f2")?.familyMode == .someoneElse)
        #expect(model.displayed("f3")?.familyHint == "To watch from the start, open Live TV on your TV and pick Replay 2.")

        #expect(await model.seek("f1", .by(-30), context) == false)
        #expect(model.outcome?.message == "Your TV isn't on Replay 1 right now.")
        #expect(context.prompts.isEmpty)
        let calls = await fake.recorder.requests.map { "\($0.httpMethod ?? "") \($0.gatewayPath)" }
        #expect(calls == ["GET /v1/family/replay", "POST /v1/family/replay/f1/seek", "GET /v1/family/replay"])
        #expect(sent(await fake.recorder.writes[0]) == Sent(by: -30))
    }

    @Test func opensOnARecentCopy() async {
        let cache = ResponseCache(directory: FileManager.default.temporaryDirectory.appending(path: "replay-tests-\(UUID().uuidString)"))
        defer { cache.clear() }
        // How old a copy is goes by this phone's clock, which can be off the
        // gateway's (here by an hour and a bit).
        let received = fixtureRead.addingTimeInterval(4000)
        await ReplayModel(cache: cache, now: { received }).refresh(FakeContext(gateway()))

        // A minute later: shown straight away, a minute on.
        let soon = ReplayModel(cache: cache, now: { received.addingTimeInterval(60) })
        soon.restore()
        #expect(soon.loaded && soon.recordings.count == 3 && soon.displayed(matchID)?.position == 2540)
        #expect(soon.updated == fixtureRead)
        // An hour later it's likely over: not shown.
        let late = ReplayModel(cache: cache, now: { received.addingTimeInterval(3600) })
        late.restore()
        #expect(late.recordings.isEmpty && !late.loaded)
        // A clock set back since: there's no telling how old it is.
        let back = ReplayModel(cache: cache, now: { received.addingTimeInterval(-3600) })
        back.restore()
        #expect(back.recordings.isEmpty && !back.loaded)
        // Paul's TV keeps its own copy.
        let family = ReplayModel(cache: cache, route: .family, now: { received })
        family.restore()
        #expect(family.recordings.isEmpty)
    }

    @Test func aCancelledReadLoadsNothing() async throws {
        let context = FakeContext(FakeGateway { _, _, _ in .slow(.fixture("replay")) })
        let model = ReplayModel(cache: .disabled)
        let read = Task { await model.refresh(context) }
        try await Task.sleep(for: .milliseconds(50))
        read.cancel()
        await read.value
        // Not "Nothing is recording": nothing was read.
        #expect(!model.loaded && model.recordings.isEmpty && model.error == nil && context.errors.isEmpty)
    }

    @Test func skipsGoHalfASecondApart() async throws {
        let stamps = Stamps()
        let fake = FakeGateway { method, path, _ in
            if method == "GET", path == "/v1/replay" { return .fixture("replay") }
            if method == "POST", path == "/v1/replay/\(matchID)/seek" {
                stamps.mark()
                return .body(200, landed(2510))
            }
            return .empty(404)
        }
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, now: { fixtureRead })
        await model.refresh(context)
        #expect(await model.seek(matchID, .by(30), context))
        // The next goes half a second after that one, showing where it lands
        // meanwhile, and taps while it waits go with it as one.
        let next = Task { await model.seek(matchID, .by(30), context) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.seeking.contains(matchID) && model.pending[matchID] == 2540)
        #expect(await model.seek(matchID, .by(30), context))
        #expect(model.displayed(matchID)?.position == 2570)
        #expect(await next.value)
        #expect(await fake.recorder.writes.map(sent) == [Sent(by: 30), Sent(to: 2570)])
        #expect(stamps.gaps.count == 1 && stamps.gaps.allSatisfy { $0 >= .milliseconds(450) })
        #expect(model.seeking.isEmpty && model.pending.isEmpty && model.queued.isEmpty)
    }

    @Test func aSkipTurnedAwayForComingTooSoonGoesAgain() async throws {
        let posts = Counter()
        let fake = FakeGateway { method, path, _ in
            if method == "GET", path == "/v1/replay" { return .fixture("replay") }
            if method == "POST", path == "/v1/replay/\(matchID)/seek" {
                switch posts.next() {
                case 1: return .slow(.body(200, landed(2510)))
                case 2: return .body(429, tooSoon)
                default: return .body(200, landed(2600))
                }
            }
            return .empty(404)
        }
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, now: { fixtureRead })
        await model.refresh(context)
        let first = Task { await model.seek(matchID, .by(30), context) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await model.seek(matchID, .by(30), context))
        #expect(await model.seek(matchID, .by(30), context))
        // The two taps go as one and are turned away: they and where they
        // land stay, with nothing said...
        try await waitForWrites(fake, 2)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.seeking.contains(matchID) && model.pending[matchID] == 2570 && model.outcome == nil)
        #expect(model.displayed(matchID)?.position == 2570)
        // ...and go again a second later, with a tap meanwhile.
        #expect(await model.seek(matchID, .by(30), context))
        #expect(await first.value)
        #expect(await fake.recorder.writes.map(sent) == [Sent(by: 30), Sent(to: 2570), Sent(to: 2600)])
        #expect(model.outcome == nil && model.pending.isEmpty && model.queued.isEmpty && model.seeking.isEmpty)
        #expect(model.displayed(matchID)?.position == 2600 && context.errors.isEmpty)
    }

    @Test func aSkipTurnedAwayTwiceIsSaidSo() async throws {
        let fake = gateway(seek: { .body(429, tooSoon) })
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, now: { fixtureRead })
        await model.refresh(context)
        #expect(await model.seek(matchID, .by(30), context) == false)
        // Once more a second later, then it gives up: back where it was, and why.
        #expect(await fake.recorder.writes.map(sent) == [Sent(by: 30), Sent(by: 30)])
        #expect(model.outcome?.message == "One moment; that's a lot of skipping at once.")
        #expect(model.pending.isEmpty && model.seeking.isEmpty && model.displayed(matchID)?.position == 2480)
    }

    @Test func aSkipFromCaughtUpPlaysOnAndIsReadAgain() async throws {
        let fake = gateway(seek: { .body(200, landed(3000, state: "waiting")) })
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, now: { fixtureRead })
        func reads() async -> Int { await fake.recorder.requests.filter { $0.httpMethod == "GET" }.count }
        await model.refresh(context)
        #expect(await model.seek(matchID, .to(3000), context))
        // The answer still says "waiting", from before the seek; with 725
        // seconds recorded ahead it plays on rather than stand still.
        let later = model.displayed(matchID, at: fixtureRead.addingTimeInterval(4))
        #expect(later?.position == 3004 && later?.state == .playing)
        // A moment later the list is read again, for the channel's own word.
        #expect(await reads() == 1)
        try await Task.sleep(for: .milliseconds(2000))
        #expect(await reads() == 2)

        // Two skips in a row: read again once, after the second.
        #expect(await model.seek(matchID, .by(-30), context))
        #expect(await model.seek(matchID, .by(-30), context))
        try await Task.sleep(for: .milliseconds(2000))
        #expect(await reads() == 3)
    }

    @Test(.timeLimit(.minutes(1)))
    func aNewerPollTakesOver() async throws {
        let fake = gateway()
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, pollEvery: .milliseconds(100))
        let first = Task { await model.poll(context) }
        try await Task.sleep(for: .milliseconds(50))
        let second = Task { await model.poll(context) }
        try await Task.sleep(for: .milliseconds(1000))
        // One read every 100 ms (about a dozen so far), not two (about twenty).
        let both = await fake.recorder.requests.count
        #expect(both >= 3 && both <= 16)

        // When the newer one's screen goes away, the first carries on.
        second.cancel()
        await second.value
        let before = await fake.recorder.requests.count
        try await Task.sleep(for: .milliseconds(500))
        #expect(await fake.recorder.requests.count > before)

        // And it stops when its own screen goes.
        first.cancel()
        await first.value
        let after = await fake.recorder.requests.count
        try await Task.sleep(for: .milliseconds(300))
        #expect(await fake.recorder.requests.count == after)
    }

    @Test(.timeLimit(.minutes(1)))
    func aTurnedDownTokenStopsPolling() async {
        let fake = FakeGateway { _, _, _ in .body(401, turnedDown) }
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, pollEvery: .milliseconds(20))
        // It asks once and stops by itself: 20 bad tokens in 10 minutes ban
        // the gateway's whole IP.
        await model.poll(context)
        #expect(await fake.recorder.requests.count == 1 && model.error?.isUnauthorized == true)
        #expect(context.errors.count == 1)
        // The screen coming back asks once more.
        await model.poll(context)
        #expect(await fake.recorder.requests.count == 2)
    }

    @Test(.timeLimit(.minutes(1)))
    func aTurnedDownTokenStopsEveryPoll() async throws {
        let reads = Counter()
        let fake = FakeGateway { _, _, _ in reads.next() <= 2 ? .fixture("replay") : .body(401, turnedDown) }
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, pollEvery: .milliseconds(200))
        let first = Task { await model.poll(context) }
        try await Task.sleep(for: .milliseconds(50))
        let second = Task { await model.poll(context) }
        // The newer one stops on its 401, then the older one without asking again.
        await second.value
        await first.value
        #expect(await fake.recorder.requests.count == 3)
    }

    @Test func pollsSlowlyWithoutReplays() async throws {
        let fake = FakeGateway { _, _, _ in .body(404, #"{"error": {"code": "not_found", "message": "no such route"}}"#) }
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, pollEvery: .milliseconds(100))
        let polling = Task { await model.poll(context) }
        // The next read is a minute on (here 1.2 seconds).
        try await Task.sleep(for: .milliseconds(700))
        polling.cancel()
        await polling.value
        #expect(model.unavailable)
        #expect(await fake.recorder.requests.count == 1)
    }

    @Test func pollsLessOftenWhileReadsFail() async throws {
        let reads = Counter()
        let fake = FakeGateway { _, _, _ in
            reads.next() == 1
                ? .fixture("replay")
                : .body(503, #"{"error": {"code": "upstream_down", "message": "the playout service isn't answering"}}"#)
        }
        let context = FakeContext(fake)
        let model = ReplayModel(cache: .disabled, pollEvery: .milliseconds(50))
        let polling = Task { await model.poll(context) }
        try await Task.sleep(for: .milliseconds(1000))
        polling.cancel()
        await polling.value
        // Every 50 ms would be 20 reads; failing, they go 50, 100, 200, then 300 ms apart.
        let count = await fake.recorder.requests.count
        #expect(count >= 4 && count <= 9, "\(count) reads")
        #expect(model.error != nil && model.recordings.count == 3)
    }
}
