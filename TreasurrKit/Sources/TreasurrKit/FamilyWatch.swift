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
        case watching, recording, testing, reserved, unknown

        public init(from decoder: any Decoder) throws {
            self = Reason(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public let reason: Reason
    /// On now: these can be joined, and nothing else can be watched.
    @OrEmpty public var channels: [String]
    /// How long they've been watching, and from when somebody else may ask for it.
    public let since: Date?
    public let opens: Date?
    /// Instead of `opens`: why nobody may ask.
    public let blocked: Blocked?

    public enum Blocked: String, Decodable, Sendable {
        case recording, reserved, asked, unknown

        public init(from decoder: any Decoder) throws {
            self = Blocked(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }
}

/// What this person asked for: Live TV is theirs from `at`.
public struct LiveTurn: Decodable, Sendable, Hashable {
    public let channelId: String
    public let at: Date
}

public struct LiveBoard: Decodable, Sendable {
    @OrEmpty public var channels: [LiveChannel]
    public let busy: LiveBusy?
    public let warning: LiveWarning?
    public let turn: LiveTurn?
    /// This phone is told once Live TV is free; nil when the server can't.
    public let waiting: Bool?
}

/// What this phone plays stops at `at`.
public struct LiveWarning: Decodable, Sendable, Hashable {
    public let at: Date
    /// Paul needs the connection, rather than a reservation.
    public let takeOver: Bool
    /// Somebody else asked for their turn.
    public let turn: Bool?
}

/// Live TV booked for a channel and a time. It never says by whom.
public struct LiveReservation: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let channelId: String
    public let title: String?
    public let start: Date
    public let end: Date
    public let mine: Bool

    /// "Sat, Dec 5, 3:00 – 5:00 PM", in the phone's own time.
    public var when: String {
        (start..<max(end, start)).formatted(.interval.weekday().month().day().hour().minute())
    }
}

/// The same, or a takeover, as Paul sees it in Treasurr.
public struct LiveHold: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let userId: String
    public let channelId: String?
    public let title: String?
    public let start: Date
    public let end: Date
    public let takeOver: Bool?
    public let turn: Bool?

    public var isTakeOver: Bool { takeOver ?? false }
    /// Asked for after somebody else had it for hours.
    public var isTurn: Bool { turn ?? false }
}

/// A live game on one channel, as the channel guide tells it.
public struct LiveGame: Codable, Sendable, Hashable, Identifiable {
    public let channelId: String
    /// "basketball", "soccer"…; new ones may turn up.
    public let sport: String
    public let league: String
    public let title: String
    /// Two, when the guide names them.
    public let teams: [String]?
    public let venue: String?
    public let start: Date
    public let end: Date

    public var id: String { "\(channelId) \(start.timeIntervalSince1970)" }

    /// "Northport vs Eastvale", or the guide's own title.
    public var name: String {
        guard let teams, teams.count == 2 else { return title }
        return "\(teams[0]) vs \(teams[1])"
    }

    public func isOn(_ date: Date) -> Bool { start <= date && date < end }

    /// To reserve it.
    public var programme: LiveProgramme { LiveProgramme(title: name, start: start, end: end) }
}

/// A league's games, soonest first.
public struct LiveLeague: Sendable, Hashable, Identifiable {
    public let name: String
    public let sport: String
    public let games: [LiveGame]
    public var id: String { name }
}

struct LiveGames: Decodable, Sendable {
    @OrEmpty var games: [LiveGame]
}

struct LiveProgrammes: Decodable, Sendable {
    @OrEmpty var programmes: [LiveProgramme]
}

struct LiveReservations: Decodable, Sendable {
    @OrEmpty var reservations: [LiveReservation]
}

struct LiveHolds: Decodable, Sendable {
    @OrEmpty var holds: [LiveHold]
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

    /// Where notifications to this phone go: Apple's token, in hex.
    public func familyRegisterPhone(token: String) async throws {
        _ = try await fetch("/v1/family/push", method: "PUT", body: try JSONEncoder().encode(["token": token]))
    }

    /// "Tell me when Live TV is free", or never mind.
    public func familyWaitForLiveTV(_ wait: Bool) async throws {
        _ = try await fetch("/v1/family/livetv/waiting", method: wait ? "POST" : "DELETE")
    }

    /// Asks for Live TV, once whoever watches has had it for long.
    public func familyAskForLiveTV(channelId: String) async throws -> LiveTurn {
        try Self.decode(
            LiveTurn.self,
            from: try await fetch(
                "/v1/family/livetv/turn", method: "POST", body: try JSONEncoder().encode(["channelId": channelId])))
    }

    public func familyEndTurn() async throws {
        _ = try await fetch("/v1/family/livetv/turn", method: "DELETE")
    }

    public func familyLiveGames() async throws -> [LiveGame] {
        let list: LiveGames = try await get("/v1/family/livetv/games")
        return list.games
    }

    /// What a channel shows in the next days.
    public func familyGuide(channelId: String) async throws -> [LiveProgramme] {
        let list: LiveProgrammes = try await get("/v1/family/livetv/guide", query: ["channel": channelId])
        return list.programmes
    }

    public func familyReservations() async throws -> [LiveReservation] {
        let list: LiveReservations = try await get("/v1/family/livetv/reservations")
        return list.reservations
    }

    public func familyReserve(channelId: String, _ programme: LiveProgramme) async throws -> LiveReservation {
        let style = Date.ISO8601FormatStyle()
        let body = [
            "channelId": channelId, "title": programme.title,
            "start": programme.start.formatted(style), "end": programme.end.formatted(style),
        ]
        return try Self.decode(
            LiveReservation.self,
            from: try await fetch("/v1/family/livetv/reservations", method: "POST", body: try JSONEncoder().encode(body)))
    }

    public func familyCancelReservation(id: String) async throws {
        _ = try await fetch("/v1/family/livetv/reservations/\(Self.escape(id))", method: "DELETE")
    }

    // Paul's side.

    public func liveHolds() async throws -> [LiveHold] {
        let list: LiveHolds = try await get("/v1/livetv/holds")
        return list.holds
    }

    public func removeLiveHold(id: String) async throws {
        _ = try await fetch("/v1/livetv/holds/\(Self.escape(id))", method: "DELETE")
    }

    /// Live TV for `personId` in a minute, after a warning to whoever watches.
    public func takeOverLiveTV(personId: String) async throws {
        _ = try await fetch("/v1/livetv/takeover", method: "POST", body: try JSONEncoder().encode(["personId": personId]))
    }
}
