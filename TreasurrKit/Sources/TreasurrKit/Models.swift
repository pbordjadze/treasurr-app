import Foundation

// Shapes from treasurr-api/docs/API.md. Field names match the JSON exactly.
// Collections are @OrEmpty because the gateway may send them as null.

// MARK: - Dashboard

public struct Dashboard: Decodable, Sendable {
    public let asOf: Date
    public let stale: Bool
    @OrEmpty public var freshness: [String: Freshness]
    @OrEmpty public var services: [ServiceStatus]
    public let servicesUp: Int
    public let servicesTotal: Int
    public let transfer: Transfer?
    public let queue: Queue?
    @OrEmpty public var streams: [NowPlaying]
    /// Set only while someone is on Live TV.
    public let liveTV: LiveTVNow?
    public let disk: Disk?
    @OrEmpty public var recentlyAdded: [RecentItem]
    @OrEmpty public var highlights: [Highlight]

    /// Whether the collector behind a section (`transfer`, `streams`, `queue`,
    /// `services`, `disk`, `recent`, …) last failed or is overdue.
    public func isStale(_ section: String) -> Bool {
        freshness[section]?.stale ?? false
    }

    public var downServices: [ServiceStatus] {
        services.filter { !$0.up }
    }
}

public struct Freshness: Decodable, Sendable, Hashable {
    public let asOf: Date
    public let stale: Bool
}

public struct ServiceStatus: Decodable, Sendable, Hashable, Identifiable {
    public let name: String
    public let up: Bool
    /// `up`, `down`, `pending` or `maintenance`.
    public let status: String
    public let responseMs: Double?
    public let since: Date?
    public let uptime24h: Double?
    public let uptime7d: Double?
    public let uptime30d: Double?

    public var id: String { name }
}

public struct Transfer: Decodable, Sendable, Hashable {
    public let downBps: Int64
    public let upBps: Int64
    public let active: Int
    public let downloading: Int
}

public struct Queue: Decodable, Sendable, Hashable {
    public let total: Int
    public let downloading: Int
    public let importing: Int
    @OrEmpty public var items: [QueueItem]
}

public struct QueueItem: Decodable, Sendable, Hashable, Identifiable {
    /// `radarr` or `sonarr`.
    public let app: String
    public let title: String
    public let subtitle: String?
    public let status: String
    public let state: String
    public let progress: Double
    /// `hh:mm:ss` as the Arrs report it.
    public let timeLeft: String?
    public let poster: String?
    /// The movie's or series' id in `app`.
    public let arrId: Int?
    public let mediaType: String?
    public let tmdbId: Int?

    public var id: String { "\(app)|\(title)|\(subtitle ?? "")" }
    public var media: MediaRef? { MediaRef(mediaType, tmdbId) }
}

public struct NowPlaying: Decodable, Sendable, Hashable, Identifiable {
    public let user: String
    public let title: String
    public let subtitle: String?
    public let progress: Double
    public let paused: Bool
    public let device: String
    public let poster: String?
    /// `directPlay`, `directStream` (remux) or `transcode`.
    public let playMethod: String?
    /// Plain-language reasons, only while transcoding.
    @OrEmpty public var transcodeReasons: [String]
    /// Live TV: then `title` is the programme (or the channel without a guide
    /// entry), `subtitle` the channel, `poster` its logo.
    public let live: LiveInfo?

    public var id: String { "\(user)|\(device)|\(live?.channel ?? title)|\(live == nil ? subtitle ?? "" : "")" }
}

public struct LiveInfo: Decodable, Sendable, Hashable {
    public let channel: String
    public let start: Date?
    public let end: Date?
    /// A Treasurr Replay channel (playout), not the provider.
    public let replay: Bool?
}

/// The provider's Live TV streams while anyone watches (gateway API.md).
public struct LiveTVNow: Decodable, Sendable, Hashable {
    /// How many channels Jellyfin may open at once; 0 when unknown.
    public let streams: Int
    /// Provider channels open now. Anyone can join these.
    @OrEmpty public var channels: [String]

    /// Whether a channel not already open can start.
    public var canStartAnother: Bool? {
        streams > 0 ? channels.count < streams : nil
    }
}

public struct Disk: Decodable, Sendable, Hashable {
    public let usedBytes: Int64
    public let limitBytes: Int64
    public let ratio: Double

    public var freeBytes: Int64 { max(limitBytes - usedBytes, 0) }
}

public struct RecentItem: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    /// `movie` or `series`.
    public let kind: String
    public let subtitle: String?
    public let added: Date
    public let poster: String?
    public let mediaType: String?
    public let tmdbId: Int?

    public var media: MediaRef? { MediaRef(mediaType, tmdbId) }
}

