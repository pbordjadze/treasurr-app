import Foundation

// The family app, Paul's TV (gateway D22): joining, and the shapes of
// `/v1/family/*`. Treasurr uses the owner's side (people, invites, the Live TV
// helper's reports).

// MARK: - Joining

/// An invite to Paul's TV, from a QR code or a link. Two forms:
/// `https://host/treasurr/join/<code>` (what the QR code holds; the Camera app
/// opens it as a web page) and `paulstv://join?url=<base>&code=<code>` (that
/// page's button, which opens the app).
public struct FamilyInvite: Equatable, Sendable, Identifiable {
    public let baseURL: URL
    public let code: String

    public var id: String { baseURL.absoluteString + "#" + code }

    public init(baseURL: URL, code: String) {
        self.baseURL = baseURL
        self.code = code
    }

    public init?(url: URL) {
        switch url.scheme?.lowercased() {
        case "paulstv":
            guard url.host()?.lowercased() == "join",
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  let server = items.first(where: { $0.name == "url" })?.value,
                  let base = PairingLink.validBaseURL(server),
                  let raw = items.first(where: { $0.name == "code" })?.value,
                  let code = Self.normalizeCode(raw)
            else { return nil }
            self.init(baseURL: base, code: code)
        case "https":
            // …/join/<code>: the base is everything before /join/.
            let parts = url.path().split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count >= 2, parts[parts.count - 2] == "join",
                  let code = Self.normalizeCode(String(parts[parts.count - 1])),
                  var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            else { return nil }
            components.path = parts.dropLast(2).joined(separator: "/")
            components.query = nil
            components.fragment = nil
            guard let text = components.string, let base = PairingLink.validBaseURL(text) else { return nil }
            self.init(baseURL: base, code: code)
        default:
            return nil
        }
    }

    /// A scanned QR code or pasted link.
    public init?(scanned: String) {
        guard let url = URL(string: scanned.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(url: url)
    }

    /// Codes are 26 characters of lowercase base32; case, dashes and spaces
    /// don't matter.
    public static func normalizeCode(_ raw: String) -> String? {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz234567")
        let cleaned = raw.lowercased().filter { $0 != "-" && !$0.isWhitespace }
        guard cleaned.count == 26, cleaned.allSatisfy({ allowed.contains($0) }) else { return nil }
        return cleaned
    }
}

public struct FamilyPerson: Codable, Sendable, Hashable {
    public let id: String?
    public let name: String

    public init(id: String?, name: String) {
        self.id = id
        self.name = name
    }

    /// "Mom" from "Mom", "Jane" from "Jane Smith".
    public var firstName: String {
        name.split(separator: " ").first.map(String.init) ?? name
    }
}

/// Who an invite is for, before joining.
public struct FamilyInvitePreview: Decodable, Sendable, Hashable {
    public let person: FamilyPerson
    public let expires: Date?
}

public struct FamilyJoinResult: Decodable, Sendable {
    public struct Device: Codable, Sendable, Hashable {
        public let id: String
        public let name: String
    }

    public let token: String
    public let person: FamilyPerson
    public let device: Device
}

/// What the family app keeps in the Keychain once someone has joined: the
/// server they joined, the device token, and who they are.
public struct FamilyAccount: Codable, Sendable, Equatable {
    public let baseURL: URL
    public let token: String
    public let person: FamilyPerson
    public let device: FamilyJoinResult.Device
    public let joined: Date

    public init(baseURL: URL, token: String, person: FamilyPerson, device: FamilyJoinResult.Device, joined: Date = .now) {
        self.baseURL = baseURL
        self.token = token
        self.person = person
        self.device = device
        self.joined = joined
    }

    public init(baseURL: URL, _ result: FamilyJoinResult) {
        self.init(baseURL: baseURL, token: result.token, person: result.person, device: result.device)
    }
}

public struct FamilyMe: Codable, Sendable, Hashable {
    public let person: FamilyPerson
    public let liveTV: Bool
    /// False until Seerr has an account for them: they can look, not ask.
    public let canRequest: Bool
}

// MARK: - Titles and requests

/// Where a title stands, as the family app says it.
public struct FamilyStatus: Codable, Sendable, Hashable {
    public enum Stage: String, Codable, Sendable {
        case none, waiting, approved, downloading, partial, ready, declined, failed, unavailable
        case unknown

