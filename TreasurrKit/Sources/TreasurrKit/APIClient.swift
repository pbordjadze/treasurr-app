import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Errors from the gateway, in its `{"error": {"code", "message"}}` shape, plus
/// the ways a request can fail before it gets an answer.
public enum APIError: Error, Sendable, Equatable, LocalizedError {
    /// The gateway answered with an error. `code` is one of the codes in API.md
    /// (`unauthorized`, `forbidden_scope`, `not_allowed`, `rate_limited`, …).
    case server(status: Int, code: String, message: String)
    /// No answer: offline, DNS, TLS, timeout.
    case transport(String)
    /// An answer we couldn't read.
    case decoding(String)
    case invalidURL

    /// The token is bad or revoked; the phone needs pairing again. Only the
    /// gateway's own 401 counts: an upstream's 401 passed through (Radarr with a
    /// wrong API key, say) says nothing about this phone's pairing.
    public var isUnauthorized: Bool {
        if case .server(401, "unauthorized", _) = self { return true }
        return false
    }

    /// Worth retrying shortly: rate limits, a busy or restarting upstream, no network.
    public var isTransient: Bool {
        switch self {
        case .server(let status, _, _): status == 429 || status >= 500
        case .transport: true
        case .decoding, .invalidURL: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .server(let status, let code, let message):
            if code == "unauthorized" { return "This phone isn't paired anymore." }
            if code == "rate_limited" { return "The gateway asked us to slow down. Try again in a moment." }
            if code == "locked" { return "Pairing is locked after too many wrong codes. Make a new code on the server." }
            if code == "upstream_down" { return "That app isn't answering right now." }
            if !message.isEmpty { return message }
            if code.hasPrefix("http_") { return "The app behind the gateway answered with an error (HTTP \(status))." }
            return "The gateway returned an error (\(code))."
        case .transport(let detail):
            return "Can't reach the gateway. \(detail)"
        case .decoding:
            return "The gateway sent something this version of the app can't read."
        case .invalidURL:
            return "That server address doesn't look right."
        }
    }

    struct Body: Decodable {
        struct Inner: Decodable {
            let code: String
            let message: String?
        }
        let error: Inner
    }

    static func from(status: Int, data: Data) -> APIError {
        if let body = try? JSONDecoder().decode(Body.self, from: data) {
            return .server(status: status, code: body.error.code, message: body.error.message ?? "")
        }
        return .server(status: status, code: "http_\(status)", message: upstreamMessage(data) ?? "")
    }

    /// Passthrough errors come in the upstream app's own shape: Seerr and the Arrs
    /// send `{"message": …}`, and Arr validation errors are `[{"errorMessage": …}]`.
    static func upstreamMessage(_ data: Data) -> String? {
        struct Message: Decodable { let message: String? }
        struct Validation: Decodable { let errorMessage: String? }
        var text: String?
        if let body = try? JSONDecoder().decode(Message.self, from: data) {
            text = body.message
        } else if let list = try? JSONDecoder().decode([Validation].self, from: data) {
            text = list.compactMap(\.errorMessage).joined(separator: " ")
        }
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(200))
    }

    /// Any error from a call, as an `APIError`; nil when the task was cancelled,
    /// which isn't worth showing.
    public static func from(_ error: any Error) -> APIError? {
        switch error {
        case is CancellationError: nil
        case let error as APIError: error
        default: .transport(error.localizedDescription)
        }
    }
}

/// How requests reach the network. Tests swap it for canned responses.
public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

/// Talks to treasurr-api. Holds the base URL and the device token, nothing else.
public struct APIClient: Sendable {
    public let baseURL: URL
    private let token: String?
    private let session: URLSession
    private let transport: Transport?

    public init(baseURL: URL, token: String?, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.token = token
        self.session = session
        self.transport = nil
    }

    /// A client whose requests go to `transport` instead of the network (tests).
    public init(baseURL: URL, token: String?, transport: @escaping Transport) {
        self.baseURL = baseURL
        self.token = token
        self.session = .shared
        self.transport = transport
    }

    // MARK: Endpoints

    public func health() async throws -> Health {
        try await get("/v1/health")
    }

