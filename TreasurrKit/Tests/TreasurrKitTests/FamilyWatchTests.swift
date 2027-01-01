import Foundation
import Testing
@testable import TreasurrKit

// Live TV in Paul's TV. Channels and programmes are invented.

@Suite("Family: watching Live TV")
@MainActor
struct FamilyWatchTests {
    nonisolated static let board = """
        {"channels":[
          {"id":"c1","name":"Newsreel","number":"1","logo":"/v1/img/jellyfin/Items/c1/Images/Primary","now":{"title":"Headlines","start":"2026-12-05T18:00:00Z","end":"2026-12-05T19:00:00Z"},"next":{"title":"Weather","start":"2026-12-05T19:00:00Z","end":"2026-12-05T19:30:00Z"}},
          {"id":"c2","name":"Goal TV"}]BUSY}
        """

    nonisolated static func board(_ busy: String = "") -> FakeGateway.Reply {
        .body(200, board.replacingOccurrences(of: "BUSY", with: busy))
    }

    nonisolated static func started(_ n: Int, channel: String = "c1", ends: String = "2030-01-01T00:00:00Z") -> FakeGateway.Reply {
        .body(201, #"{"url":"https://example.com/treasurr/v1/livetv/watch/\#(n)/index.m3u8","channelId":"\#(channel)","ends":"\#(ends)"}"#)
    }

    private func model(now: @escaping @Sendable () -> Date = { Date() }) -> FamilyWatchModel {
        FamilyWatchModel(cache: .disabled, pollEvery: .milliseconds(20), recoverAfter: .zero, now: now)
    }

    @Test func listsChannels() async throws {
        let context = FakeContext(FakeGateway { _, _, _ in Self.board() })
        let model = model()
        await model.refresh(context)
        #expect(model.channels.map(\.name) == ["Newsreel", "Goal TV"])
        #expect(model.busyMessage == nil)
        #expect(model.canWatch(model.channels[1]))
        let news = model.channels[0]
        let date = try #require(news.now?.start)
        #expect(news.onNow(date)?.title == "Headlines")
        #expect(news.upNext(date)?.title == "Weather")
        // The list is a little old, and the next programme has begun.
        let later = date.addingTimeInterval(3700)
        #expect(news.onNow(later)?.title == "Weather")
        #expect(news.upNext(later) == nil)
    }

    @Test func saysWhenSomeoneElseWatches() async {
        let calls = Counter()
        let context = FakeContext(FakeGateway { _, path, _ in
            if path.hasSuffix("games") { return .body(200, #"{"games":[]}"#) }
            return switch calls.next() {
            case 1: Self.board(#","busy":{"reason":"watching","channels":["c2"]}"#)
            case 2: Self.board(#","busy":{"reason":"recording","channels":["c1"]}"#)
            case 3: Self.board(#","busy":{"reason":"testing","channels":[]}"#)
            case 4: Self.board(#","busy":{"reason":"something new"}"#)
            default: Self.board()
            }
        })
        let model = model()
        await model.refresh(context)
        #expect(model.busyMessage == "Someone else is watching, so other channels can't play right now. You can join Goal TV.")
        #expect(!model.canWatch(model.channels[0]))
        #expect(model.canWatch(model.channels[1]))
        #expect(model.isOn(model.channels[1]))
        await model.refresh(context)
        #expect(model.busyMessage?.hasPrefix("Something is being recorded") == true)
        await model.refresh(context)
        #expect(model.busyMessage?.hasPrefix("Paul is testing") == true)
        await model.refresh(context)
        #expect(model.busyMessage == "Someone else is watching, so other channels can't play right now.")
        // It opens up by itself.
        let poll = Task { await model.poll(context) }
        while model.busy != nil { await Task.yield() }
        poll.cancel()
        #expect(model.canWatch(model.channels[0]))
    }

    @Test func takesTurns() async throws {
        let calls = Counter()
        let context = FakeContext(FakeGateway { method, path, _ in
            switch (method, path) {
            case ("POST", "/v1/family/livetv/turn"):
                calls.next() == 1
                    ? .body(409, #"{"error":{"code":"reserved","message":"x"}}"#)
                    : .body(201, #"{"channelId":"c1","at":"2026-12-05T23:20:00Z"}"#)
            case ("DELETE", _): .empty(204)
            default: Self.board(#","busy":{"reason":"watching","channels":["c2"],"since":"2026-12-05T19:00:00Z","opens":"2026-12-05T23:00:00Z"}"#)
            }
        })
        let clock = SetClock(try Date("2026-12-05T20:25:00Z", strategy: .iso8601))
        let model = model(now: { clock.date })
        await model.refresh(context)
        #expect(model.busyFor == "1 h 25 min")
        #expect(model.opensAt != nil)
        #expect(!model.canAsk)
        clock.date += 3 * 3600
        await model.refresh(context)
        #expect(model.opensAt == nil)
        #expect(model.canAsk)
        #expect(model.askable.map(\.id) == ["c1"])
        #expect(await !model.ask(for: model.channels[0], context))
        #expect(model.outcome?.message == "Someone has Live TV reserved, or asked for it first.")
        clock.date = try Date("2026-12-05T23:15:00Z", strategy: .iso8601)
        #expect(await model.ask(for: model.channels[0], context))
        #expect(!model.canAsk)
        #expect(model.turnMessage?.hasPrefix("Live TV is yours at") == true)
        await model.dontAsk(context)
        #expect(model.turn == nil && model.turnMessage == nil)
        // Once its time has come.
        #expect(await model.ask(for: model.channels[0], context))
        clock.date += 600
        #expect(await model.ask(for: model.channels[0], context))
        #expect(model.turnMessage == "It's your turn. Pick a channel.")
    }

    @Test func listsGamesByLeague() async throws {
        let asked = Counter()
        let context = FakeContext(FakeGateway { _, path, _ in
            guard path == "/v1/family/livetv/games" else { return Self.board() }
            return asked.next() > 1 ? .empty(503) : .body(200, #"""
                {"games":[
                  {"channelId":"c2","sport":"soccer","league":"Premier League","title":"Premier League","teams":["Northport","Eastvale"],"start":"2026-12-05T18:00:00Z","end":"2026-12-05T20:00:00Z"},
                  {"channelId":"c1","sport":"basketball","league":"College Basketball","title":"College Basketball","venue":"Harbor Arena","start":"2026-12-05T19:00:00Z","end":"2026-12-05T21:00:00Z"},
                  {"channelId":"c2","sport":"soccer","league":"Premier League","title":"Premier League","start":"2026-12-05T21:00:00Z","end":"2026-12-05T23:00:00Z"},
                  {"channelId":"gone","sport":"hockey","league":"NHL","title":"NHL Hockey","start":"2026-12-05T21:00:00Z","end":"2026-12-05T23:00:00Z"}]}
                """#)
        })
        let clock = SetClock(try Date("2026-12-05T18:30:00Z", strategy: .iso8601))
        let model = model(now: { clock.date })
        await model.refresh(context)
        await model.refresh(context)
        #expect(asked.next() == 2)  // once for both
        #expect(model.leagues().map(\.name) == ["Premier League", "College Basketball"])
        #expect(model.sports == ["soccer", "basketball"])
        #expect(model.leagues("soccer").first?.games.map(\.name) == ["Northport vs Eastvale", "Premier League"])
        let game = try #require(model.leagues().first?.games.first)
        #expect(model.isLive(game))
        #expect(model.channel(of: game)?.name == "Goal TV")
        // The next answer fails: what's known stays, without what is over.
        clock.date += 2 * 3600
        await model.refresh(context)
        #expect(model.leagues("soccer").first?.games.count == 1)
    }

    @Test func saysWhyThereIsNoTurn() async {
        let context = FakeContext(FakeGateway { _, _, _ in
            Self.board(#","busy":{"reason":"watching","channels":["c2"],"since":"2026-12-05T19:00:00Z","blocked":"recording"}"#)
        })
        let model = model()
        await model.refresh(context)
        #expect(!model.canAsk)
        #expect(model.turnMessage?.hasPrefix("Something is being recorded") == true)
    }

    @Test func tellsWhenItsFree() async {
        let gateway = FakeGateway { method, path, _ in
            method == "GET" ? Self.board(#","busy":{"reason":"watching","channels":["c2"]},"waiting":false"#) : .empty(204)
        }
        let context = FakeContext(gateway)
        let model = model()
        #expect(model.waiting == nil)
        await model.refresh(context)
        #expect(model.waiting == false)
        await model.tellMe(.refused, context)
        #expect(model.outcome?.succeeded == false)
        #expect(await gateway.recorder.writes.isEmpty)
        await model.tellMe(.token("ab"), context)
        #expect(model.waiting == true)
        #expect(await gateway.recorder.writes.first?.bodyText == #"{"token":"ab"}"#)
        await model.dontTellMe(context)
        #expect(model.waiting == false)
        #expect(await gateway.recorder.writes.count == 3)
    }

    @Test func serverWithoutIt() async {
        let model = model()
        await model.refresh(FakeContext(FakeGateway { _, _, _ in .body(404, #"{"error":{"code":"not_found","message":""}}"#) }))
        #expect(model.unavailable)
        #expect(model.error == nil)
    }

    @Test func playsSwitchesAndStops() async throws {
        let calls = Counter()
        let gateway = FakeGateway { method, _, _ in
            switch method {
            case "POST": Self.started(calls.next())
            case "DELETE": .slow(.empty(204))
            default: Self.board()
            }
        }
        let context = FakeContext(gateway)
        let model = model()
        await model.refresh(context)
        await model.watch(model.channels[0], context)
        guard case .playing(let first) = model.phase else { Issue.record("\(model.phase)"); return }
        #expect(first.url.absoluteString.hasSuffix("/1/index.m3u8"))
        await model.watch(model.channels[1], context)
        #expect(model.watching?.id == "c2")
        // The old player's last words don't touch the new channel.
        await model.lost(first, context)
        guard case .playing = model.phase else { Issue.record("\(model.phase)"); return }
        // Closed and opened again at once: the stop goes first.
        model.stop(context)
        #expect(model.watching == nil)
        #expect(model.phase == .idle)
        await model.watch(Self.channel, context)
        #expect(await gateway.recorder.writes.map { $0.httpMethod ?? "" } == ["POST", "POST", "DELETE", "POST"])
        #expect(await gateway.recorder.writes[1].bodyText == #"{"channelId":"c2"}"#)
    }

    nonisolated static let channel = LiveChannel(id: "c1", name: "Newsreel")

    @Test func closedBeforeItStarts() async {
        let gateway = FakeGateway { method, _, _ in method == "POST" ? .slow(Self.started(1)) : .empty(204) }
        let context = FakeContext(gateway)
        let model = model()
        let start = Task { await model.watch(Self.channel, context) }
        while await gateway.recorder.requests.isEmpty { await Task.yield() }
        model.stop(context)
        await start.value
        #expect(model.phase == .idle)
        #expect(model.watching == nil)
    }

    @Test func fetchesALostPictureAFewTimes() async {
        let calls = Counter()
        let context = FakeContext(FakeGateway { _, _, _ in Self.started(calls.next()) })
        let model = model()
        await model.watch(Self.channel, context)
        for _ in 0..<FamilyWatchModel.maxRecoveries {
            guard case .playing(let stream) = model.phase else { Issue.record("\(model.phase)"); return }
            await model.lost(stream, context)
        }
        guard case .playing(let stream) = model.phase else { Issue.record("\(model.phase)"); return }
        await model.lost(stream, context)
        #expect(model.phase == .failed("Newsreel keeps stopping. Try again in a minute, or try another channel."))
        await model.again(context)
        guard case .playing = model.phase else { Issue.record("\(model.phase)"); return }
    }

    @Test func aSteadyPictureStartsTheCountAgain() async throws {
        let calls = Counter()
        let clock = Counter()
        let context = FakeContext(FakeGateway { _, _, _ in Self.started(calls.next()) })
        // Every look at the clock is 200 s later: each picture held for a while.
        let model = model(now: { Date(timeIntervalSince1970: 1_790_000_000 + Double(clock.next()) * 200) })
        await model.watch(Self.channel, context)
        for _ in 0..<6 {
            await model.lost(try #require(model.stream), context)
        }
        #expect(model.stream != nil)
    }

    @Test func aRefusedSwitchKeepsTheChannel() async throws {
        let posts = Counter()
        let context = FakeContext(FakeGateway { method, _, _ in
            guard method == "POST" else { return Self.board(#","busy":{"reason":"watching","channels":["c1"]}"#) }
            return posts.next() == 1 ? Self.started(1) : .body(409, #"{"error":{"code":"in_use","message":""}}"#)
        })
        let model = model()
        await model.watch(Self.channel, context)
        let stream = try #require(model.stream)
        await model.watch(LiveChannel(id: "c2", name: "Goal TV"), context)
        #expect(model.watching?.id == "c1")
        #expect(model.stream == stream)
        #expect(model.refusal == "Someone else is watching, so you can't watch this right now.")
        model.stop(context)
        #expect(model.refusal == nil)
    }

    @Test func endsAfterHours() async {
        let context = FakeContext(FakeGateway { _, _, _ in Self.started(1, ends: "2026-01-01T00:00:00Z") })
        let model = model()
        await model.watch(Self.channel, context)
        guard case .playing(let stream) = model.phase else { Issue.record("\(model.phase)"); return }
        await model.lost(stream, context)
        #expect(model.phase == .ended)
    }

    @Test func waitsToBeAskedWhilePaused() async throws {
        let calls = Counter()
        let context = FakeContext(FakeGateway { _, _, _ in Self.started(calls.next()) })
        let model = model()
        await model.watch(Self.channel, context)
        await model.lost(try #require(model.stream), paused: true, context)
        #expect(model.phase == .ended)
        await model.again(context)
        #expect(model.stream != nil)
    }

    @Test(arguments: [
        (409, "in_use", "Someone else is watching, so you can't watch this right now."),
        (502, "upstream_error", "Newsreel didn't start. Try again, or try another channel."),
        (404, "not_found", "Newsreel isn't there any more."),
        (503, "upstream_down", "Paul's TV isn't answering right now. Try again in a minute."),
    ])
    func refusals(status: Int, code: String, message: String) async {
        let context = FakeContext(FakeGateway { method, _, _ in
            method == "POST" ? .body(status, #"{"error":{"code":"\#(code)","message":"x"}}"#) : Self.board()
        })
        let model = model()
        await model.watch(Self.channel, context)
        #expect(model.phase == .failed(message))
        #expect(model.watching != nil)
    }
}

/// A time that a test moves.
private final class SetClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ date: Date) { value = date }

    var date: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
