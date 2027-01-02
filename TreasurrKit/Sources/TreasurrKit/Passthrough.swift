import Foundation

// Calls through the gateway's passthrough (`/v1/{app}/...`). Every path here must
// be on the gateway's allowlist (treasurr-api internal/proxy/allowlist.go), and
// every write body in exactly the shape its validator accepts; the gateway's
// TestAppWriteBodies checks the same bodies these produce.

/// A new Seerr request: `{"mediaType", "mediaId", "tvdbId"?, "seasons"?}`.
public struct SeerrNewRequest: Encodable, Sendable, Equatable {
    public let mediaType: MediaKind
    public let mediaId: Int
    public let tvdbId: Int?
    public let seasons: [Int]?

    public static func movie(_ tmdbId: Int) -> SeerrNewRequest {
        SeerrNewRequest(mediaType: .movie, mediaId: tmdbId, tvdbId: nil, seasons: nil)
    }

    /// Seasons must be listed: the app always says which ones it means.
    public static func tv(_ tmdbId: Int, tvdbId: Int?, seasons: [Int]) -> SeerrNewRequest {
        SeerrNewRequest(mediaType: .tv, mediaId: tmdbId, tvdbId: tvdbId, seasons: Array(Set(seasons)).sorted())
    }
}

extension APIClient {
    // MARK: Seerr

    public func seerrSearch(_ query: String, page: Int = 1) async throws -> SeerrPage<SeerrResult> {
        try await get("/v1/seerr/api/v1/search", query: ["query": query, "page": String(page)])
    }

    public func seerrTrending(page: Int = 1) async throws -> (SeerrPage<SeerrResult>, Data) {
        let data = try await fetch("/v1/seerr/api/v1/discover/trending", query: ["page": String(page)])
        return (try Self.decode(SeerrPage<SeerrResult>.self, from: data), data)
    }

    public func seerrDetail(_ kind: MediaKind, _ tmdbId: Int) async throws -> MediaDetail {
        switch kind {
        case .movie:
            let movie: SeerrMovie = try await get("/v1/seerr/api/v1/movie/\(tmdbId)")
            return MediaDetail(movie: movie)
        case .tv:
            let tv: SeerrTV = try await get("/v1/seerr/api/v1/tv/\(tmdbId)")
            return MediaDetail(tv: tv)
        }
    }

    /// Newest first. `filter` is Seerr's: `all`, `pending`, `approved`, `processing`, `available`, …
    public func seerrRequests(filter: String = "all", take: Int = 30) async throws -> (SeerrRequestPage, Data) {
        let data = try await fetch(
            "/v1/seerr/api/v1/request",
            query: ["filter": filter, "sort": "added", "take": String(take), "skip": "0"])
        return (try Self.decode(SeerrRequestPage.self, from: data), data)
    }

    public func seerrRequestCount() async throws -> SeerrRequestCount {
        try await get("/v1/seerr/api/v1/request/count")
    }

    /// Seerr answers 201 with the new request, or 202 with only a message when
    /// there was nothing left to request ("No seasons available to request");
    /// that second case is an error here.
    public func seerrRequest(_ request: SeerrNewRequest) async throws {
        let data = try await fetch("/v1/seerr/api/v1/request", method: "POST", body: JSONBody.encode(request))
        if (try? Self.decode(SeerrRequest.self, from: data)) == nil, let message = APIError.upstreamMessage(data) {
            throw APIError.server(status: 202, code: "not_requested", message: message)
        }
    }

    public func seerrApprove(_ requestId: Int) async throws {
        _ = try await fetch("/v1/seerr/api/v1/request/\(requestId)/approve", method: "POST")
    }

    public func seerrDecline(_ requestId: Int) async throws {
        _ = try await fetch("/v1/seerr/api/v1/request/\(requestId)/decline", method: "POST")
    }

    // MARK: Radarr and Sonarr

    public func arrQueue(_ app: ArrApp) async throws -> (ArrPage<ArrQueueRecord>, Data) {
        let query = switch app {
        case .radarr: ["page": "1", "pageSize": "100", "includeMovie": "true"]
        case .sonarr: ["page": "1", "pageSize": "100", "includeSeries": "true", "includeEpisode": "true"]
        }
        let data = try await fetch("/v1/\(app.rawValue)/api/v3/queue", query: query)
        return (try Self.decode(ArrPage<ArrQueueRecord>.self, from: data), data)
    }

