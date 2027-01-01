import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import TreasurrKit

@Suite("Live TV lineup")
@MainActor
struct LiveTVTests {
    static let rule = #"""
    {"id": "aaaaaaaaaaaa", "pattern": "^US: FOX 99 \\(WXXX\\) SPRINGFIELD ᴴᴰ$", "section": "Sports", "checked": true,
     "matches": [{"streamId": "301", "name": "US: FOX 99 (WXXX) SPRINGFIELD ᴴᴰ", "group": "US| LOCALS"}], "count": 1}
    """#

    static func gateway(applyStates: Counter = Counter(), extra: (@Sendable (String, String) -> FakeGateway.Reply?)? = nil) -> FakeGateway {
        let rule = Self.rule
        return FakeGateway { method, path, _ in
            if let reply = extra?(method, path) { return reply }
            switch (method, path) {
            case ("GET", "/v1/livetv/lineup"): return .fixture("livetv-lineup")
            case ("POST", "/v1/livetv/rules"): return .body(201, rule)
            case ("PATCH", "/v1/livetv/rules/02548d06b03b"): return .body(200, rule)
            case ("DELETE", "/v1/livetv/rules/5615a754512d"): return .empty(204)
            case ("POST", "/v1/livetv/apply"):
                return .body(202, #"{"enabled": true, "state": "building", "started": "2026-10-06T12:00:00Z"}"#)
            case ("GET", "/v1/livetv/apply"):
                return applyStates.next() < 2
                    ? .body(200, #"{"enabled": true, "state": "refreshing", "progress": 40.5}"#)
                    : .body(200, #"{"enabled": true, "state": "done", "message": "Jellyfin has the new channels (16).", "channels": 16}"#)
            case ("POST", "/v1/livetv/preview"):
                return .body(201, #"{"url": "https://example.com/treasurr/v1/livetv/preview/0123456789abcdef0123456789abcdef/index.m3u8", "streamId": "301", "started": "2026-10-06T12:00:00.123456789Z", "expires": "2026-10-06T12:03:00Z"}"#)
            case ("DELETE", "/v1/livetv/preview"): return .empty(204)
            default: return .empty(404)
            }
        }
    }

    static func body(_ request: URLRequest) -> [String: AnyHashable] {
        guard let data = request.httpBody, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object.compactMapValues { $0 as? AnyHashable }
    }

    @Test func lineupReadsTheGatewaysShape() async {
        let context = FakeContext(Self.gateway())
        let model = LiveTVModel(cache: .disabled)
        await model.refresh(context)
        #expect(model.loaded && !model.unavailable && model.error == nil)
        let lineup = model.lineup
        #expect(lineup?.channels.map(\.name) == ["US: CNN", "US: ESPN"])
        #expect(lineup?.catalog == true && lineup?.built != nil && lineup?.edited != nil)
        #expect(model.pending.changed && model.pending.adds.map(\.streamId) == ["202"] && model.pending.removes.isEmpty)
        #expect(model.canApply && model.canPreview && !model.applyRunning)

        // The renamed channel is to fix, with its likely replacement.
        #expect(model.broken.map(\.id) == ["02548d06b03b"])
        let fox = model.broken[0]
        #expect(fox.title == "US: FOX 99 WXXX SPRINGHD" && fox.previewChannel == nil)
        #expect(fox.suggestions.map(\.id) == ["301"])

        // The rest by section, in file order.
        #expect(model.sections.map(\.name) == ["News", "Sports"])
        #expect(model.sections[1].rules.map(\.title) == ["US: ESPN", "US: ESPN 2"])
        #expect(model.sections[0].rules[0].epg == "465073")
        #expect(model.sectionNames == ["News", "Sports", "Added in Treasurr"])

        #expect(model.onJellyfin("101") && !model.onJellyfin("202"))
        #expect(model.inLineup("202") && !model.inLineup("301"))
    }

    @Test func olderGatewayHidesTheTab() async {
        let context = FakeContext(FakeGateway { _, _, _ in .empty(404) })
        let model = LiveTVModel(cache: .disabled)
        await model.refresh(context)
        #expect(model.unavailable && model.error == nil && model.loaded)
    }

    @Test func addingAChannel() async {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = LiveTVModel(cache: .disabled)
        await model.refresh(context)

        // Face ID cancelled: nothing is sent.
        context.allowWrites = false
        #expect(await model.add(streamId: "301", name: "US: FOX 99", guide: "", section: "Sports", context) == nil)
        #expect(await fake.recorder.writes.isEmpty)

        // A guide id that isn't one never leaves the phone.
        context.allowWrites = true
        #expect(await model.add(streamId: "301", name: "US: FOX 99", guide: "us-465", section: nil, context) == nil)
        #expect(model.outcome?.succeeded == false)
        #expect(await fake.recorder.writes.isEmpty)

        #expect(await model.add(streamId: "301", name: "US: FOX 99", guide: " GB:9265 ", section: "Sports", context)?.id == "aaaaaaaaaaaa")
        #expect(context.prompts.last == "Add US: FOX 99 to Live TV")
        let writes = await fake.recorder.writes
        #expect(writes.map(\.gatewayPath) == ["/v1/livetv/rules"])
        #expect(Self.body(writes[0]) == ["streamId": "301", "epg": "gb:9265", "section": "Sports"])
        #expect(model.outcome?.message == "Added US: FOX 99. Apply to put it on Jellyfin.")

        // No guide id and no section: neither is sent.
        await model.add(streamId: "302", name: "X", guide: "", section: nil, context)
        #expect(Self.body(await fake.recorder.writes[1]) == ["streamId": "302"])
    }

    @Test func refusalsUseTheGatewaysWords() async {
        let fake = Self.gateway(extra: { method, path in
            method == "POST" && path == "/v1/livetv/rules"
                ? .body(409, #"{"error": {"code": "exists", "message": "a rule for that channel is already there"}}"#) : nil
        })
        let context = FakeContext(fake)
        let model = LiveTVModel(cache: .disabled)
        await model.refresh(context)
        #expect(await model.add(streamId: "201", name: "US: ESPN", guide: "", section: nil, context) == nil)
        #expect(model.outcome?.message == "A rule for that channel is already there." && model.outcome?.succeeded == false)
        #expect(LiveTVModel.message(.server(status: 503, code: "upstream_down", message: "")) == "That app isn't answering right now.")
        #expect(LiveTVModel.message(.server(status: 401, code: "unauthorized", message: "missing token")) == "This phone isn't paired anymore.")
    }

    @Test func fixingRemovingAndTheGuide() async {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = LiveTVModel(cache: .disabled)
        await model.refresh(context)
        let fox = model.broken[0]
        #expect(await model.replace(fox, with: fox.suggestions[0], context)?.matches.first?.streamId == "301")
        #expect(context.prompts.last == "Change US: FOX 99 WXXX SPRINGHD to US: FOX 99 (WXXX) SPRINGFIELD ᴴᴰ")

        let cnn = model.sections[0].rules[0]
        #expect(await model.setGuide(cnn, "465073", context) == cnn)  // unchanged: nothing sent
        let espn = model.sections[1].rules[0]
        #expect(await model.remove(espn, context))
        #expect(context.prompts.last == "Remove US: ESPN from Live TV")

        let writes = await fake.recorder.writes
        #expect(writes.map { "\($0.httpMethod!) \($0.gatewayPath)" } == [
            "PATCH /v1/livetv/rules/02548d06b03b", "DELETE /v1/livetv/rules/5615a754512d",
        ])
        #expect(Self.body(writes[0]) == ["streamId": "301"])

        // Clearing a guide id sends an empty one; a rule the box changed meanwhile reloads.
        await model.setGuide(cnn, " ", context)
        let clear = await fake.recorder.writes.last!
        #expect(clear.gatewayPath == "/v1/livetv/rules/3152bd1d5c7a" && Self.body(clear) == ["epg": ""])
        #expect(model.outcome?.succeeded == false)  // the fake has no such rule: 404
        #expect(model.working.isEmpty)
    }

    @Test func applyIsFollowedToTheEnd() async {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = LiveTVModel(cache: .disabled, pollEvery: .milliseconds(1))
        await model.refresh(context)
        await model.apply(context)
        #expect(context.prompts == ["Apply Live TV changes"])
        #expect(model.outcome?.message == "Jellyfin has the new channels (16).")
        #expect(model.outcome?.succeeded == true)
        #expect(!model.working.contains("apply") && !model.applyRunning)
        let paths = await fake.recorder.requests.map { "\($0.httpMethod!) \($0.gatewayPath)" }
        #expect(paths.filter { $0 == "GET /v1/livetv/apply" }.count == 2)
        #expect(paths.last == "GET /v1/livetv/lineup")
    }

    @Test func applyStates() {
        func state(_ json: String) -> ApplyState { try! APIClient.decode(ApplyState.self, from: Data(json.utf8)) }
        #expect(state(#"{"state": "building"}"#).stepText == "Building the playlist… about a minute")
        #expect(state(#"{"state": "refreshing", "progress": 40.5}"#).stepText == "Jellyfin is reading it… 40%")
        #expect(state(#"{"state": "refreshing"}"#).isRunning)
        #expect(state(#"{"state": "failed", "message": "The playlist build failed."}"#).stepText == "The playlist build failed.")
        #expect(state(#"{"state": "something new"}"#).state == .unknown)
    }

    @Test func previews() async {
        let inUse = Counter()
        let fake = Self.gateway(extra: { method, path in
            method == "POST" && path == "/v1/livetv/preview" && inUse.next() == 1
                ? .body(409, #"{"error": {"code": "in_use", "message": "someone is watching Live TV"}}"#) : nil
        })
        let context = FakeContext(fake)
        let model = LiveTVModel(cache: .disabled)
        #expect(await model.startPreview(streamId: "301", name: "FOX 99", force: false, context) == .inUse)
        #expect(context.prompts.isEmpty)  // a plain preview doesn't ask

        // Going ahead anyway cuts someone off: Face ID first.
        context.allowWrites = false
        #expect(await model.startPreview(streamId: "301", name: "FOX 99", force: true, context) == nil)
        context.allowWrites = true
        guard case .playing(let start) = await model.startPreview(streamId: "301", name: "FOX 99", force: true, context) else {
            Issue.record("no preview")
            return
        }
        #expect(start.url.lastPathComponent == "index.m3u8" && start.expires > start.started)
        #expect(context.prompts == ["Preview FOX 99 and stop Live TV for whoever's watching", "Preview FOX 99 and stop Live TV for whoever's watching"])
        struct Sent: Decodable, Equatable {
            let streamId: String
            let force: Bool
        }
        let posts = await fake.recorder.writes.filter { $0.gatewayPath == "/v1/livetv/preview" }
        #expect(posts.map { try? JSONDecoder().decode(Sent.self, from: $0.httpBody ?? Data()) } == [
            Sent(streamId: "301", force: false), Sent(streamId: "301", force: true),
        ])
        #expect(posts.allSatisfy { $0.timeoutInterval >= 45 })
        await model.stopPreview(context)
        #expect(await fake.recorder.writes.last?.httpMethod == "DELETE")
    }

    @Test func guideIDs() {
        #expect(GuideID.normalized("465073") == "465073")
        #expect(GuideID.normalized(" GB:9265 ") == "gb:9265")
        #expect(GuideID.normalized("") == "")
        #expect(GuideID.normalized("   ") == "")
        for bad in ["us-465073", "gbr:1", "1234567890", "gb:", ":12", "12a", "١٢٣", "a:b:1"] {
            #expect(GuideID.normalized(bad) == nil, "\(bad)")
        }
    }
}

@Suite("Live TV backups")
@MainActor
struct LiveTVBackupTests {
    static func gateway() -> FakeGateway {
        FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/livetv/lineup"): .fixture("livetv-lineup-backups")
            case ("PUT", "/v1/livetv/rules/02548d06b03b/backups"), ("PUT", "/v1/livetv/rules/5615a754512d/backups"):
                .body(200, #"{"id": "02548d06b03b", "pattern": "^x$", "checked": true, "matches": [], "count": 0, "backups": []}"#)
            default: .empty(404)
            }
        }
    }

    struct Sent: Decodable, Equatable {
        struct One: Decodable, Equatable {
            var streamId: String?
            var pattern: String?
            var epg: String?
        }
        let backups: [One]
    }

    static func sent(_ request: URLRequest) -> Sent? {
        try? JSONDecoder().decode(Sent.self, from: request.httpBody ?? Data())
    }

    @Test func backupsReadTheGatewaysShape() async {
        let context = FakeContext(Self.gateway())
        let model = LiveTVModel(cache: .disabled)
        await model.refresh(context)
        // The dropped FOX has a stand-in, so nothing is broken.
        #expect(model.broken.isEmpty)
        let fox = model.rule(id: "02548d06b03b")!
        #expect(fox.backup == 2 && fox.standIn?.channel?.streamId == "301" && fox.title == "US: FOX 99 (WXXX) SPRINGFIELD ᴴᴰ")
        #expect(fox.backups.map(\.title) == [#"^US: FOX 8 \(WZZZ\)$"#, "US: FOX 99 (WXXX) SPRINGFIELD ᴴᴰ"])
        #expect(fox.backups[0].channel == nil && fox.backups[1].epg == "465012")
        let espn = model.rule(id: "5615a754512d")!
        #expect(espn.backup == nil && espn.standIn == nil && espn.backups.count == 1)
        // A gateway without backups still reads.
        let older = try? APIClient.decode(LineupRule.self, from: Data(#"{"id": "a", "pattern": "x", "checked": true, "count": 1}"#.utf8))
        #expect(older?.backups.isEmpty == true && older?.backup == nil)
    }

    @Test func addingRemovingAndOrdering() async {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = LiveTVModel(cache: .disabled)
        await model.refresh(context)
        let fox = model.rule(id: "02548d06b03b")!
        let entry = try! APIClient.decode(ChannelEntry.self, from: Data(#"{"id": "777", "name": "US: FOX 98 (WYYY)", "onJellyfin": false}"#.utf8))

        #expect(await model.addBackup(fox, entry, context) != nil)
        #expect(context.prompts.last == "Change the backups for US: FOX 99 (WXXX) SPRINGFIELD ᴴᴰ")
        #expect(model.outcome?.message == "Backups saved. Apply to put the change on Jellyfin.")
        await model.moveBackups(fox, from: [1], to: 0, context)
        await model.removeBackups(fox, at: [0], context)
        // Moving to where it is sends nothing.
        #expect(await model.moveBackups(fox, from: [0], to: 1, context) == fox)

        let bodies = await fake.recorder.writes.map { Self.sent($0) }
        let second = Sent.One(pattern: #"^US: FOX 8 \(WZZZ\)$"#)
        let springfield = Sent.One(pattern: #"^US: FOX 99 \(WXXX\) SPRINGFIELD ᴴᴰ$"#, epg: "465012")
        #expect(bodies == [
            Sent(backups: [second, springfield, Sent.One(streamId: "777")]),
            Sent(backups: [springfield, second]),
            Sent(backups: [springfield]),
        ])

        // A channel whose own stream is there: saving says when they'd stand in.
        let espn = model.rule(id: "5615a754512d")!
        await model.setBackups(espn, [], context)
        #expect(model.outcome?.message == "Backups saved. They stand in if the provider drops US: ESPN.")
    }

    @Test func moving() {
        #expect(LiveTVModel.moved([1, 2, 3], from: [2], to: 0) == [3, 1, 2])
        #expect(LiveTVModel.moved([1, 2, 3], from: [0], to: 3) == [2, 3, 1])
        #expect(LiveTVModel.moved([1, 2, 3], from: [0, 1], to: 3) == [3, 1, 2])
        #expect(LiveTVModel.moved([1, 2, 3], from: [1], to: 1) == [1, 2, 3])
    }
}
