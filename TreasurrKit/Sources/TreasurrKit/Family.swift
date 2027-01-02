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

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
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
    /// How much they may still ask for, when there's a limit.
    public let limits: FamilyLimits?
}

/// "3 movies and 1 season a week", and what's left of it.
public struct FamilyLimits: Codable, Sendable, Hashable {
    public struct Limit: Codable, Sendable, Hashable {
        public let left: Int
        public let of: Int
        public let days: Int

        public init(left: Int, of: Int, days: Int) {
            self.left = left
            self.of = of
            self.days = days
        }

        /// "You can request 2 more movies this week."
        func sentence(_ one: String) -> String {
            let week = days == 7 ? " this week" : ""
            switch left {
            case ..<1:
                let what = of == 1 ? "1 \(one)" : "\(of) \(one)s"
                return "You've used your \(what)\(days == 7 ? " for this week" : ""). You can ask for more \(days == 7 ? "in a few days" : "later")."
            case 1: return "You can request 1 more \(one)\(week)."
            default: return "You can request \(left) more \(one)s\(week)."
            }
        }
    }

    public let movies: Limit?
    public let seasons: Limit?

    public init(movies: Limit?, seasons: Limit?) {
        self.movies = movies
        self.seasons = seasons
    }

    public func limit(for kind: MediaKind) -> Limit? { kind == .movie ? movies : seasons }

    /// Under the Request button. Nil without a limit.
    public func sentence(for kind: MediaKind) -> String? {
        limit(for: kind)?.sentence(kind == .movie ? "movie" : "season")
    }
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

    /// Under a poster, where there's room for a word: "Watch", "Request", "45%".
    public var short: String {
        switch stage {
        case .ready, .partial: "Watch"
        case .none: "Request"
        case .downloading: progress.map { "\(Format.wholePercent($0))%" } ?? "Downloading"
        case .waiting, .approved, .unknown: "Requested"
        case .declined: "Not this time"
        case .failed: "Hit a snag"
        case .unavailable: "Not available"
        }
    }

