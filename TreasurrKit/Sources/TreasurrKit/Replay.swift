import Foundation

// MARK: - Watch while recording (treasurr-api WATCH-WHILE-RECORDING.md)

// A recording that's still going plays from the start on a Replay channel
// ("Replay 1") in Live TV on the TVs. Everyone on a Replay channel sees the
// same picture, and the apps move it: back and ahead, to the start, or to
// what's just been recorded. The gateway's playout service does the moving;
// the TV never knows. Times are whole seconds into the recording.

/// What a Replay channel is doing.
public enum ReplayState: String, Sendable, Hashable {
    /// Playing the recording at normal speed.
    case playing
    /// Caught up with what's recorded, waiting for more.
    case waiting
    /// The recording stopped growing for a while.
    case stalled
    /// The recording is over and the channel got to its end.
    case finished
    /// Nobody is watching.
    case idle
    case unknown

    /// Treasurr's words for it.
    public var label: String {
        switch self {
        case .playing: "Playing"
        case .waiting: "Caught up, waiting for more"
        case .stalled: "The recording has stopped growing"
        case .finished: "At the end"
        case .idle: "Nobody watching"
        case .unknown: ""
        }
    }
}

/// A TV on a recording's Replay channel: who's signed in on it, and its name.
public struct ReplayViewer: Decodable, Sendable, Hashable {
    public let user: String
    public let device: String

    public init(user: String, device: String) {
        self.user = user
        self.device = device
    }

    private enum CodingKeys: String, CodingKey {
        case user, device
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        user = try c.decodeIfPresent(String.self, forKey: .user) ?? ""
        device = try c.decodeIfPresent(String.self, forKey: .device) ?? ""
    }

    /// "Viewer One on Living Room".
    public var label: String {
        switch (user.isEmpty, device.isEmpty) {
        case (false, false): "\(user) on \(device)"
        case (false, true): user
        case (true, false): device
        case (true, true): "Someone"
        }
    }
}

/// A recording in progress (or just finished, still on its Replay channel),
/// as `GET /v1/replay` lists it.
public struct ReplayRecording: Decodable, Sendable, Hashable, Identifiable {
    /// Jellyfin's recording id.
    public let id: String
    public let title: String
    /// The episode's name.
    public let subtitle: String?
    /// The Live TV channel it records from.
    public let channel: String
    /// What to pick on the TV: "Replay 1". Nil when it isn't on one (they're
    /// all in use).
    public let tvChannel: String?
    public let started: Date
    /// The scheduled end.
    public let ends: Date?
    /// Seconds recorded so far.
    public let recorded: Int
    /// The recording is over.
    public let finished: Bool
    /// Seconds into the recording the Replay channel is at; nil when nobody
    /// is watching it.
    public let position: Int?
    /// Still recording, and the channel is close to what's recorded.
    public let live: Bool
    /// What the Replay channel is doing.
    public let state: ReplayState
    /// The TVs on its Replay channel. In Paul's TV, only the person's own.
    public let viewers: [ReplayViewer]
    /// Paul's TV: how many other people's TVs are on it (only family
    /// responses carry it; 0 otherwise).
    public let others: Int
    /// Treasurr: what's wrong with it, in plain words, from the playout
    /// service ("the file isn't there"). Never sent to Paul's TV.
    public let problem: String?

    /// Within this many seconds of what's recorded counts as live (the gateway's rule).
    public static let liveWindow = 15
    /// "Live" lands this far behind what's recorded (the playout's rule).
    public static let liveOffset = 10
    /// A channel plays again once this much is recorded ahead of it (the
    /// playout's rule); closer than that, it waits for more.
    public static let resumeRoom = 5
    /// Letting go of the scrubber this close to where the channel is doesn't
    /// move it: a touch, not a skip.
    public static let scrubSlack = 2

