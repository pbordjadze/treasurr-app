import Foundation
import Testing
@testable import TreasurrKit

@Suite("Devices and audit log")
@MainActor
struct AdminTests {
    static func gateway() -> FakeGateway {
        FakeGateway { method, path, _ in
            switch (method, path) {
            case ("GET", "/v1/devices"): .fixture("devices")
            case ("GET", "/v1/audit"): .fixture("audit")
            case ("DELETE", _): .empty(204)
            default: .empty(404)
            }
        }
    }

    @Test func devices() async {
        let fake = Self.gateway()
        let context = FakeContext(fake)
        let model = DevicesModel()
        await model.load(context)
        #expect(model.devices.map(\.name) == ["iPhone", "iPad"])
        #expect(model.devices[0].isCurrent && model.devices[0].seen != nil)
        #expect(model.devices[1].seen == nil)

        // This phone can't be revoked from the list (Settings → Unpair does that).
        await model.revoke(model.devices[0], context)
        #expect(context.prompts.isEmpty)

        await model.revoke(model.devices[1], context)
        #expect(context.prompts == ["Revoke iPad"])
        #expect(await fake.recorder.writes.map { "\($0.httpMethod ?? "") \($0.gatewayPath)" } == ["DELETE /v1/devices/9f8e7d6c5b4a"])
        #expect(model.devices.map(\.name) == ["iPhone"])
        #expect(model.outcome?.succeeded == true)
    }

    @Test func audit() async {
        let fake = Self.gateway()
        let model = AuditModel()
        await model.load(FakeContext(fake))
        #expect(await fake.recorder.requests.first?.url?.query == "limit=100")
        #expect(model.entries.map(\.summary) == [
            "Paused a torrent",
            "Approved request 41",
            "Requested something in Seerr",
            "Started a search in Sonarr",
            "Changed episode monitoring",
            "Noted an idea",
            "Revoked device 77aa88bb99cc",
        ])
        #expect(model.entries.map(\.result) == ["OK", "OK", "HTTP 409", "No answer", "OK", "OK", "OK"])
        #expect(Set(model.entries.map(\.id)).count == model.entries.count)
    }
}