        public init(from decoder: any Decoder) throws {
            self = Stage(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public let stage: Stage
    /// 0–1 while downloading.
    public let progress: Double?

    public init(stage: Stage, progress: Double? = nil) {
        self.stage = stage
        self.progress = progress
    }

    /// Plain words: "Waiting for Paul", "Downloading · 45%", "Ready to watch".
    public var label: String {
        switch stage {
        case .none: "Not here yet"
        case .waiting: "Waiting for Paul"
        case .approved: "On its way"
        case .downloading: progress.map { "Downloading · \(Format.wholePercent($0))%" } ?? "Downloading"
        case .partial: "Some episodes are ready"
        case .ready: "Ready to watch"
        case .declined: "Paul said no this time"
        case .failed: "Hit a snag"
        case .unavailable: "Not available"
        case .unknown: "On its way"
        }
    }

    /// A sentence for the title sheet, under the status.
    public var explanation: String {
        switch stage {
        case .none: "It isn't on Paul's TV yet."
        case .waiting: "You asked for this. Paul will take a look soon."
        case .approved, .unknown: "It's coming. Your home screen will say when it's ready to watch."
        case .downloading: "It's downloading now. Your home screen will say when it's ready to watch."
        case .partial: "Some of it is ready to watch on Paul's TV. Open Jellyfin on your TV."
        case .ready: "Ready to watch on Paul's TV. Open Jellyfin on your TV."
        case .declined: "Paul said no to this one this time."
        case .failed: "Something went wrong getting this. Paul can see it in his app."
        case .unavailable: "This one can't be added right now."
        }
    }

    /// Still on its way (not ready, declined or available to ask for).
    public var isOnItsWay: Bool {
        [.waiting, .approved, .downloading, .partial, .failed, .unknown].contains(stage)
    }

    public var isReady: Bool { stage == .ready || stage == .partial }

    /// For sorting: ready first, then what's moving, then the rest.
    public var order: Int {
        switch stage {
        case .ready, .partial: 0
        case .downloading: 1
        case .approved, .unknown: 2
        case .waiting: 3
        case .failed: 4
        case .declined, .none, .unavailable: 5
        }
    }
}

/// `poster` is a TMDB path (`/abc.jpg`) or, for the library's own titles, a
/// gateway image path (`/v1/img/…`).
private func familyPosterURL(_ poster: String?, small: Bool) -> String? {
    guard let poster, !poster.isEmpty else { return nil }
    if poster.hasPrefix("/v1/") { return poster }
    return small ? TMDB.smallPoster(poster) : TMDB.poster(poster)
}

public struct FamilyTitle: Codable, Sendable, Hashable, Identifiable {
    public let kind: MediaKind
    public let tmdbId: Int
    public let title: String
    public let year: String?
    public let poster: String?
    public let overview: String?
    public let status: FamilyStatus

    public init(
        kind: MediaKind, tmdbId: Int, title: String, year: String? = nil, poster: String? = nil,
        overview: String? = nil, status: FamilyStatus
    ) {
        self.kind = kind
        self.tmdbId = tmdbId
        self.title = title
        self.year = year
        self.poster = poster
        self.overview = overview
        self.status = status
    }

    public var id: String { MediaSummary.key(kind, tmdbId) }
    public var posterURL: String? { familyPosterURL(poster, small: false) }
    public var smallPosterURL: String? { familyPosterURL(poster, small: true) }

    /// The same title with a new status (after asking for it).
    func with(_ status: FamilyStatus) -> FamilyTitle {
        FamilyTitle(kind: kind, tmdbId: tmdbId, title: title, year: year, poster: poster, overview: overview, status: status)
    }
}

public struct FamilyTitleDetail: Decodable, Sendable, Hashable {
    public let kind: MediaKind
    public let tmdbId: Int
    public let title: String
    public let year: String?
    public let poster: String?
    public let overview: String?
    public let status: FamilyStatus
    public let backdrop: String?
    public let tagline: String?
    @OrEmpty public var genres: [String]
    public let rating: Double?
    /// Minutes (movies).
    public let runtime: Int?
    /// How many seasons (shows).
    public let seasons: Int?
    /// `2026-12-05`, while it isn't out yet.
    public let releaseDate: String?
    public let requestedByYou: Bool

    public var posterURL: String? { familyPosterURL(poster, small: false) }
    public var backdropURL: String? { TMDB.backdrop(backdrop) }

    /// The title as a list shows it.
    public var asTitle: FamilyTitle {
        FamilyTitle(kind: kind, tmdbId: tmdbId, title: title, year: year, poster: poster, overview: overview, status: status)
    }

    /// "1995 · Movie · 2 h 50 min", "2016 · Show · 7 seasons".
    public var facts: String {
        var parts: [String] = []
        if let year { parts.append(year) }
        parts.append(kind.label)
        if let runtime, runtime > 0 {
            parts.append(runtime >= 60 ? "\(runtime / 60) h \(runtime % 60) min" : "\(runtime) min")
        }
        if let seasons, seasons > 0 { parts.append(seasons == 1 ? "1 season" : "\(seasons) seasons") }
        return parts.joined(separator: " · ")
    }

    /// When it comes out, if it isn't out yet: "Comes out December 5".
    public var comesOut: String? {
        guard let releaseDate, let date = GatewayDay.parse(releaseDate) else { return nil }
        return "Comes out " + date.formatted(.dateTime.month(.wide).day())
    }
}

public struct FamilyRequest: Codable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let kind: MediaKind
    public let tmdbId: Int
    public let title: String
    public let year: String?
    public let poster: String?
    public let created: Date
    /// "All seasons", "Season 3", "Seasons 1–3" for shows.
    public let seasons: String?
    public let status: FamilyStatus

    public var posterURL: String? { familyPosterURL(poster, small: false) }
    public var smallPosterURL: String? { familyPosterURL(poster, small: true) }
    public var displayTitle: String { title.isEmpty ? "Something you asked for" : title }

    /// The request as a title, for opening its sheet.
    public var asTitle: FamilyTitle {
        FamilyTitle(kind: kind, tmdbId: tmdbId, title: displayTitle, year: year, poster: poster, status: status)
    }
}

/// `GET /v1/family/home`. `requests` is nil when Seerr didn't answer: keep
/// showing the last ones.
public struct FamilyHome: Decodable, Sendable {
    public let requests: [FamilyRequest]?
    @OrEmpty public var picks: [FamilyTitle]
    @OrEmpty public var new: [FamilyTitle]
}

public enum FamilySeasons: String, Sendable {
    /// Every season not there or asked for yet.
    case all
    /// Just the newest season.
    case latest
}

// MARK: - The Live TV helper

public enum LiveTVProblem: String, CaseIterable, Sendable, Identifiable {
    case slow, buffering, quality, wontplay, other

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .slow: "Slow to start"
        case .buffering: "Keeps stopping"
        case .quality: "Looks bad"
        case .wontplay: "Won't play"
        case .other: "Something else"
        }
    }