    public init(
        id: String, title: String, subtitle: String? = nil, channel: String, tvChannel: String? = nil,
        started: Date, ends: Date? = nil, recorded: Int, finished: Bool = false, position: Int? = nil,
        live: Bool = false, state: ReplayState = .idle, viewers: [ReplayViewer] = [], others: Int = 0,
        problem: String? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.channel = channel
        self.tvChannel = tvChannel
        self.started = started
        self.ends = ends
        self.recorded = recorded
        self.finished = finished
        self.position = position
        self.live = live
        self.state = state
        self.viewers = viewers
        self.others = others
        self.problem = problem
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, subtitle, channel, tvChannel, started, ends, recorded, finished, position, live, state, viewers,
             others, problem
    }

    /// Lenient where it costs nothing: missing lists and flags are empty and
    /// false, an unknown state is `.unknown`, a fraction of a second is dropped.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        channel = try c.decodeIfPresent(String.self, forKey: .channel) ?? ""
        tvChannel = try c.decodeIfPresent(String.self, forKey: .tvChannel)
        let started = try c.decode(Date.self, forKey: .started)
        self.started = started
        // An end that isn't after the start (Go's zero time, say) is no end.
        ends = try c.decodeIfPresent(Date.self, forKey: .ends).flatMap { $0 > started ? $0 : nil }
        recorded = try Self.seconds(c, .recorded) ?? 0
        finished = try c.decodeIfPresent(Bool.self, forKey: .finished) ?? false
        position = try Self.seconds(c, .position)
        live = try c.decodeIfPresent(Bool.self, forKey: .live) ?? false
        state = ReplayState(rawValue: try c.decodeIfPresent(String.self, forKey: .state) ?? "") ?? .unknown
        viewers = try c.decodeIfPresent([ReplayViewer].self, forKey: .viewers) ?? []
        others = try c.decodeIfPresent(Int.self, forKey: .others) ?? 0
        problem = try c.decodeIfPresent(String.self, forKey: .problem)
    }

    /// Whole seconds, never negative; nil when missing or `null`.
    private static func seconds(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> Int? {
        guard let value = try c.decodeIfPresent(Double.self, forKey: key), value.isFinite else { return nil }
        return Int(min(max(value, 0), 1e9))
    }

    // MARK: Where it is

    /// Someone's TV is on its Replay channel, so it can be moved.
    public var isWatched: Bool { position != nil }

    /// 0–1: how far into what's recorded the channel is.
    public var progress: Double {
        guard let position, recorded > 0 else { return 0 }
        return min(max(Double(position) / Double(recorded), 0), 1)
    }

    /// A point kept within what's recorded, as the gateway keeps it.
    public func clamped(_ seconds: Int) -> Int {
        min(max(seconds, 0), recorded)
    }

    /// Where a seek lands; nil when nobody is watching (there's nothing to move).
    public func target(of seek: ReplaySeek) -> Int? {
        guard let position else { return nil }
        switch seek {
        case .to(let seconds): return clamped(seconds)
        case .by(let seconds): return clamped(position + seconds)
        case .live: return clamped(recorded - Self.liveOffset)
        }
    }

    /// Whether a seek would move the channel: it isn't at that edge already.
    /// "Live" is for a recording that's still going, while behind.
    public func allows(_ seek: ReplaySeek) -> Bool {
        guard let position, let target = target(of: seek) else { return false }
        if case .live = seek { return !finished && !live }
        return target != position
    }

    /// What letting go of the scrubber at `seconds` asks for; nil when it
    /// wouldn't move the channel (within `scrubSlack` of where it is, or
    /// nobody watching). While it still records, the far end is "live"
    /// (`liveOffset` behind what's recorded), not the very end, which is
    /// the waiting card; nil there when it's live already.
    public func scrub(to seconds: Int) -> ReplaySeek? {
        guard let position else { return nil }
        if !finished, seconds >= recorded - Self.liveOffset {
            return live ? nil : .live
        }
        let target = clamped(seconds)
        return abs(target - position) <= Self.scrubSlack ? nil : .to(target)
    }

    /// The recording `elapsed` seconds after it was read, at normal speed:
    /// what's recorded grows (unless it's over or stalled), a playing channel
    /// moves on (never past what's recorded), and it stays live while it
    /// keeps up.
    public func advanced(by elapsed: TimeInterval) -> ReplayRecording {
        guard elapsed.isFinite else { return self }
        // Whole seconds; a hair under (date arithmetic) still counts.
        let seconds = Int(min(max(elapsed, 0), 1e7) + 0.001)
        guard seconds > 0 else { return self }
        let newRecorded = finished || state == .stalled ? recorded : recorded + seconds
        var newPosition = position
        if let position, state == .playing {
            newPosition = min(position + seconds, newRecorded)
        }
        let newLive: Bool
        if finished {
            newLive = false
        } else if state == .waiting {
            newLive = live  // caught up: it carries on once there's more
        } else if let newPosition {
            newLive = live && newRecorded - newPosition <= Self.liveWindow
        } else {
            newLive = false
        }
        return copy(recorded: newRecorded, position: newPosition, live: newLive)
    }

    /// Shown at a seek's target while the seek is on its way.
    func at(_ target: Int) -> ReplayRecording {
        guard position != nil else { return self }
        let landed = clamped(target)
        return copy(recorded: recorded, position: landed, live: !finished && recorded - landed <= Self.liveWindow)
    }

    /// A seek's answer as the channel goes on from it. The answer has the
    /// channel's state from before the seek, so one that was caught up,
    /// stalled or at the end would stand still until the next read; it plays
    /// again where it lands with room to (`resumeRoom` seconds recorded
    /// ahead, or anywhere before the end of a recording that's over), as the
    /// playout does.
    func afterSeek() -> ReplayRecording {
        guard let position, state == .waiting || state == .stalled || state == .finished else { return self }
        let room = finished ? position < recorded : recorded - position >= Self.resumeRoom
        return room ? copy(recorded: recorded, position: position, live: live, state: .playing) : self
    }

    private func copy(recorded: Int, position: Int?, live: Bool, state: ReplayState? = nil) -> ReplayRecording {
        ReplayRecording(
            id: id, title: title, subtitle: subtitle, channel: channel, tvChannel: tvChannel, started: started,
            ends: ends, recorded: recorded, finished: finished, position: position, live: live,
            state: state ?? self.state, viewers: viewers, others: others, problem: problem)
    }

    // MARK: Treasurr's words

    /// `problem` as a sentence: "The file isn't there."
    public var problemText: String? {
        problem.nonEmpty.map(APIError.sentence)
    }

    /// "Viewer One on Living Room, Viewer Two on Bedroom"; nil when no TV is listed.
    public var viewerText: String? {
        viewers.isEmpty ? nil : viewers.map(\.label).joined(separator: ", ")
    }

    /// Who's watching, or how to start: "Nobody watching · pick Replay 1 on the TV".
    public var watchingText: String {
        if let viewerText { return viewerText }
        guard let tv = tvChannel.nonEmpty else { return "Not on a Replay channel: they're all in use" }
        if isWatched { return "A TV is on \(tv)" }
        return "Nobody watching · pick \(tv) on the TV"
    }

    // MARK: Paul's TV's words

    /// What the family card is about.
    public enum FamilyMode: Sendable, Equatable {
        /// One of their TVs is on it: where it is, and the buttons.
        case yours
        /// Nobody's TV is on it: how to watch it from the start.
        case pickIt
        /// Only other people's TVs are on it.
        case someoneElse
        /// It isn't on a Replay channel right now: they're all in use.
        case noChannel
    }

    public var familyMode: FamilyMode {
        if tvChannel.nonEmpty == nil { return .noChannel }
        if !viewers.isEmpty { return .yours }
        if others > 0 { return .someoneElse }
        return .pickIt
    }

    /// The channel to pick on the TV, in words: "Replay 1".
    var familyChannel: String { tvChannel.nonEmpty ?? "the Replay channel" }

    /// "Recording · 41 minutes so far", "Finished · 1 hour 12 minutes".
    public var familyStatus: String {
        finished
            ? "Finished · \(Format.spokenDuration(recorded))"
            : "Recording · \(Format.spokenDuration(recorded)) so far"
    }

    /// One plain sentence: how to watch it, or where their TV is.
    public var familyHint: String {
        switch familyMode {
        case .noChannel:
            return "The Replay channels are all in use right now. Try again later."
        case .pickIt:
            return "To watch from the start, open Live TV on your TV and pick \(familyChannel)."
        case .someoneElse:
            return "Someone else is watching this on \(familyChannel)."
        case .yours:
            guard let position else { return "Your TV is on \(familyChannel)." }
            if live { return "You're caught up." }
            return "Your TV is \(Format.clock(position)) in."
        }
    }
}

