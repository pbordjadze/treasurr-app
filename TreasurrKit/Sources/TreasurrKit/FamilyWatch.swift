import Foundation

// Live TV inside Paul's TV: the channels, whether someone else is watching,
// and starting and stopping one (`/v1/family/livetv`).

public struct LiveProgramme: Codable, Sendable, Hashable {
    public let title: String
    public let start: Date
    public let end: Date
}

public struct LiveChannel: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let number: String?
    /// A gateway image path.
    public let logo: String?
    public let now: LiveProgramme?
    public let next: LiveProgramme?

    public init(
        id: String, name: String, number: String? = nil, logo: String? = nil,
        now: LiveProgramme? = nil, next: LiveProgramme? = nil
    ) {
        self.id = id
        self.name = name
        self.number = number
        self.logo = logo
        self.now = now
        self.next = next
    }

    /// What's on at `date`: the list may be a few minutes old.
    public func onNow(_ date: Date) -> LiveProgramme? {
        [now, next].compactMap { $0 }.first { $0.start <= date && date < $0.end }
    }

    /// What comes after that.
    public func upNext(_ date: Date) -> LiveProgramme? {
        next.flatMap { $0.start > date ? $0 : nil }
    }
}

/// Somebody else has Live TV's one connection.
public struct LiveBusy: Decodable, Sendable, Hashable {
    public enum Reason: String, Decodable, Sendable {
        case watching, recording, testing, unknown

        public init(from decoder: any Decoder) throws {
            self = Reason(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public let reason: Reason
    /// On now: these can be joined, and nothing else can be watched.
    @OrEmpty public var channels: [String]
}

public struct LiveBoard: Decodable, Sendable {
    @OrEmpty public var channels: [LiveChannel]
    public let busy: LiveBusy?
}

/// A channel playing on this phone. `url` is for the system player.
public struct LiveStart: Decodable, Sendable, Hashable {
    public let url: URL
    public let channelId: String
    public let ends: Date
}

extension APIClient {
    public func familyLiveTV() async throws -> (LiveBoard, Data) {
        let data = try await fetch("/v1/family/livetv")
        return (try Self.decode(LiveBoard.self, from: data), data)
    }

    /// Answers once there's a picture, which can take most of a minute.
    public func familyWatch(channelId: String) async throws -> LiveStart {
        var request = try makeRequest(
            "/v1/family/livetv/watch", query: [:], method: "POST",
            body: try JSONEncoder().encode(["channelId": channelId]))
        request.timeoutInterval = 65
        return try Self.decode(LiveStart.self, from: try await send(request))
    }

    public func familyStopWatching() async throws {
        _ = try await fetch("/v1/family/livetv/watch", method: "DELETE")
    }
}
