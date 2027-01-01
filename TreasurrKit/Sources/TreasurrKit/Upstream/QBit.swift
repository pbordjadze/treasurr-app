import Foundation

// qBittorrent 4.6 (`/v1/qbit/api/v2/...`). Tracker URLs and magnet trackers
// arrive scrubbed by the gateway; the app doesn't use them anyway.

public struct Torrent: Decodable, Sendable, Hashable, Identifiable {
    public let hash: String
    public let name: String
    public let size: Double?
    public let progress: Double
    public let dlspeed: Double
    public let upspeed: Double
    /// Seconds; 8640000 means "never".
    public let eta: Double?
    public let state: String
    public let ratio: Double?
    public let category: String?
    public let addedOn: Double?
    public let numSeeds: Int?
    public let numLeechs: Int?
    public let uploaded: Double?

    private enum CodingKeys: String, CodingKey {
        case hash, name, size, progress, dlspeed, upspeed, eta, state, ratio, category, uploaded
        case addedOn = "added_on"
        case numSeeds = "num_seeds"
        case numLeechs = "num_leechs"
    }

    public var id: String { hash }
    public var phase: TorrentPhase { TorrentPhase(state: state) }
    public var added: Date? { addedOn.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil } }

    /// qBittorrent 4.6 says paused; 5.x says stopped.
    public var isPaused: Bool {
        ["pausedUP", "pausedDL", "stoppedUP", "stoppedDL"].contains(state)
    }

    /// The actions that make sense right now, in menu order.
    public var actions: [TorrentAction] {
        var list: [TorrentAction] = isPaused ? [.resume] : [.pause]
        list.append(.recheck)
        if !isPaused, phase != .checking { list.append(.reannounce) }
        return list
    }

    /// "12m", "3h 5m"; nil when not downloading or unknown.
    public var etaLabel: String? {
        guard phase == .downloading, let eta, eta > 0, eta < 8_640_000 else { return nil }
        let seconds = Int(eta)
        if seconds >= 86_400 { return "\(seconds / 86_400)d \(seconds % 86_400 / 3600)h" }
        if seconds >= 3600 { return "\(seconds / 3600)h \(seconds % 3600 / 60)m" }
        if seconds >= 60 { return "\(seconds / 60)m" }
        return "\(seconds)s"
    }
}

public enum TorrentPhase: String, Sendable, Hashable {
    case downloading
    case seeding
    case paused
    case checking
    case queued
    case stalled
    case error
    case moving
    case other

    public init(state: String) {
        self = switch state {
        case "downloading", "forcedDL", "metaDL", "forcedMetaDL", "allocating": .downloading
        case "uploading", "forcedUP", "stalledUP": .seeding
        case "pausedUP", "pausedDL", "stoppedUP", "stoppedDL": .paused
        case "checkingUP", "checkingDL", "checkingResumeData": .checking
        case "queuedUP", "queuedDL": .queued
        case "stalledDL": .stalled
        case "error", "missingFiles": .error
        case "moving": .moving
        default: .other
        }
    }

    public var label: String {
        switch self {
        case .downloading: "Downloading"
        case .seeding: "Seeding"
        case .paused: "Paused"
        case .checking: "Checking"
        case .queued: "Queued"
        case .stalled: "Stalled"
        case .error: "Error"
        case .moving: "Moving"
        case .other: "Unknown"
        }
    }

    public var symbol: String {
        switch self {
        case .downloading: "arrow.down.circle.fill"
        case .seeding: "arrow.up.circle.fill"
        case .paused: "pause.circle.fill"
        case .checking: "arrow.triangle.2.circlepath.circle.fill"
        case .queued: "clock.fill"
        case .stalled: "exclamationmark.arrow.circlepath"
        case .error: "exclamationmark.triangle.fill"
        case .moving: "folder.fill"
        case .other: "questionmark.circle.fill"
        }
    }
}

/// qBittorrent's list filters (`torrents/info?filter=`).
public enum TorrentFilter: String, CaseIterable, Sendable, Identifiable {
    case all
    case active
    case downloading
    case seeding
    case paused
    case errored

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .all: "All"
        case .active: "Active"
        case .downloading: "Downloading"
        case .seeding: "Seeding"
        case .paused: "Paused"
        case .errored: "Errors"
        }
    }
}

/// The torrent actions the gateway allows, always for explicit hashes.
public enum TorrentAction: String, Sendable, CaseIterable {
    case pause
    case resume
    case recheck
    case reannounce

    public var label: String {
        switch self {
        case .pause: "Pause"
        case .resume: "Resume"
        case .recheck: "Recheck"
        case .reannounce: "Reannounce"
        }
    }

    public var symbol: String {
        switch self {
        case .pause: "pause.fill"
        case .resume: "play.fill"
        case .recheck: "arrow.clockwise.circle"
        case .reannounce: "dot.radiowaves.left.and.right"
        }
    }

    /// For the confirmation toast: "Paused", "Rechecking".
    public var done: String {
        switch self {
        case .pause: "Paused"
        case .resume: "Resumed"
        case .recheck: "Rechecking"
        case .reannounce: "Reannounced"
        }
    }

    /// The form body: `hashes=<hash>|<hash>`. Only 40-character hex hashes, lower
    /// case, at most 100, as the gateway requires; nil if none are valid.
    public static func body(hashes: [String]) -> Data? {
        let valid = hashes.map { $0.lowercased() }.filter { $0.count == 40 && $0.allSatisfy { $0.isASCII && $0.isHexDigit } }
        guard !valid.isEmpty, valid.count <= 100 else { return nil }
        return Data(("hashes=" + valid.joined(separator: "|")).utf8)
    }
}