/// `GET /v1/replay`: recordings in progress (and finished ones still on a
/// Replay channel), and when the gateway read them.
public struct ReplayList: Decodable, Sendable, Hashable {
    @OrEmpty public var recordings: [ReplayRecording]
    /// When the gateway read this. Positions move on at normal speed from here.
    public let updated: Date?
}

/// A move of a Replay channel. The gateway keeps it within what's recorded.
public enum ReplaySeek: Sendable, Hashable, Encodable {
    /// To this many seconds into the recording.
    case to(Int)
    /// Back (negative) or ahead by this many seconds.
    case by(Int)
    /// To what's just been recorded.
    case live

    private enum Keys: String, CodingKey {
        case to, by, live
    }

    /// `{"to": s}`, `{"by": ±s}` or `{"live": true}`.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .to(let seconds): try c.encode(seconds, forKey: .to)
        case .by(let seconds): try c.encode(seconds, forKey: .by)
        case .live: try c.encode(true, forKey: .live)
        }
    }
}

/// The skip buttons.
public enum ReplaySkip: Int, CaseIterable, Sendable, Identifiable {
    case back5Minutes = -300
    case back30Seconds = -30
    case ahead30Seconds = 30
    case ahead5Minutes = 300

    public var id: Int { rawValue }

    public var seek: ReplaySeek { .by(rawValue) }