    public var symbol: String {
        switch self {
        case .slow: "tortoise.fill"
        case .buffering: "pause.circle.fill"
        case .quality: "sparkles.tv"
        case .wontplay: "xmark.circle.fill"
        case .other: "questionmark.circle.fill"
        }
    }
}

/// A check as the person who asked sees it.
public struct FamilyHelpCheck: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    /// `checking`, `done` or `failed`.
    public let status: String
    public let message: String?
    public let fixed: Bool
    public let created: Date
    public let finished: Date?

    public var isChecking: Bool { status == "checking" }
}

/// A check as Paul sees it (`GET /v1/livetv/help`).
public struct HelperReport: Decodable, Sendable, Hashable, Identifiable {
    public struct Action: Decodable, Sendable, Hashable {
        public let name: String
        public let ok: Bool
        public let detail: String

        /// "Restarted their stream", "Rebuilt the channel list".
        public var label: String {
            switch name {
            case "restart_stream": ok ? "Restarted their stream" : "Didn't restart their stream"
            case "refresh_channels": ok ? "Rebuilt the channel list" : "Didn't rebuild the channel list"
            default: name
            }
        }
    }

    public let id: String
    public let person: FamilyPerson
    public let problem: String
    public let note: String?
    public let status: String
    public let created: Date
    public let finished: Date?
    public let summary: String?
    public let likelyCause: String?
    @OrEmpty public var findings: [String]
    @OrEmpty public var actions: [Action]
    @OrEmpty public var suggestions: [String]
    public let message: String?
    public let fixed: Bool
    public let error: String?

    public var problemLabel: String { LiveTVProblem(rawValue: problem)?.label ?? problem }
}

public struct HelperReportList: Decodable, Sendable {
    @OrEmpty public var reports: [HelperReport]
}

// MARK: - Paul's side