public struct Highlight: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let label: String
    public let value: String
    public let detail: String?
    /// An SF Symbol name.
    public let icon: String
    public let poster: String?
}

// MARK: - Stats

/// Every `/v1/stats/{name}` response: the data plus how fresh it is.
public struct Envelope<T: Decodable & Sendable>: Decodable, Sendable {
    public let asOf: Date
    public let stale: Bool
    public let data: T

    private enum CodingKeys: String, CodingKey {
        case asOf, stale, data
    }

    public init(asOf: Date, stale: Bool, data: T) {
        self.asOf = asOf
        self.stale = stale
        self.data = data
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        asOf = try container.decode(Date.self, forKey: .asOf)
        stale = try container.decodeIfPresent(Bool.self, forKey: .stale) ?? false
        // A list stat with nothing in it (e.g. no movies watched this week) can be null.
        let isNull = (try? container.decodeNil(forKey: .data)) ?? true
        if isNull, let empty = T.self as? any EmptyDefault.Type, let value = empty.init() as? T {
            data = value
        } else {
            data = try container.decode(T.self, forKey: .data)
        }
    }
}

public enum StatRange: String, CaseIterable, Sendable, Identifiable {
    case week = "7d"
    case month = "30d"
    case quarter = "90d"
    case all

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .week: "7 days"
        case .month: "30 days"
        case .quarter: "90 days"
        case .all: "All time"
        }
    }

    public var shortLabel: String {
        switch self {
        case .week: "7D"
        case .month: "30D"
        case .quarter: "90D"
        case .all: "All"
        }
    }
}

/// One chart point: a day key and a value.
public struct Point: Decodable, Sendable, Hashable, Identifiable {
    public let x: String
    public let y: Double

    public init(x: String, y: Double) {
        self.x = x
        self.y = y
    }

    public var id: String { x }

    /// Noon on the day `x` names, or the epoch if `x` isn't a day key.
    public var date: Date {
        GatewayDay.parse(x) ?? Date(timeIntervalSince1970: 0)
    }
}

public struct Ranked: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let hours: Double
    public let plays: Int
    public let poster: String?
    /// Top shows and movies only, once the gateway has fetched them.
    public let mediaType: String?
    public let tmdbId: Int?

    public var media: MediaRef? { MediaRef(mediaType, tmdbId) }
}

public struct WatchSeries: Decodable, Sendable, Hashable {
    public let range: String
    /// Hours watched per day; every day in the range is present.
    @OrEmpty public var days: [Point]
    public let totalHours: Double
    public let plays: Int
}

public struct Heatmap: Decodable, Sendable, Hashable {
    public let range: String
    /// `Mon` … `Sun`.
    @OrEmpty public var rows: [String]
    /// Hours watched, 7 rows × 24 hours.
    @OrEmpty public var hours: [[Double]]

    public var maxValue: Double {
        hours.flatMap { $0 }.max() ?? 0
    }
}

public struct Streaks: Decodable, Sendable, Hashable {
    public let current: Int
    public let longest: Int
    public let longestStart: String?
    public let longestEnd: String?
    public let minMinutes: Int
    public let watchedToday: Bool
}

public struct LibraryStats: Decodable, Sendable, Hashable {
    public let movies: Int
    public let series: Int
    public let episodes: Int
    public let bytes: Int64
    public let movieBytes: Int64
    public let seriesBytes: Int64
    public let runtimeHours: Double
    public let movieHours: Double
    public let seriesHours: Double
    public let daysOfContent: Double
    public let moviesWanted: Int
}

public struct Growth: Decodable, Sendable, Hashable {
    @OrEmpty public var bytes: [Point]
    @OrEmpty public var movies: [Point]
    @OrEmpty public var episodes: [Point]
}

public struct UpcomingItem: Decodable, Sendable, Hashable, Identifiable {
    public let app: String
    public let title: String
    public let subtitle: String?
    public let date: Date
    /// `episode`, `digital`, `physical` or `cinema`.
    public let kind: String
    public let hasFile: Bool
    public let poster: String?
    /// The movie's or series' id in `app`.
    public let arrId: Int?
    public let mediaType: String?
    public let tmdbId: Int?

    public var id: String { "\(app)|\(title)|\(subtitle ?? "")|\(date.timeIntervalSince1970)" }
    public var media: MediaRef? { MediaRef(mediaType, tmdbId) }
}