    public func radarrMovie(_ id: Int) async throws -> ArrMovie {
        try await get("/v1/radarr/api/v3/movie/\(id)")
    }

    public func sonarrSeries(_ id: Int) async throws -> ArrSeries {
        try await get("/v1/sonarr/api/v3/series/\(id)")
    }

    public func sonarrEpisodes(seriesId: Int) async throws -> [ArrEpisode] {
        try await get("/v1/sonarr/api/v3/episode", query: ["seriesId": String(seriesId), "includeEpisodeFile": "true"])
    }

    /// Monitored movies without a file.
    public func radarrMissing() async throws -> (ArrPage<ArrMovie>, Data) {
        let data = try await fetch(
            "/v1/radarr/api/v3/wanted/missing", query: ["page": "1", "pageSize": "100", "monitored": "true"])
        return (try Self.decode(ArrPage<ArrMovie>.self, from: data), data)
    }

    /// Monitored episodes that aired without a file, newest first.
    public func sonarrMissing() async throws -> (ArrPage<ArrEpisode>, Data) {
        let data = try await fetch(
            "/v1/sonarr/api/v3/wanted/missing",
            query: [
                "page": "1", "pageSize": "50", "monitored": "true", "includeSeries": "true",
                "sortKey": "episodes.airDateUtc", "sortDirection": "descending",
            ])
        return (try Self.decode(ArrPage<ArrEpisode>.self, from: data), data)
    }

    @discardableResult
    public func arrCommand(_ command: ArrCommand) async throws -> ArrCommandResult {
        let data = try await fetch("/v1/\(command.app.rawValue)/api/v3/command", method: "POST", body: command.body)
        return (try? Self.decode(ArrCommandResult.self, from: data)) ?? ArrCommandResult(id: nil, name: nil, status: nil)
    }

    public func radarrSetMonitored(movieIds: [Int], _ monitored: Bool) async throws {
        let body = MonitorBody(movieIds: movieIds, seriesIds: nil, episodeIds: nil, monitored: monitored)
        _ = try await fetch("/v1/radarr/api/v3/movie/editor", method: "PUT", body: JSONBody.encode(body))
    }

    public func sonarrSetMonitored(seriesIds: [Int], _ monitored: Bool) async throws {
        let body = MonitorBody(movieIds: nil, seriesIds: seriesIds, episodeIds: nil, monitored: monitored)
        _ = try await fetch("/v1/sonarr/api/v3/series/editor", method: "PUT", body: JSONBody.encode(body))
    }

    public func sonarrSetMonitored(episodeIds: [Int], _ monitored: Bool) async throws {
        let body = MonitorBody(movieIds: nil, seriesIds: nil, episodeIds: episodeIds, monitored: monitored)
        _ = try await fetch("/v1/sonarr/api/v3/episode/monitor", method: "PUT", body: JSONBody.encode(body))
    }

    // MARK: qBittorrent

    /// Newest first.
    public func torrents(_ filter: TorrentFilter) async throws -> ([Torrent], Data) {
        let data = try await fetch(
            "/v1/qbit/api/v2/torrents/info",
            query: ["filter": filter.rawValue, "sort": "added_on", "reverse": "true"])
        return (try Self.decode([Torrent].self, from: data), data)
    }

    public func torrents(_ action: TorrentAction, hashes: [String]) async throws {
        guard let body = TorrentAction.body(hashes: hashes) else { throw APIError.invalidURL }
        _ = try await fetch(
            "/v1/qbit/api/v2/torrents/\(action.rawValue)", method: "POST", body: body,
            contentType: "application/x-www-form-urlencoded")
    }
}

/// `{"movieIds"|"seriesIds"|"episodeIds": [n], "monitored": bool}`; nil keys are left out.
struct MonitorBody: Encodable {
    let movieIds: [Int]?
    let seriesIds: [Int]?
    let episodeIds: [Int]?
    let monitored: Bool
}