/// A Jellyfin account, as the family screen in Treasurr lists it.
public struct FamilyPersonInfo: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let liveTV: Bool
    /// Allowed to sign in from outside the home (invites need it).
    public let remote: Bool
    /// Seerr has an account for them (requests need it).
    public let seerr: Bool
    public let devices: Int
}

public struct FamilyPeople: Decodable, Sendable {
    @OrEmpty public var people: [FamilyPersonInfo]
}

public struct FamilyInviteLink: Decodable, Sendable, Hashable, Identifiable {
    public let code: String
    /// `https://…/join/<code>`: what the QR code holds.
    public let url: String
    /// `paulstv://join?…`: opens the app directly.
    public let appUrl: String
    public let expires: Date
    public let person: FamilyPerson

    public var id: String { code }
}

// MARK: - Calls

struct FamilyResults: Decodable, Sendable {
    @OrEmpty var results: [FamilyTitle]
}

struct FamilyRequestList: Decodable, Sendable {
    @OrEmpty var requests: [FamilyRequest]
}

extension APIClient {
    // Joining: a client without a token.

    public func familyInvitePreview(code: String) async throws -> FamilyInvitePreview {
        try await get("/v1/family/join/\(Self.escape(code))")
    }

    /// `deviceName` nil lets the gateway call it "{name}'s phone".
    public func familyJoin(code: String, deviceName: String? = nil) async throws -> FamilyJoinResult {
        var body = ["code": code]
        if let deviceName { body["deviceName"] = deviceName }
        return try Self.decode(
            FamilyJoinResult.self, from: try await fetch("/v1/family/join", method: "POST", body: try JSONEncoder().encode(body)))
    }

    public func familySignIn(username: String, password: String, deviceName: String? = nil) async throws -> FamilyJoinResult {
        var body = ["username": username, "password": password]
        if let deviceName { body["deviceName"] = deviceName }
        return try Self.decode(
            FamilyJoinResult.self, from: try await fetch("/v1/family/signin", method: "POST", body: try JSONEncoder().encode(body)))
    }

    // A family device.

    /// Revokes this device's token on the gateway.
    public func familySignOut() async throws {
        _ = try await fetch("/v1/family/signout", method: "POST")
    }

    public func familyMe() async throws -> (FamilyMe, Data) {
        let data = try await fetch("/v1/family/me")
        return (try Self.decode(FamilyMe.self, from: data), data)
    }

    public func familyHome() async throws -> (FamilyHome, Data) {
        let data = try await fetch("/v1/family/home")
        return (try Self.decode(FamilyHome.self, from: data), data)
    }

    public func familySearch(_ query: String) async throws -> [FamilyTitle] {
        let list: FamilyResults = try await get("/v1/family/search", query: ["q": query])
        return list.results
    }

    public func familyTitle(_ kind: MediaKind, _ tmdbId: Int) async throws -> FamilyTitleDetail {
        try await get("/v1/family/titles/\(kind.rawValue)/\(tmdbId)")
    }

    public func familyRequests() async throws -> [FamilyRequest] {
        let list: FamilyRequestList = try await get("/v1/family/requests")
        return list.requests
    }

    public func familyRequest(_ kind: MediaKind, _ tmdbId: Int, seasons: FamilySeasons = .all) async throws -> FamilyRequest {
        struct Body: Encodable {
            let kind: String
            let tmdbId: Int
            let seasons: String?
        }
        let body = try JSONEncoder().encode(Body(kind: kind.rawValue, tmdbId: tmdbId, seasons: kind == .tv ? seasons.rawValue : nil))
        return try Self.decode(FamilyRequest.self, from: try await fetch("/v1/family/requests", method: "POST", body: body))
    }

    public func familyChannels() async throws -> ([ChannelRequest], Data) {
        let data = try await fetch("/v1/family/channels")
        return (try Self.decode(FamilyChannelList.self, from: data).requests, data)
    }

    /// A channel picked from the provider's list.
    public func familyAskChannel(streamId: String, note: String?) async throws -> ChannelRequest {
        var body = ["streamId": streamId]
        if let note, !note.isEmpty { body["note"] = note }
        return try Self.decode(ChannelRequest.self, from: try await fetch("/v1/family/channels", method: "POST", body: try JSONEncoder().encode(body)))
    }

    /// A channel asked for by name.
    public func familyAskChannel(name: String, note: String?) async throws -> ChannelRequest {
        var body = ["channel": name]
        if let note, !note.isEmpty { body["note"] = note }
        return try Self.decode(ChannelRequest.self, from: try await fetch("/v1/family/channels", method: "POST", body: try JSONEncoder().encode(body)))
    }