    /// Paul's TV's order: the small skips first, two by two.
    public static let familyOrder: [ReplaySkip] = [.back30Seconds, .ahead30Seconds, .back5Minutes, .ahead5Minutes]

    /// "Back 30 seconds", "Ahead 5 minutes".
    public var label: String {
        switch self {
        case .back5Minutes: "Back 5 minutes"
        case .back30Seconds: "Back 30 seconds"
        case .ahead30Seconds: "Ahead 30 seconds"
        case .ahead5Minutes: "Ahead 5 minutes"
        }
    }

    /// Treasurr's short buttons: "−5 min", "+30 s".
    public var shortLabel: String {
        switch self {
        case .back5Minutes: "−5 min"
        case .back30Seconds: "−30 s"
        case .ahead30Seconds: "+30 s"
        case .ahead5Minutes: "+5 min"
        }
    }

    /// An SF Symbol.
    public var symbol: String {
        switch self {
        case .back5Minutes: "backward.fill"
        case .back30Seconds: "gobackward.30"
        case .ahead30Seconds: "goforward.30"
        case .ahead5Minutes: "forward.fill"
        }
    }
}

// MARK: - Endpoints

extension APIClient {
    /// Recordings in progress and the TVs on their Replay channels (`read`),
    /// raw too, for the cache.
    public func replay() async throws -> (ReplayList, Data) {
        let data = try await fetch("/v1/replay")
        return (try Self.decode(ReplayList.self, from: data), data)
    }

    /// Moves a recording's Replay channel (`admin`). The recording as it is
    /// after the move.
    @discardableResult
    public func seekReplay(id: String, _ seek: ReplaySeek) async throws -> ReplayRecording {
        let data = try await fetch(
            "/v1/replay/\(Self.escape(id))/seek", method: "POST", body: try JSONEncoder().encode(seek))
        return try Self.decode(ReplayRecording.self, from: data)
    }

    /// As `replay()`, for a family device: `viewers` are the person's own TVs.
    public func familyReplay() async throws -> (ReplayList, Data) {
        let data = try await fetch("/v1/family/replay")
        return (try Self.decode(ReplayList.self, from: data), data)
    }

    /// As `seekReplay`, while one of the person's own TVs is on that Replay channel.
    @discardableResult
    public func familySeekReplay(id: String, _ seek: ReplaySeek) async throws -> ReplayRecording {
        let data = try await fetch(
            "/v1/family/replay/\(Self.escape(id))/seek", method: "POST", body: try JSONEncoder().encode(seek))
        return try Self.decode(ReplayRecording.self, from: data)
    }
}
