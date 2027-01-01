import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import TreasurrKit

@Suite("Channel requests")
@MainActor
struct ChannelRequestsTests {
    static let decided = #"""
    {"id": "a1b2c3d4e5f6", "created": "2026-10-06T01:20:00Z", "updated": "2026-10-06T02:00:00Z",
     "userId": "0123456789abcdef0123456789abcdef", "userName": "viewer1", "channel": "US: FOX 99 (WXXX) SPRING HD",
     "streamId": "123456", "group": "US| FOX HD/RAW", "status": "approved", "reply": "Tonight"}
    """#

    static func gateway() -> FakeGateway {
        let decided = Self.decided
        return FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/channels/requests"): .fixture("channel-requests")
            case ("POST", "/v1/channels/requests/a1b2c3d4e5f6"): .body(200, decided)
            default: .empty(404)
            }
        }
    }

    static func body(_ request: URLRequest) -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())) ?? [:]
    }

    @Test func openFirstThenTheRest() async {
        let context = FakeContext(Self.gateway())
        let model = ChannelRequestsModel(cache: .disabled)
        await model.refresh(context)
        #expect(model.loaded && !model.unavailable && model.error == nil && context.successes == 1)
        #expect(model.pendingCount == 1)
        #expect(model.open.map(\.channel) == ["US: FOX 99 (WXXX) SPRING HD", "Golf Channel"])
        #expect(model.closed.map(\.status) == [.unknown])
        #expect(model.request(id: "b2c3d4e5f6a1")?.reply == "This weekend")
        #expect(ChannelRequest.Status.pending.state.label == "Waiting for an answer")
    }

    @Test func approveWithAReply() async {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = ChannelRequestsModel(cache: .disabled)
        await model.refresh(context)
        let request = model.open[0]

        // Face ID cancelled: nothing is sent.
        context.allowWrites = false
        await model.decide(request, .approved, reply: "Tonight", context)
        #expect(await fake.recorder.writes.isEmpty)
        #expect(model.outcome == nil)

        context.allowWrites = true
        await model.decide(request, .approved, reply: "  Tonight \n", context)
        #expect(context.prompts.last == "Approve US: FOX 99 (WXXX) SPRING HD")
        let writes = await fake.recorder.writes
        #expect(writes.map(\.gatewayPath) == ["/v1/channels/requests/a1b2c3d4e5f6"])
        #expect(Self.body(writes[0]) == ["status": "approved", "reply": "Tonight"])
        #expect(model.outcome?.succeeded == true && model.outcome?.message == "Approved US: FOX 99 (WXXX) SPRING HD")
        #expect(model.working.isEmpty)
    }

    @Test func blankRepliesAreLeftOutAndLongOnesCut() async {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = ChannelRequestsModel(cache: .disabled)
        await model.refresh(context)
        let request = model.open[0]
        await model.decide(request, .declined, reply: "   ", context)
        await model.decide(request, .added, reply: String(repeating: "a", count: 600), context)
        let writes = await fake.recorder.writes
        let bodies = writes.map { Self.body($0) }
        #expect(bodies.first == ["status": "declined"])
        #expect(bodies.last?["status"] == "added" && bodies.last?["reply"]?.count == ChannelRequest.maxReply)
        #expect(context.prompts == ["Decline US: FOX 99 (WXXX) SPRING HD", "Mark US: FOX 99 (WXXX) SPRING HD as added"])
    }

    @Test func aPhoneWithoutWriteIsTold() async {
        let fake = FakeGateway { method, path, _ in
            method == "GET"
                ? .fixture("channel-requests")
                : .body(403, #"{"error": {"code": "forbidden_scope", "message": "this device lacks the write scope"}}"#)
        }
        let context = FakeContext(fake)
        let model = ChannelRequestsModel(cache: .disabled)
        await model.refresh(context)
        await model.decide(model.open[0], .approved, reply: "", context)
        #expect(model.outcome?.succeeded == false)
        #expect(model.outcome?.message == "this device lacks the write scope")
    }

    @Test func olderGatewayHidesTheSection() async {
        let context = FakeContext(FakeGateway { _, _, _ in
            .body(404, #"{"error": {"code": "not_found", "message": "no such route"}}"#)
        })
        let model = ChannelRequestsModel(cache: .disabled)
        await model.refresh(context)
        #expect(model.loaded && model.unavailable && model.requests.isEmpty)
        #expect(model.error == nil && context.errors.isEmpty)
    }

    @Test func searchTheProvidersList() async {
        let fake = FakeGateway { _, path, query in
            path == "/v1/channels/search" && query["q"] == "golf"
                ? .body(200, #"{"channels": [{"id": "77", "name": "US: Golf Channel HD", "group": "US| SPORTS", "onJellyfin": false}]}"#)
                : .empty(404)
        }
        let model = ChannelRequestsModel(cache: .disabled)
        model.query = " golf "
        await model.search(FakeContext(fake))
        #expect(model.results.map(\.name) == ["US: Golf Channel HD"] && model.resultsFor == "golf")
        #expect(!model.searching && model.searchError == nil)
    }
}
