import Foundation

// MARK: - Live TV lineup (gateway D24)

/// One channel in a lineup: what Jellyfin has, or what a rule picks.
public struct LineupChannel: Decodable, Sendable, Hashable, Identifiable {
    /// The provider's stream id.
    public let streamId: String
    public let name: String
    public let group: String?
    /// The guide id: the rule's (`465073`, `gb:9265`), or the playlist's
    /// `tvg-id` (`us-465073`) for what Jellyfin has.
    public let epg: String?

    public var id: String { streamId.isEmpty ? "name:" + name : streamId }

    public init(streamId: String, name: String, group: String? = nil, epg: String? = nil) {
        self.streamId = streamId
        self.name = name
        self.group = group
        self.epg = epg
    }
}

/// A line of `selection.txt` and what it picks from the provider's list now.
public struct LineupRule: Decodable, Sendable, Hashable, Identifiable {
    /// From the line's text: it changes with every edit to the rule.
    public let id: String
    public let pattern: String
    public let epg: String?
    public let section: String?
    /// False for a pattern the gateway can't read (Python-only syntax): the
    /// box's build may still match it.
    public let checked: Bool
    /// The first few channels it picks.
    @OrEmpty public var matches: [LineupChannel]
    public let count: Int
    /// The pattern in plain words, when it picks nothing.
    public let hint: String?
    /// Likely replacements, when it picks nothing.
    @OrEmpty public var suggestions: [ChannelEntry]
    /// Stand-ins, in order, for when the provider drops the channel (D25).
    @OrEmpty public var backups: [LineupBackup]
    /// The backup standing in now, counting from 1; nil when the rule's own
    /// channel is there. `matches` are then the backup's.
    public let backup: Int?

    /// Picks nothing, backups included: usually the provider renamed the channel.
    public var isBroken: Bool { checked && count == 0 }

    /// The backup standing in for the missing channel.
    public var standIn: LineupBackup? {
        guard let backup, backups.indices.contains(backup - 1) else { return nil }
        return backups[backup - 1]
    }

    /// The backups as they are, to send back with a change.
    public var backupInputs: [BackupInput] {
        backups.map { .pattern($0.pattern, epg: $0.epg) }
    }

    /// What to call it: the channel it picks, else the pattern in words.
    public var title: String {
        matches.first?.name ?? hint.nonEmpty ?? pattern
    }

    /// The channel to preview: the one it picks, when it picks one.
    public var previewChannel: LineupChannel? { matches.first }
}

/// A stand-in for a rule (D25).
public struct LineupBackup: Decodable, Sendable, Hashable {
    public let pattern: String
    public let epg: String?
    /// False for a pattern the gateway can't read.
    public let checked: Bool
    /// The first channel it matches in the provider's list now; nil when the
    /// provider has nothing like it.
    public let channel: LineupChannel?

    public var title: String { channel?.name ?? pattern }
}

/// A backup to send: a provider channel (its exact name) or a pattern kept as is.
public enum BackupInput: Sendable, Hashable, Encodable {
    case channel(streamId: String, epg: String?)
    case pattern(String, epg: String?)

    private enum Keys: String, CodingKey { case streamId, pattern, epg }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .channel(let streamId, let epg):
            try c.encode(streamId, forKey: .streamId)
            try c.encodeIfPresent(epg.nonEmpty, forKey: .epg)
        case .pattern(let pattern, let epg):
            try c.encode(pattern, forKey: .pattern)
            try c.encodeIfPresent(epg.nonEmpty, forKey: .epg)
        }
    }
}

/// What the next build changes.
public struct LineupPending: Decodable, Sendable, Hashable {
    /// `selection.txt` changed after the playlist was built.
    public let changed: Bool
    @OrEmpty public var adds: [LineupChannel]
    @OrEmpty public var removes: [LineupChannel]
    /// False when some rule couldn't be checked: adds and removes may be short.
    public let complete: Bool

    public static let none = LineupPending(changed: false, adds: [], removes: [], complete: true)

    public init(changed: Bool, adds: [LineupChannel], removes: [LineupChannel], complete: Bool) {
        self.changed = changed
        self.complete = complete
        self.adds = adds
        self.removes = removes
    }
}

/// Where the last apply is: building the playlist, then Jellyfin reading it.
public struct ApplyState: Decodable, Sendable, Hashable {
    public enum Stage: String, Decodable, Sendable {
        case idle, building, refreshing, done, failed, unknown

