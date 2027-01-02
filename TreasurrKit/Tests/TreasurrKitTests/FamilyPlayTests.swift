import Foundation
import Testing
@testable import TreasurrKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private func episode(_ season: Int, _ n: Int, at: Int = 0, seconds: Int = 2400) -> String {
    """
    {"itemId":"e\(season)\(n)","kind":"tv","tmdbId":8,"title":"Harbor Lights","poster":"/v1/img/x","season":\(season),"episode":\(n),"name":"Part \(n)","seconds":\(seconds),"at":\(at)}
    """
}

private func video(_ json: String) -> FamilyVideo {
    try! JSONDecoder.gateway().decode(FamilyVideo.self, from: Data(json.utf8))
}

/// What the server answers to a start, going by what was asked.
private func started(_ n: Int, _ body: [String: Any]) -> String {
    let item = body["itemId"] as! String
    let sound = body["sound"] as? Int ?? 1, drawn = body["subtitles"] as? Int
    let next = item == "e13" ? "" : #","next":"# + episode(1, 3)
    return """
    {"id":"s\(n)","url":"https://example.com/treasurr/v1/play/s\(n)/index.m3u8",
     "video":\(episode(1, item == "e13" ? 3 : 2, at: body["at"] as? Int ?? 0)),
     "sound":[{"id":1,"name":"English","on":\(sound == 1)},{"id":2,"name":"Spanish","on":\(sound == 2)}],
     "subtitles":[{"id":3,"name":"English"},{"id":4,"name":"Georgian","picture":true,"on":\(drawn == 4)},{"id":5,"name":"French","waits":true}],
     "skips":[{"kind":"recap","from":0,"to":30},{"kind":"intro","from":30,"to":90},{"kind":"new","from":100,"to":200},{"kind":"credits","from":2300,"to":2400}]\(next)}
    """
}

/// Counts starts, and can lose them.
private final class Server: @unchecked Sendable {
    private let lock = NSLock()
    private var starts: [[String: Any]] = []
    private var gone = false
    private var refusal: (Int, String)?
    private var noDrawing = false
    private var inside: String?
    private var wanted: [Bool] = []
    func subtitles(_ now: String) { lock.withLock { inside = now } }
    var wants: [Bool] { lock.withLock { wanted } }
    func stopDrawing() { lock.withLock { noDrawing = true } }

    var asked: [[String: Any]] { lock.withLock { starts } }
    func lose(_ lost: Bool) { lock.withLock { gone = lost } }
    func refuse(_ status: Int, _ code: String) { lock.withLock { refusal = (status, code) } }