/// A finished play from `/v1/stats/plays`, newest first: "recently watched".
/// Plays show up once they stop, within about 10 minutes.
public struct RecentPlay: Decodable, Sendable, Hashable, Identifiable {
    public let user: String
    /// The show for episodes, with `subtitle` like `S02E05 · Name`.
    public let title: String
    public let subtitle: String?
    /// `movie`, `episode` or `other` (e.g. since deleted from the library).
    public let kind: String
    public let start: Date
    /// Start to stop, capped at the runtime.
    public let minutes: Int
    public let poster: String?
    public let mediaType: String?
    public let tmdbId: Int?

    public var id: String { "\(user)|\(title)|\(subtitle ?? "")|\(start.timeIntervalSince1970)" }
    public var media: MediaRef? { MediaRef(mediaType, tmdbId) }
    public var end: Date { start.addingTimeInterval(TimeInterval(minutes * 60)) }
}

/// `/v1/stats/suggestions`: titles to request, from what's watched here (gateway D20).
public struct Suggestions: Decodable, Sendable, Hashable {
    /// The most-watched titles the suggestions come from.
    @OrEmpty public var seeds: [Ranked]
    /// Best first, up to 30.
    @OrEmpty public var results: [Suggestion]
}

/// A suggested title: a Seerr search result plus the watched titles that led to it.
public struct Suggestion: Decodable, Sendable, Hashable, Identifiable {
    public let result: SeerrResult
    /// Strongest first, up to 3.
    public let because: [String]

    private enum CodingKeys: String, CodingKey {
        case because
    }

    public init(from decoder: any Decoder) throws {
        result = try SeerrResult(from: decoder)
        because = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent([String].self, forKey: .because) ?? []
    }

    public var id: String { result.id }

    /// "Because you watched Heat and Billions".
    public var reason: String? {
        guard let last = because.last else { return nil }
        let names = because.count == 1 ? last : because.dropLast().joined(separator: ", ") + " and " + last
        return "Because you watched \(names)"
    }
}

/// Which title an item is, for opening Seerr's detail (`APIClient.seerrDetail`).
/// Gateway items carry it when their source knows the TMDB id.
public struct MediaRef: Sendable, Hashable {
    public let kind: MediaKind
    public let tmdbId: Int

    public init(kind: MediaKind, tmdbId: Int) {
        self.kind = kind
        self.tmdbId = tmdbId
    }

    init?(_ mediaType: String?, _ tmdbId: Int?) {
        guard let mediaType, let kind = MediaKind(rawValue: mediaType), let tmdbId, tmdbId > 0 else { return nil }
        self.init(kind: kind, tmdbId: tmdbId)
    }
}

public struct TorrentStats: Decodable, Sendable, Hashable {
    public let summary: TorrentSummary
    /// Bytes uploaded per day.
    @OrEmpty public var uploadPerDay: [Point]
}

public struct TorrentSummary: Decodable, Sendable, Hashable {
    public let alltimeUploadBytes: Int64
    public let alltimeDownloadBytes: Int64
    public let ratio: Double
    public let count: Int
    /// `seeding`, `downloading`, `paused`, `error`, `other`; zero counts are omitted.
    @OrEmpty public var byState: [String: Int]
    public let uploadTodayBytes: Int64
}

public struct DiskStats: Decodable, Sendable, Hashable {
    public let current: Disk?
    /// Bytes used per day.
    @OrEmpty public var days: [Point]
}

public struct UptimeStats: Decodable, Sendable, Hashable {
    @OrEmpty public var services: [ServiceStatus]
    @OrEmpty public var incidents: [Incident]
}

public struct Incident: Decodable, Sendable, Hashable, Identifiable {
    public let monitor: String
    public let start: Date
    /// Missing while the incident is ongoing.
    public let end: Date?

    public var id: String { "\(monitor)|\(start.timeIntervalSince1970)" }
}

/// How things were played (`/v1/stats/playback`), sampled from live sessions.
public struct PlaybackStats: Decodable, Sendable, Hashable {
    public let range: String
    /// The first sampled day; nil until anything has been played since sampling began.
    public let since: String?
    public let totals: PlaybackTotals
    @OrEmpty public var days: [PlaybackDay]
    @OrEmpty public var reasons: [TranscodeReason]
    @OrEmpty public var clients: [PlaybackClient]
    @OrEmpty public var titles: [TranscodedTitle]
}

public struct PlaybackTotals: Decodable, Sendable, Hashable {
    public let directPlayHours: Double
    public let directStreamHours: Double
    public let transcodeHours: Double
    /// The expensive part of transcoding: video re-encoded.
    public let videoTranscodeHours: Double
    /// Transcode time over all playback time, 0–1.
    public let transcodeShare: Double

    public var totalHours: Double { directPlayHours + directStreamHours + transcodeHours }
}