        public init(from decoder: any Decoder) throws {
            self = Stage(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    /// Off in the gateway's config.
    public let enabled: Bool?
    public let state: Stage
    public let started: Date?
    public let finished: Date?
    /// Jellyfin's, while refreshing (0–100).
    public let progress: Double?
    /// How it went, in plain words.
    public let message: String?
    /// In the new playlist.
    public let channels: Int?

    public var isRunning: Bool { state == .building || state == .refreshing }

    /// What's happening, for the progress row.
    public var stepText: String {
        switch state {
        case .building: "Building the playlist… about a minute"
        case .refreshing:
            if let progress, progress > 0 { "Jellyfin is reading it… \(Int(progress))%" } else { "Jellyfin is reading it…" }
        case .done: message ?? "Done"
        case .failed: message ?? "It didn't work"
        case .idle, .unknown: ""
        }
    }
}

/// The preview that's running, if any.
public struct PreviewStatus: Decodable, Sendable, Hashable {
    public struct Current: Decodable, Sendable, Hashable {
        public let streamId: String
        public let started: Date
        public let expires: Date
    }

    public let enabled: Bool
    public let current: Current?
}

/// `GET /v1/livetv/lineup`: what Jellyfin has, the rules that make it, and
/// what the next apply changes.
public struct Lineup: Decodable, Sendable, Hashable {
    /// What Jellyfin has, in order.
    @OrEmpty public var channels: [LineupChannel]
    /// `selection.txt`'s rules, in file order.
    @OrEmpty public var rules: [LineupRule]
    /// The file's `# --- Name ---` headers.
    @OrEmpty public var sections: [String]
    public let pending: LineupPending
    /// The provider's list is on the server (without it, nothing can be added).
    public let catalog: Bool
    public let apply: ApplyState
    public let preview: PreviewStatus
    /// When the playlist was built.
    public let built: Date?
    /// When `selection.txt` last changed.
    public let edited: Date?
}

/// A running preview: an HLS playlist the player can open without the token.
public struct PreviewStart: Decodable, Sendable, Hashable {
    public let url: URL
    public let streamId: String
    public let started: Date
    public let expires: Date
}

/// Where rules added without a section go (the gateway's default).
public let addedInTreasurrSection = "Added in Treasurr"

/// Guide ids are epg.pw numbers, optionally with a feed: `465073`, `gb:9265`.
public enum GuideID {
    /// The id as the gateway takes it (trimmed, feed lowercased), or nil if
    /// it isn't one. Empty means none.
    public static func normalized(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        let number: Substring
        var feed = ""
        switch parts.count {
        case 1:
            number = parts[0]
        case 2:
            feed = parts[0].lowercased()
            number = parts[1]
            guard feed.count == 2, feed.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        default:
            return nil
        }
        guard (1...9).contains(number.count), number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return feed.isEmpty ? String(number) : feed + ":" + number
    }
}

// MARK: - Endpoints

extension APIClient {
    /// The Live TV lineup (`read`), raw too, for the cache.
    public func liveTVLineup() async throws -> (Lineup, Data) {
        let data = try await fetch("/v1/livetv/lineup")
        return (try Self.decode(Lineup.self, from: data), data)
    }

    private struct RuleBody: Encodable {
        var streamId: String?
        var pattern: String?
        var epg: String?
        var section: String?
    }

    /// Adds a rule for a provider channel (its exact name) or a pattern (`admin`).
    @discardableResult
    public func addLineupRule(streamId: String? = nil, pattern: String? = nil, epg: String?, section: String?) async throws -> LineupRule {
        let body = RuleBody(streamId: streamId, pattern: pattern, epg: epg.nonEmpty, section: section.nonEmpty)
        let data = try await fetch("/v1/livetv/rules", method: "POST", body: try JSONEncoder().encode(body))
        return try Self.decode(LineupRule.self, from: data)
    }

    /// Changes what a rule picks (a provider channel or a pattern) and/or its
    /// guide id (`""` removes it; nil leaves it). `admin`.
    @discardableResult
    public func updateLineupRule(id: String, streamId: String? = nil, pattern: String? = nil, epg: String? = nil) async throws -> LineupRule {
        let body = RuleBody(streamId: streamId, pattern: pattern, epg: epg)
        let data = try await fetch("/v1/livetv/rules/\(Self.escape(id))", method: "PATCH", body: try JSONEncoder().encode(body))
        return try Self.decode(LineupRule.self, from: data)
    }

    /// Replaces a rule's backups, in order (`admin`). The rule keeps its id.
    @discardableResult
    public func setLineupBackups(id: String, _ backups: [BackupInput]) async throws -> LineupRule {
        struct Body: Encodable { let backups: [BackupInput] }
        let data = try await fetch(
            "/v1/livetv/rules/\(Self.escape(id))/backups", method: "PUT", body: try JSONEncoder().encode(Body(backups: backups)))
        return try Self.decode(LineupRule.self, from: data)
    }

    public func removeLineupRule(id: String) async throws {
        _ = try await fetch("/v1/livetv/rules/\(Self.escape(id))", method: "DELETE")
    }

    /// Rebuilds the playlist and has Jellyfin read it (`admin`).
    @discardableResult
    public func applyLineup() async throws -> ApplyState {
        try Self.decode(ApplyState.self, from: await fetch("/v1/livetv/apply", method: "POST"))
    }

    public func applyState() async throws -> ApplyState {
        try await get("/v1/livetv/apply")
    }

    /// Starts a preview of a provider channel (`admin`). Waits for the first
    /// seconds of video, up to about 20 s.
    public func startPreview(streamId: String, force: Bool) async throws -> PreviewStart {
        struct Body: Encodable {
            let streamId: String
            let force: Bool
        }
        var request = try makeRequest(
            "/v1/livetv/preview", query: [:], method: "POST",
            body: try JSONEncoder().encode(Body(streamId: streamId, force: force)))
        request.timeoutInterval = 45
        return try Self.decode(PreviewStart.self, from: await send(request))
    }

    public func stopPreview() async throws {
        _ = try await fetch("/v1/livetv/preview", method: "DELETE")
    }
}