    public func familyWithdrawChannel(id: String) async throws {
        _ = try await fetch("/v1/family/channels/\(Self.escape(id))/withdraw", method: "POST")
    }

    public func familySearchChannels(_ query: String) async throws -> [ChannelEntry] {
        let result: ChannelSearch = try await get("/v1/family/channels/search", query: ["q": query])
        return result.channels
    }

    public func familyHelp(_ problem: LiveTVProblem, note: String?) async throws -> FamilyHelpCheck {
        var body = ["problem": problem.rawValue]
        if let note, !note.isEmpty { body["note"] = note }
        return try Self.decode(FamilyHelpCheck.self, from: try await fetch("/v1/family/livetv/help", method: "POST", body: try JSONEncoder().encode(body)))
    }

    public func familyHelpCheck(id: String) async throws -> FamilyHelpCheck {
        try await get("/v1/family/livetv/help/\(Self.escape(id))")
    }

    // Paul's side.

    public func familyPeople() async throws -> (FamilyPeople, Data) {
        let data = try await fetch("/v1/family/people")
        return (try Self.decode(FamilyPeople.self, from: data), data)
    }

    public func createFamilyInvite(personId: String, hours: Int? = nil) async throws -> FamilyInviteLink {
        struct Body: Encodable {
            let personId: String
            let hours: Int?
        }
        let body = try JSONEncoder().encode(Body(personId: personId, hours: hours))
        return try Self.decode(FamilyInviteLink.self, from: try await fetch("/v1/family/invites", method: "POST", body: body))
    }

    public func helperReports() async throws -> (HelperReportList, Data) {
        let data = try await fetch("/v1/livetv/help")
        return (try Self.decode(HelperReportList.self, from: data), data)
    }
}

struct FamilyChannelList: Decodable, Sendable {
    @OrEmpty var requests: [ChannelRequest]
}

// MARK: - Plain words for errors

extension APIError {
    /// What the family app says when a call fails: plain words, no codes. The
    /// gateway's family routes write their messages for family members, so
    /// those are used as they are where they help.
    /// The symbol beside `familyMessage`: Wi-Fi only when it's the connection.
    public var familySymbol: String {
        if case .transport = self { return "wifi.exclamationmark" }
        return "exclamationmark.circle"
    }

    public var familyMessage: String {
        switch self {
        case .transport:
            return "Can't reach Paul's TV right now. Check your internet, then try again."
        case .decoding:
            return "This version of Paul's TV is out of date. Look for an update in TestFlight."
        case .invalidURL:
            return "That link doesn't look right. Ask Paul for a new one."
        case .server(let status, let code, let message):
            // The middleware's own messages ("missing or invalid device
            // token", "slow down") aren't for family members.
            let own = message.isEmpty || message.contains("token") || message == "slow down" ? nil : Self.sentence(message)
            switch code {
            case "unauthorized":
                return own ?? "You've been signed out. Sign in again to keep going."
            case "already_requested":
                return own ?? "It's already here or on its way."
            case "no_seerr_account":
                return "Paul still needs to finish setting you up. Let him know, then try again."
            case "account":
                // Joining with an account that's off, or a device whose account
                // is paused: the gateway says which.
                return own ?? "That account can't use Paul's TV right now. Ask Paul to check it."
            case "forbidden_scope":
                return own ?? "That isn't turned on for you. Ask Paul."
            case "rate_limited":
                return own ?? "That's a lot of tries in a short time. Wait a minute, then try again."
            case "bad_request":
                return own ?? "Something didn't work. Try again in a minute."
            case "not_found":
                return "Couldn't find that one."
            case "not_watching":
                // Watch while recording: a skip with none of their TVs on the
                // recording's Replay channel. The screen names the channel.
                return "Your TV isn't on the Replay channel right now."
            case "not_allowed":
                return "That didn't go through. You may have asked for a lot lately; check with Paul."
            default:
                return status >= 500 || code == "upstream_down"
                    ? "Paul's TV isn't answering right now. Try again in a minute."
                    : "Something didn't work. Try again in a minute."
            }
        }
    }

    /// "wrong username or password" → "Wrong username or password."
    static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return trimmed }
        let capitalized = first.uppercased() + trimmed.dropFirst()
        return capitalized.hasSuffix(".") || capitalized.hasSuffix("!") || capitalized.hasSuffix("?") ? capitalized : capitalized + "."
    }
}