/// One day, in hours per method.
public struct PlaybackDay: Decodable, Sendable, Hashable, Identifiable {
    public let x: String
    public let directPlay: Double
    public let directStream: Double
    public let transcode: Double

    public var id: String { x }
    public var date: Date { GatewayDay.parse(x) ?? Date(timeIntervalSince1970: 0) }
}

public struct TranscodeReason: Decodable, Sendable, Hashable, Identifiable {
    public let reason: String
    public let label: String
    public let hours: Double

    public var id: String { reason }
}

public struct PlaybackClient: Decodable, Sendable, Hashable, Identifiable {
    public let client: String
    public let hours: Double
    public let transcodeHours: Double

    public var id: String { client }
}

public struct TranscodedTitle: Decodable, Sendable, Hashable, Identifiable {
    public let title: String
    public let hours: Double

    public var id: String { title }
}

// MARK: - Notes

/// An idea noted in the app for the next working session. Saving one only
/// stores it on the server; `done` and `outcome` are set from the server.
public struct Note: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let time: Date
    public let device: String?
    public let deviceName: String?
    public let text: String
    /// Where it was written from: `home`, `stats`, `requests`, `activity`, `settings`.
    public let screen: String?
    public let appVersion: String?
    public let done: Date?
    public let outcome: String?

    /// The gateway's limit, counted in Unicode scalars.
    public static let maxLength = 2000
}

struct NoteList: Decodable, Sendable {
    @OrEmpty var notes: [Note]
}

// MARK: - Devices and pairing

public struct Me: Decodable, Sendable, Hashable {
    public let id: String
    public let name: String
    @OrEmpty public var scopes: [String]
    public let createdAt: Date
}

public struct DeviceInfo: Codable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let scopes: [String]

    public init(id: String, name: String, scopes: [String]) {
        self.id = id
        self.name = name
        self.scopes = scopes
    }
}

public struct PairResult: Decodable, Sendable {
    public let token: String
    public let baseUrl: String
    public let device: DeviceInfo
}

public struct Health: Decodable, Sendable, Hashable {
    public let status: String
    public let version: String?
}

extension Optional where Wrapped == String {
    /// The string, or nil if it's missing or empty. Gateway posters can be `""`.
    public var nonEmpty: String? {
        switch self {
        case .some(let value) where !value.isEmpty: value
        default: nil
        }
    }
}

// MARK: - Live TV channel requests

/// A family member's request for a Live TV channel (gateway D21). They ask on the
/// TV requests page; Paul answers here and sets the channel up by hand.
public struct ChannelRequest: Decodable, Sendable, Hashable, Identifiable {
    public enum Status: String, Decodable, Sendable, CaseIterable {
        /// Waiting for an answer.
        case pending
        /// Being set up.
        case approved
        /// On Jellyfin.
        case added
        case declined
        /// The requester took it back.
        case withdrawn
        case unknown

        public init(from decoder: any Decoder) throws {
            self = Status(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }

        /// Pending or approved: still to do.
        public var isOpen: Bool { self == .pending || self == .approved }
    }

    public let id: String
    public let created: Date
    public let updated: Date
    /// The requester's Jellyfin account.
    public let userId: String
    public let userName: String
    /// As asked for, or the provider's exact name when picked from the list.
    public let channel: String
    /// The provider's stream id, when picked from the list.
    public let streamId: String?
    public let group: String?
    public let note: String?
    public let status: Status
    /// Paul's answer, shown to the requester.
    public let reply: String?

    /// A `selection.txt` rule matching exactly this name, when it came from the list.
    public var selectionRule: String? {
        guard streamId != nil else { return nil }
        return "^" + Self.regexEscaped(channel) + "$"
    }

    static func regexEscaped(_ s: String) -> String {
        var out = ""
        for c in s {
            if "\\.+*?()|[]{}^$".contains(c) { out.append("\\") }
            out.append(c)
        }
        return out
    }

    /// The gateway's limit on `reply`.
    public static let maxReply = 500
}

public struct ChannelRequestList: Decodable, Sendable, Hashable {
    @OrEmpty public var requests: [ChannelRequest]
    public let pending: Int
}

/// A channel from the provider's list (`GET /v1/channels/search`).
public struct ChannelEntry: Decodable, Sendable, Hashable, Identifiable {
    /// The provider's stream id.
    public let id: String
    public let name: String
    public let group: String?
    /// Jellyfin's playlist has it already.
    public let onJellyfin: Bool

    /// The `selection.txt` rule matching exactly this channel (`^name$`, escaped).
    public var selectionRule: String { "^" + ChannelRequest.regexEscaped(name) + "$" }
}

struct ChannelSearch: Decodable, Sendable {
    @OrEmpty var channels: [ChannelEntry]
}