    public func me() async throws -> Me {
        try await get("/v1/me")
    }

    public func dashboard() async throws -> (Dashboard, Data) {
        let body = try await fetch("/v1/dashboard", query: ["tz": TimeZone.current.identifier])
        return (try Self.decode(Dashboard.self, from: body), body)
    }

    public func watch(_ range: StatRange) async throws -> Envelope<WatchSeries> {
        try await stat("watch", ["range": range.rawValue])
    }

    public func topShows(_ range: StatRange) async throws -> Envelope<[Ranked]> {
        try await stat("top", ["kind": "shows", "range": range.rawValue])
    }

    public func topMovies(_ range: StatRange) async throws -> Envelope<[Ranked]> {
        try await stat("top", ["kind": "movies", "range": range.rawValue])
    }

    public func users(_ range: StatRange) async throws -> Envelope<[Ranked]> {
        try await stat("users", ["range": range.rawValue])
    }

    public func heatmap(_ range: StatRange) async throws -> Envelope<Heatmap> {
        try await stat("heatmap", ["range": range.rawValue])
    }

    public func streaks() async throws -> Envelope<Streaks> {
        try await stat("streaks")
    }

    public func library() async throws -> Envelope<LibraryStats> {
        try await stat("library")
    }

    public func growth(_ range: StatRange) async throws -> Envelope<Growth> {
        try await stat("growth", ["range": range.rawValue])
    }

    public func upcoming() async throws -> Envelope<[UpcomingItem]> {
        try await stat("upcoming")
    }

    public func torrents(_ range: StatRange) async throws -> Envelope<TorrentStats> {
        try await stat("torrents", ["range": range.rawValue])
    }

    public func disk(_ range: StatRange) async throws -> Envelope<DiskStats> {
        try await stat("disk", ["range": range.rawValue])
    }

    public func uptime() async throws -> Envelope<UptimeStats> {
        try await stat("uptime")
    }

    public func playback(_ range: StatRange) async throws -> Envelope<PlaybackStats> {
        try await stat("playback", ["range": range.rawValue])
    }

    /// The 50 newest finished plays, newest first.
    public func plays() async throws -> Envelope<[RecentPlay]> {
        try await stat("plays")
    }

    /// Titles to request, from what's watched here; 503 until there's watching to go on.
    public func suggestions() async throws -> (Envelope<Suggestions>, Data) {
        let data = try await fetch("/v1/stats/suggestions")
        return (try Self.decode(Envelope<Suggestions>.self, from: data), data)
    }

    public func notes() async throws -> [Note] {
        let list: NoteList = try await get("/v1/notes")
        return list.notes
    }

    /// Stores a note on the server (`write` scope). Nothing else happens.
    public func addNote(text: String, screen: String?, appVersion: String?) async throws -> Note {
        var body = ["text": text]
        if let screen { body["screen"] = screen }
        if let appVersion { body["appVersion"] = appVersion }
        let response = try await fetch("/v1/notes", method: "POST", body: try JSONEncoder().encode(body))
        return try Self.decode(Note.self, from: response)
    }

    public func deleteNote(id: String) async throws {
        _ = try await fetch("/v1/notes/\(id)", method: "DELETE")
    }

    /// Every Live TV channel request, newest first (gateway D21), and how many wait.
    public func channelRequests() async throws -> (ChannelRequestList, Data) {
        let data = try await fetch("/v1/channels/requests")
        return (try Self.decode(ChannelRequestList.self, from: data), data)
    }

    /// Paul's answer to a channel request (`write` scope): approved, added or
    /// declined, with an optional reply the requester sees.
    @discardableResult
    public func decideChannelRequest(id: String, _ status: ChannelRequest.Status, reply: String?) async throws -> ChannelRequest {
        var body = ["status": status.rawValue]
        if let reply, !reply.isEmpty { body["reply"] = reply }
        let data = try await fetch("/v1/channels/requests/\(Self.escape(id))", method: "POST", body: try JSONEncoder().encode(body))
        return try Self.decode(ChannelRequest.self, from: data)
    }

