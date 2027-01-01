import Foundation
import Observation

// Devices and the audit log (`admin` scope): Settings → Devices and
// Settings → Recent changes.

public struct DeviceRecord: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    @OrEmpty public var scopes: [String]
    public let createdAt: Date
    /// Updated at most every 5 minutes; Go's zero time when never seen.
    public let lastSeen: Date?
    /// The device making this call (this phone).
    public let current: Bool?

    public var isCurrent: Bool { current ?? false }

    /// Nil for Go's zero time (a device that has never made a call).
    public var seen: Date? {
        guard let lastSeen, lastSeen.timeIntervalSince1970 > 0 else { return nil }
        return lastSeen
    }
}

struct DeviceList: Decodable, Sendable {
    @OrEmpty var devices: [DeviceRecord]
}

/// One write, as the gateway logged it: who, which app, method and path, and
/// the upstream's status (0 when it didn't answer). Bodies aren't logged.
public struct AuditEntry: Decodable, Sendable, Hashable, Identifiable {
    public let time: Date
    public let device: String
    public let deviceName: String?
    public let app: String
    public let method: String
    public let path: String
    public let status: Int

    public var id: String { "\(time.timeIntervalSince1970)|\(device)|\(method)|\(path)" }
    public var succeeded: Bool { (200..<300).contains(status) }

    /// "Approved request 41", "Paused a torrent", "Started a search in Sonarr".
    public var summary: String {
        let parts = path.split(separator: "/").map(String.init)
        let appName = Self.appNames[app] ?? app
        switch (app, method, parts) {
        case ("seerr", "POST", ["api", "v1", "request"]):
            return "Requested something in Seerr"
        case ("seerr", "POST", let p) where p.count == 5 && p[4] == "approve":
            return "Approved request \(p[3])"
        case ("seerr", "POST", let p) where p.count == 5 && p[4] == "decline":
            return "Declined request \(p[3])"
        case (_, "POST", ["api", "v3", "command"]):
            return "Started a search in \(appName)"
        case ("radarr", "PUT", ["api", "v3", "movie", "editor"]):
            return "Changed movie monitoring"
        case ("sonarr", "PUT", ["api", "v3", "series", "editor"]):
            return "Changed show monitoring"
        case ("sonarr", "PUT", ["api", "v3", "episode", "monitor"]):
            return "Changed episode monitoring"
        case ("qbit", "POST", let p) where p.count == 4 && p[2] == "torrents":
            let verb = ["pause": "Paused", "resume": "Resumed", "recheck": "Rechecked", "reannounce": "Reannounced"][p[3]]
            return verb.map { "\($0) a torrent" } ?? "\(p[3]) torrents"
        case ("gateway", "POST", ["v1", "notes"]):
            return "Noted an idea"
        case ("gateway", "DELETE", let p) where p.count == 3 && p[1] == "notes":
            return "Deleted a note"
        case ("gateway", "DELETE", let p) where p.count == 3 && p[1] == "devices":
            return "Revoked device \(p[2])"
        default:
            return "\(method) \(appName) \(path)"
        }
    }

    /// "OK", "No answer", "HTTP 409".
    public var result: String {
        if succeeded { return "OK" }
        if status == 0 { return "No answer" }
        return "HTTP \(status)"
    }

    static let appNames = [
        "seerr": "Seerr", "radarr": "Radarr", "sonarr": "Sonarr", "prowlarr": "Prowlarr",
        "qbit": "qBittorrent", "jellyfin": "Jellyfin", "gateway": "the gateway",
    ]
}

struct AuditList: Decodable, Sendable {
    @OrEmpty var entries: [AuditEntry]
}

extension APIClient {
    public func devices() async throws -> [DeviceRecord] {
        let list: DeviceList = try await get("/v1/devices")
        return list.devices
    }

    /// Newest first.
    public func audit(limit: Int = 100) async throws -> [AuditEntry] {
        let list: AuditList = try await get("/v1/audit", query: ["limit": String(limit)])
        return list.entries
    }
}

/// Settings → Devices: everything paired with the gateway, and revoking the
/// others. This phone unpairs itself from Settings instead.
@MainActor
@Observable
public final class DevicesModel {
    public private(set) var devices: [DeviceRecord] = []
    public private(set) var error: APIError?
    public private(set) var loaded = false
    public private(set) var outcome: WriteOutcome?

    public init() {}

    public func load(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        do {
            devices = try await client.devices().sorted { a, b in
                if a.isCurrent != b.isCurrent { return a.isCurrent }
                return (a.seen ?? a.createdAt) > (b.seen ?? b.createdAt)
            }
            error = context.report(nil)
        } catch {
            if let apiError = context.report(error) { self.error = apiError }
        }
        loaded = true
    }

    public func revoke(_ device: DeviceRecord, _ context: GatewayContext) async {
        guard !device.isCurrent else { return }
        let id = device.id
        let result = await context.write("Revoke \(device.name)", done: "Revoked \(device.name)") { client in
            try await client.revokeDevice(id: id)
        }
        guard let result else { return }
        outcome = result
        if result.succeeded {
            devices.removeAll { $0.id == id }
        }
    }
}

/// Settings → Recent changes: the gateway's audit log, newest first.
@MainActor
@Observable
public final class AuditModel {
    public private(set) var entries: [AuditEntry] = []
    public private(set) var error: APIError?
    public private(set) var loaded = false

    public init() {}

    public func load(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        do {
            entries = try await client.audit()
            error = context.report(nil)
        } catch {
            if let apiError = context.report(error) { self.error = apiError }
        }
        loaded = true
    }
}