    /// A sentence for the title's page, under the status.
    public var explanation: String {
        switch stage {
        case .none: "It isn't on Paul's TV yet."
        case .waiting: "You asked for this. Paul will take a look soon."
        case .approved, .unknown: "It's coming. Home says when it's ready to watch."
        case .downloading: "It's downloading now. Home says when it's ready to watch."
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
    /// Jellyfin's id for it, when they can watch it.
    public let itemId: String?

    public init(
        kind: MediaKind, tmdbId: Int, title: String, year: String? = nil, poster: String? = nil,
        overview: String? = nil, status: FamilyStatus, itemId: String? = nil
    ) {
        self.kind = kind
        self.tmdbId = tmdbId
        self.title = title
        self.year = year
        self.poster = poster
        self.overview = overview
        self.status = status
        self.itemId = itemId
    }

    public var id: String { MediaSummary.key(kind, tmdbId) }
    public var posterURL: String? { familyPosterURL(poster, small: false) }
    public var smallPosterURL: String? { familyPosterURL(poster, small: true) }

    /// The same title with a new status (after asking for it).
    func with(_ status: FamilyStatus) -> FamilyTitle {
        FamilyTitle(kind: kind, tmdbId: tmdbId, title: title, year: year, poster: poster, overview: overview, status: status, itemId: itemId)
    }
}

/// One season of a show, and how much of it is here.
public struct FamilySeason: Decodable, Sendable, Hashable, Identifiable {
    public let number: Int
    public let episodes: Int
    /// How many of its episodes they can watch now.
    public let ready: Int
    public let status: FamilyStatus

    public var id: Int { number }
    public var name: String { "Season \(number)" }
    /// Not here and not asked for.
    public var canAsk: Bool { status.stage == .none }

    /// "5 of 8 episodes are ready", "On its way".
    public var facts: String {
        let count = episodes == 1 ? "1 episode" : "\(episodes) episodes"
        switch status.stage {
        case .ready: return episodes > 1 ? "All \(count) are ready" : "Ready to watch"
        case .partial:
            guard episodes > ready else { return "\(ready) ready" }
            return "\(ready) of \(count) \(ready == 1 ? "is" : "are") ready"
        case .none: return episodes > 0 ? count : "No episodes yet"
        default: return status.label
        }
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
    public let itemId: String?
    @OrEmpty public var seasonList: [FamilySeason]
    /// Why it isn't here (yet).
    public let why: Why?
    /// `2026-12-05`: when it comes out, or can be had at home.
    public let whyDate: String?

    public enum Why: String, Decodable, Sendable {
        case notOut = "not_out", inCinemas = "in_cinemas", looking, noCopy = "no_copy", unknown

        public init(from decoder: any Decoder) throws {
            self = Why(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    /// The reason in a sentence or two; nil when there's nothing to explain.
    public var reason: String? {
        let day = whyDate.flatMap { Self.day($0) }
        switch why {
        case .notOut:
            let when = day.map { "It comes out \($0)." } ?? ""
            return ["This isn't out yet.", when, "Once it's been requested, it arrives by itself after that."]
                .filter { !$0.isEmpty }.joined(separator: " ")
        case .inCinemas:
            return "It's only in cinemas for now. " + (day.map { "It should be out at home \($0)." } ?? "There's no date for home yet.")
        case .looking: return "Looking for a good copy now."
        case .noCopy: return "No good copy has turned up yet. Paul's TV keeps looking by itself."
        case .unknown, nil: return nil
        }
    }

    /// "December 5", with the year unless it's this one.
    static func day(_ text: String, now: Date = .now) -> String? {
        guard let date = GatewayDay.parse(text) else { return nil }
        let style = Date.FormatStyle.dateTime.month(.wide).day()
        return date.formatted(Calendar.current.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
    }

    public var posterURL: String? { familyPosterURL(poster, small: false) }
    public var backdropURL: String? { TMDB.backdrop(backdrop) }

    /// The title as a list shows it.
    public var asTitle: FamilyTitle {
        FamilyTitle(kind: kind, tmdbId: tmdbId, title: title, year: year, poster: poster, overview: overview, status: status, itemId: itemId)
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
        releaseDate.flatMap { Self.day($0) }.map { "Comes out " + $0 }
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

public enum FamilySeasons: Sendable, Hashable {
    /// Every season not there or asked for yet.
    case all
    /// Just the newest season.
    case latest
    case number(Int)

    var value: String {
        switch self {
        case .all: "all"
        case .latest: "latest"
        case .number(let n): String(n)
        }
    }
}

// MARK: - The library

public enum FamilyGenre: String, CaseIterable, Sendable, Identifiable {
    case comedy, drama, action, thriller, crime, mystery, family, animation, romance, scifi, fantasy, horror, adventure, documentary

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .scifi: "Sci-fi"
        case .documentary: "Documentaries"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }
}

/// What the Library shows: everything, or some of it.
public struct FamilyLibraryFilter: Sendable, Hashable {
    public var kind: MediaKind?
    public var genre: FamilyGenre?
    public var readyOnly: Bool

    public init(kind: MediaKind? = nil, genre: FamilyGenre? = nil, readyOnly: Bool = false) {
        self.kind = kind
        self.genre = genre
        self.readyOnly = readyOnly
    }

    public var isAll: Bool { self == FamilyLibraryFilter() }

    /// Over the posters: "Everything", "Comedy shows, ready now".
    public var heading: String {
        let what = switch kind {
        case .movie: "movies"
        case .tv: "shows"
        case nil: genre == nil ? "" : "movies and shows"
        }
        var text = genre.map { $0 == .documentary ? "Documentary" : $0.label } ?? ""
        if !what.isEmpty { text += text.isEmpty ? what.prefix(1).uppercased() + what.dropFirst() : " " + what }
        if text.isEmpty { return readyOnly ? "Ready now" : "Everything" }
        return readyOnly ? text + ", ready now" : text
    }

    var query: [String: String] {
        var out: [String: String] = [:]
        if let kind { out["kind"] = kind.rawValue }
        if let genre { out["genre"] = genre.rawValue }
        if readyOnly { out["ready"] = "1" }
        return out
    }
}

public struct FamilyLibraryPage: Decodable, Sendable {
    @OrEmpty public var titles: [FamilyTitle]
    /// The next page's number; nil on the last one.
    public let next: Int?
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

    public func familyLibrary(_ filter: FamilyLibraryFilter, page: Int = 1) async throws -> (FamilyLibraryPage, Data) {
        var query = filter.query
        if page > 1 { query["page"] = String(page) }
        let data = try await fetch("/v1/family/library", query: query)
        return (try Self.decode(FamilyLibraryPage.self, from: data), data)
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
        let body = try JSONEncoder().encode(Body(kind: kind.rawValue, tmdbId: tmdbId, seasons: kind == .tv ? seasons.value : nil))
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
            case "limit":
                return own ?? "That's all you can ask for right now. Try again in a few days."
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