    /// The provider's channels matching `query`, best first (up to 30).
    public func searchChannels(_ query: String) async throws -> [ChannelEntry] {
        let result: ChannelSearch = try await get("/v1/channels/search", query: ["q": query])
        return result.channels
    }

    /// Revokes a device (`admin` scope). Used to unpair this phone.
    public func revokeDevice(id: String) async throws {
        _ = try await fetch("/v1/devices/\(id)", method: "DELETE")
    }

    /// Fetches a poster from a gateway path such as
    /// `/v1/img/jellyfin/Items/{id}/Images/Primary?maxWidth=400`.
    public func image(_ path: String) async throws -> Data {
        guard path.hasPrefix("/v1/img/") else { throw APIError.invalidURL }
        return try await fetch(path)
    }

    /// Exchanges a pairing code for a device token. No auth; the code is the credential.
    public static func claim(
        baseURL: URL, code: String, deviceName: String, session: URLSession = .shared
    ) async throws -> PairResult {
        let client = APIClient(baseURL: baseURL, token: nil, session: session)
        let body = try JSONEncoder().encode(["code": code, "deviceName": deviceName])
        let response = try await client.fetch("/v1/pair/claim", method: "POST", body: body)
        return try decode(PairResult.self, from: response)
    }

    // MARK: Plumbing

    /// Stats bucketed by day and hour. The gateway computes these in the zone the
    /// app sends, so "prime time" is the phone's local time, not the box's.
    static let zonedStats: Set<String> = ["watch", "top", "users", "heatmap", "streaks"]

    public func stat<T: Decodable & Sendable>(
        _ name: String, _ query: [String: String] = [:]
    ) async throws -> Envelope<T> {
        try Self.decode(Envelope<T>.self, from: await statData(name, query))
    }

    /// The raw body of `/v1/stats/{name}`, for callers that cache it; adds the
    /// phone's zone where the stat needs one.
    public func statData(_ name: String, _ query: [String: String] = [:]) async throws -> Data {
        var query = query
        if Self.zonedStats.contains(name), query["tz"] == nil {
            query["tz"] = TimeZone.current.identifier
        }
        return try await fetch("/v1/stats/\(name)", query: query)
    }

    public func get<T: Decodable & Sendable>(
        _ path: String, query: [String: String] = [:]
    ) async throws -> T {
        let body = try await fetch(path, query: query)
        return try Self.decode(T.self, from: body)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder.gateway().decode(type, from: data)
        } catch {
            throw APIError.decoding(String(describing: error))
        }
    }

    /// The raw body of a successful response. Non-2xx answers become `APIError.server`.
    public func fetch(
        _ path: String, query: [String: String] = [:], method: String = "GET", body: Data? = nil,
        contentType: String = "application/json"
    ) async throws -> Data {
        try await send(makeRequest(path, query: query, method: method, body: body, contentType: contentType))
    }

    /// Sends a request made by `makeRequest`, for calls that need a longer
    /// timeout than its 20 s.
    func send(_ request: URLRequest) async throws -> Data {
        let result: (Data, URLResponse)
        do {
            if let transport {
                result = try await transport(request)
            } else {
                result = try await session.data(for: request)
            }
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw APIError.transport(error.localizedDescription)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
        guard let http = result.1 as? HTTPURLResponse else {
            throw APIError.transport("Not an HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.from(status: http.statusCode, data: result.0)
        }
        return result.0
    }

    func makeRequest(
        _ path: String, query: [String: String], method: String, body: Data?,
        contentType: String = "application/json"
    ) throws -> URLRequest {
        guard path.hasPrefix("/") else { throw APIError.invalidURL }
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        guard var components = URLComponents(string: base + path) else { throw APIError.invalidURL }
        if !query.isEmpty {
            // Everything but unreserved characters is escaped, so a search for
            // "Romeo + Juliet" or "Don't Look Up" reaches the upstream intact.
            let extra = query.sorted { $0.key < $1.key }.map {
                URLQueryItem(name: Self.escape($0.key), value: Self.escape($0.value))
            }
            components.percentEncodedQueryItems = (components.percentEncodedQueryItems ?? []) + extra
        }
        guard let url = components.url else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func escape(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }
}