    var gateway: APIClient {
        APIClient(baseURL: FakeGateway.base, token: "t") { [self] request in
            var status = 204, text = ""
            lock.withLock {
                switch request.httpMethod {
                case "POST":
                    if let (code, name) = refusal {
                        status = code
                        text = #"{"error":{"code":"\#(name)","message":"no"}}"#
                        return
                    }
                    let body = try! JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
                    if noDrawing, body["subtitles"] != nil {
                        status = 409
                        text = #"{"error":{"code":"busy","message":"no"}}"#
                        return
                    }
                    starts.append(body)
                    status = 201
                    text = started(starts.count, body)
                case "PUT":
                    let body = try! JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
                    wanted.append(body["subtitles"] as? Bool ?? false)
                    if let inside {
                        status = 200
                        text = #"{"subtitles":"\#(inside)"}"#
                    }
                    if gone {
                        status = 404
                        text = #"{"error":{"code":"not_found","message":"over"}}"#
                    }
                default:
                    ended.append(request.url!.query()!)
                }
            }
            return (Data(text.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private var ended: [String] = []
    var stops: [String] { lock.withLock { ended } }
}

@MainActor
private final class Context: GatewayContext {
    let client: APIClient?
    init(_ server: Server) { client = server.gateway }
    func note(_ error: any Error) {}
    func noteSuccess() {}
    func confirmWrite(_ reason: String) async -> Bool { true }
}

@MainActor
struct FamilyPlayTests {
    private func settle(_ done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func words() {
        let new = video(episode(1, 2)), half = video(episode(1, 2, at: 1200)), over = video(episode(1, 2, at: 2395))
        #expect(new.watchLabel == "Watch S1, episode 2")
        #expect(half.watchLabel == "Keep watching S1, episode 2")
        #expect(half.length == "20 min left" && half.progress == 0.5)
        #expect(new.length == "40 min" && new.progress == nil && !over.started)
        #expect(new.place == "Season 1, episode 2")
        #expect(video(episode(0, 2)).place == "Special 2")
        let film = video(#"{"itemId":"f","kind":"movie","tmdbId":7,"title":"Comet","poster":"","seconds":7260,"at":0}"#)
        #expect(film.watchLabel == "Watch" && film.place == nil && film.length == "2 h 1 min")
    }

    @Test func playsAndCloses() async {
        let server = Server(), model = FamilyPlayModel(recoverAfter: .zero)
        let context = Context(server)
        await model.play(video(episode(1, 2, at: 600)), context)
        #expect(server.asked[0]["at"] as? Int == 600)
        #expect(model.stream?.id == "s1" && model.next?.itemId == "e13")
        #expect(model.sound.first(where: \.on)?.name == "English" && model.subtitle == nil)
        await model.report(model.stream!, at: 700, paused: false, context)
        model.close(at: 710, context)
        #expect(model.video == nil && model.phase == .idle)
        await settle { model.stopped == 1 }
        #expect(server.stops.count == 1 && server.stops[0].contains("id=s1") && server.stops[0].contains("at=710"))
    }

    @Test func fromTheStart() async {
        let server = Server(), model = FamilyPlayModel()
        await model.play(video(episode(1, 2, at: 600)), fromStart: true, Context(server))
        #expect(server.asked[0]["at"] as? Int == 0)
    }

    /// Sound needs a new stream at the same place; text subtitles don't; those in the picture do.
    @Test func choices() async {
        let server = Server(), model = FamilyPlayModel()
        let context = Context(server)
        await model.play(video(episode(1, 2)), context)
        await model.choose(subtitle: model.subtitles[0], at: 50, context)
        #expect(server.asked.count == 1 && model.subtitle?.name == "English")
        await model.choose(sound: model.sound[1], at: 60, context)
        #expect(server.asked[1]["sound"] as? Int == 2 && server.asked[1]["at"] as? Int == 60)
        #expect(model.subtitle?.name == "English")
        await model.choose(subtitle: model.subtitles[1], at: 70, context)
        #expect(server.asked[2]["subtitles"] as? Int == 4 && server.asked[2]["sound"] as? Int == 2 && model.subtitle?.name == "Georgian")
        // The next episode gets the same, as soon as its tracks are known.
        await model.playNext(context)
        #expect(server.asked.count == 5)
        #expect(server.asked[3]["itemId"] as? String == "e13" && server.asked[3]["at"] as? Int == 0)
        #expect(server.asked[4]["sound"] as? Int == 2 && server.asked[4]["subtitles"] as? Int == 4)
        #expect(model.next == nil && model.subtitle?.name == "Georgian")
        await model.choose(subtitle: nil, at: 5, context)
        #expect(server.asked.count == 6 && server.asked[5]["subtitles"] == nil && model.subtitle == nil)
    }

    @Test func comesBack() async {
        let server = Server(), model = FamilyPlayModel(recoverAfter: .zero)
        let context = Context(server)
        await model.play(video(episode(1, 2)), context)
        server.lose(true)
        // A long pause: nothing until they play on.
        await model.report(model.stream!, at: 100, paused: true, context)
        #expect(server.asked.count == 1)
        await model.report(model.stream!, at: 100, paused: false, context)
        #expect(server.asked.count == 2 && server.asked[1]["at"] as? Int == 100 && model.stream?.id == "s2")
        server.lose(false)
        for _ in 0..<3 { if let stream = model.stream { await model.lost(stream, at: 101, context) } }
        #expect(server.asked.count == 4 && model.stream == nil)
        if case .failed = model.phase {} else { Issue.record("still trying") }
        await model.again(context)
        #expect(model.stream != nil && server.asked.last?["at"] as? Int == 101)
    }

    @Test func refused() async {
        let server = Server(), model = FamilyPlayModel()
        server.refuse(409, "busy")
        await model.play(video(episode(1, 2)), Context(server))
        #expect(model.phase == .failed(FamilyPlayModel.message(.server(status: 409, code: "busy", message: ""))))
        #expect(model.video != nil)
    }

    /// Without those subtitles, rather than not at all.
    @Test func subtitlesThatCantBeDrawn() async {
        let server = Server(), model = FamilyPlayModel()
        let context = Context(server)
        await model.play(video(episode(1, 2)), context)
        await model.choose(subtitle: model.subtitles[1], at: 70, context)
        server.stopDrawing()
        await model.playNext(context)
        #expect(model.stream?.video.itemId == "e13" && model.subtitle == nil && model.note != nil)
        await model.choose(subtitle: model.subtitles[1], at: 80, context)
        #expect(model.stream?.video.at == 80 && model.subtitle == nil && model.note != nil)
    }

    /// Closed while another stream is being fetched: the old one still ends.
    /// Those inside the film come minutes later, and the player shows them then.
    @Test func subtitlesThatWait() async {
        let server = Server(), context = Context(server), model = FamilyPlayModel(recoverAfter: .zero)
        await model.play(video(episode(1, 2)), context)
        let stream = model.stream!
        server.subtitles("no")
        await model.report(stream, at: 10, paused: false, context)
        await model.choose(subtitle: model.subtitles[2], at: 20, context)
        #expect(server.asked.count == 1 && model.subtitle?.name == "French" && model.subtitlesComing && model.shownSubtitle == nil)
        server.subtitles("coming")
        await model.report(stream, at: 30, paused: false, context)
        #expect(model.subtitlesComing && server.wants == [false, true])
        server.subtitles("ready")
        await model.report(stream, at: 40, paused: false, context)
        #expect(!model.subtitlesComing && model.shownSubtitle?.name == "French")
        // The next episode's are still inside.
        server.subtitles("failed")
        await model.playNext(context)
        #expect(model.subtitle?.name == "French" && model.subtitlesComing)
        await model.report(model.stream!, at: 5, paused: false, context)
        #expect(model.subtitle == nil && !model.subtitlesComing && model.note != nil)
    }

    @Test func skips() async {
        let server = Server(), context = Context(server), model = FamilyPlayModel(recoverAfter: .zero)
        await model.play(video(episode(1, 2)), context)
        let stream = model.stream!
        #expect(stream.offer(at: 5) == .to(30, "Skip recap") && stream.offer(at: 28) == nil)
        #expect(stream.offer(at: 30.5)?.label == "Skip intro" && stream.offer(at: 95) == nil && stream.offer(at: 150) == nil)
        #expect(stream.offer(at: 2310) == .next)
        // The last episode: nothing to go to.
        await model.report(stream, at: 2301, paused: false, context)
        await model.playNext(seen: true, context)
        #expect(model.stream?.offer(at: 2310) == nil)
        await settle { !server.stops.isEmpty }
        #expect(server.stops.first?.contains("at=2400") == true)
    }

    @Test func closedInBetween() async {
        let server = Server(), model = FamilyPlayModel(recoverAfter: .seconds(60))
        let context = Context(server)
        await model.play(video(episode(1, 2)), context)
        let stream = model.stream!
        let lost = Task { await model.lost(stream, at: 90, context) }
        await settle { model.phase == .recovering }
        model.close(context)
        await settle { model.stopped == 1 }
        #expect(server.stops.count == 1 && server.stops[0].contains("at=90"))
        lost.cancel()
    }

    @Test func toTheEnd() async {
        let server = Server(), model = FamilyPlayModel()
        let context = Context(server)
        await model.play(video(episode(1, 2)), context)
        model.finished(model.stream!, context)
        #expect(model.phase == .finished && model.next != nil && model.goesOn)
        await settle { model.stopped == 1 }
        #expect(server.stops[0].contains("at=2400"))
        await model.playNext(byItself: true, context)
        #expect(model.video?.itemId == "e13" && model.stream != nil)
    }

    @Test func listsAndPages() async {
        let gateway = FakeGateway { _, path, query in
            switch path {
            case "/v1/family/continue": .body(200, #"{"videos":[\#(episode(1, 2, at: 600))]}"#)
            case "/v1/family/titles/tv/8/play": .body(200, episode(1, 2))
            case "/v1/family/titles/tv/8/episodes": .body(200, #"{"episodes":[\#(episode(Int(query["season"]!)!, 1))]}"#)
            default: .empty(404)
            }
        }
        let context = FakeContext(gateway)
        let cache = ResponseCache(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let list = FamilyContinueModel(cache: cache)
        await list.refresh(context)
        #expect(list.videos.map(\.itemId) == ["e12"])
        let again = FamilyContinueModel(cache: cache)
        again.restore()
        #expect(again.videos == list.videos)

        let page = FamilyToWatchModel(), show = list.videos[0].asTitle
        await page.load(show, context)
        #expect(page.video?.itemId == "e12")
        await page.toggle(season: 2, show, context)
        #expect(page.open == 2 && page.episodes[2]?.first?.season == 2)
        await page.toggle(season: 2, show, context)
        #expect(page.open == nil)
    }
}
