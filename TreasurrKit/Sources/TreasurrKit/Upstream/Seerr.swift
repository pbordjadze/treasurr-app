import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Seerr's own API, reached through the gateway's passthrough
// (`/v1/seerr/api/v1/...`). Only the fields the app uses are decoded, and
// almost everything is optional: these shapes belong to Seerr, not to us, and
// one missing field shouldn't blank a screen. Timestamps stay strings and are
// parsed on use for the same reason.

public enum MediaKind: String, Codable, Sendable, Hashable, CaseIterable {
    case movie
    case tv

    public var label: String {
        switch self {
        case .movie: "Movie"
        case .tv: "Show"
        }
    }
}

/// Seerr's `MediaStatus`.
public enum SeerrMediaStatus: Int, Sendable {
    case unknown = 1
    case pending
    case processing
    case partiallyAvailable
    case available
    case blacklisted
    case deleted
}

/// Seerr's `MediaRequestStatus`.
public enum SeerrRequestStatus: Int, Sendable, Hashable {
    case pending = 1
    case approved
    case declined
    case failed
    case completed
}

public struct SeerrPage<T: Decodable & Sendable>: Decodable, Sendable {
    public let page: Int?
    public let totalPages: Int?
    public let totalResults: Int?
    @OrEmpty public var results: [T]
}

/// A search or discover result: a movie, a show, or a person (people are skipped).
public struct SeerrResult: Decodable, Sendable, Hashable, Identifiable {
    public let tmdbId: Int
    /// `movie`, `tv` or `person`.
    public let mediaType: String
    public let title: String?
    public let name: String?
    public let posterPath: String?
    public let backdropPath: String?
    public let releaseDate: String?
    public let firstAirDate: String?
    public let overview: String?
    public let voteAverage: Double?
    public let mediaInfo: SeerrMediaInfo?

    private enum CodingKeys: String, CodingKey {
        case tmdbId = "id"
        case mediaType, title, name, posterPath, backdropPath, releaseDate, firstAirDate, overview, voteAverage, mediaInfo
    }

    /// TMDB ids repeat across movies and shows, so the kind is part of the identity.
    public var id: String { "\(mediaType)-\(tmdbId)" }
    public var kind: MediaKind? { MediaKind(rawValue: mediaType) }
    public var displayTitle: String { title ?? name ?? "Untitled" }
    public var year: String? { Seerr.year(releaseDate ?? firstAirDate) }
    /// "2010 · Movie".
    public var byline: String { [year, kind?.label].compactMap { $0 }.joined(separator: " · ") }

    public var summary: MediaSummary {
        MediaSummary(title: displayTitle, year: year, posterPath: posterPath)
    }
}

/// What Seerr knows about an item in the library (`mediaInfo` on results and
/// details, `media` on requests).
public struct SeerrMediaInfo: Decodable, Sendable, Hashable {
    public let id: Int?
    public let tmdbId: Int?
    public let tvdbId: Int?
    public let mediaType: String?
    public let status: Int?
    /// The Radarr movie or Sonarr series id, once Seerr has handed it over.
    public let externalServiceId: Int?
    public let jellyfinMediaId: String?
    @OrEmpty public var requests: [SeerrRequest]
    @OrEmpty public var seasons: [SeerrSeasonStatus]
    /// Live download progress, which Seerr reads from the Arr queues.
    @OrEmpty public var downloadStatus: [SeerrDownload]

    public var mediaStatus: SeerrMediaStatus {
        status.flatMap(SeerrMediaStatus.init(rawValue:)) ?? .unknown
    }
}

public struct SeerrSeasonStatus: Decodable, Sendable, Hashable {
    public let seasonNumber: Int
    public let status: Int?
}

public struct SeerrDownload: Decodable, Sendable, Hashable {
    public let title: String?
    public let size: Double?
    public let sizeLeft: Double?
    public let timeLeft: String?
    public let status: String?

    public var progress: Double? {
        guard let size, size > 0, let sizeLeft else { return nil }
        return max(0, min(1, 1 - sizeLeft / size))
    }
}

public struct SeerrUser: Decodable, Sendable, Hashable {
    public let id: Int
    public let displayName: String?
    public let username: String?
    public let jellyfinUsername: String?
    public let plexUsername: String?

    public var name: String {
        for candidate in [displayName, jellyfinUsername, username, plexUsername] {
            if let value = candidate.nonEmpty { return value }
        }
        return "User \(id)"
    }
}

public struct SeerrRequest: Decodable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let status: Int
    public let createdAt: String?
    public let updatedAt: String?
    /// `movie` or `tv`.
    public let type: String?
    public let is4k: Bool?
    public let media: SeerrMediaInfo?
    public let requestedBy: SeerrUser?
    public let modifiedBy: SeerrUser?
    @OrEmpty public var seasons: [SeerrSeasonStatus]

    public var requestStatus: SeerrRequestStatus {
        SeerrRequestStatus(rawValue: status) ?? .pending
    }

    public var kind: MediaKind? {
        (type ?? media?.mediaType).flatMap(MediaKind.init(rawValue:))
    }

    public var tmdbId: Int? { media?.tmdbId }
    public var created: Date? { createdAt.flatMap(GatewayDate.parse) }
    public var isPending: Bool { requestStatus == .pending }

    /// Key for the title and poster, which Seerr's request list doesn't include.
    public var mediaKey: String? {
        guard let kind, let tmdbId else { return nil }
        return MediaSummary.key(kind, tmdbId)
    }

    /// "Seasons 1–3", "Season 2"; nil for movies.
    public var seasonsLabel: String? {
        Seerr.seasonsLabel(seasons.map(\.seasonNumber))
    }
}

public struct SeerrRequestPage: Decodable, Sendable {
    public struct PageInfo: Decodable, Sendable {
        public let pages: Int?
        public let page: Int?
        public let results: Int?
    }

    public let pageInfo: PageInfo?
    @OrEmpty public var results: [SeerrRequest]
}

public struct SeerrRequestCount: Decodable, Sendable, Hashable {
    public let total: Int?
    public let pending: Int?
    public let approved: Int?
    public let processing: Int?
    public let available: Int?
}

public struct SeerrGenre: Decodable, Sendable, Hashable {
    public let name: String
}

public struct SeerrMovie: Decodable, Sendable {
    public let id: Int
    public let title: String?
    public let overview: String?
    public let tagline: String?
    public let posterPath: String?
    public let backdropPath: String?
    public let releaseDate: String?
    public let runtime: Int?
    public let voteAverage: Double?
    @OrEmpty public var genres: [SeerrGenre]
    public let mediaInfo: SeerrMediaInfo?
}

public struct SeerrTV: Decodable, Sendable {
    public struct Season: Decodable, Sendable {
        public let seasonNumber: Int
        public let episodeCount: Int?
        public let name: String?
    }

    public struct ExternalIds: Decodable, Sendable {
        public let tvdbId: Int?
    }

    public let id: Int
    public let name: String?
    public let overview: String?
    public let tagline: String?
    public let posterPath: String?
    public let backdropPath: String?
    public let firstAirDate: String?
    public let numberOfSeasons: Int?
    public let status: String?
    public let voteAverage: Double?
    @OrEmpty public var genres: [SeerrGenre]
    @OrEmpty public var seasons: [Season]
    public let externalIds: ExternalIds?
    public let mediaInfo: SeerrMediaInfo?
}

/// A movie or show detail, flattened for the detail screen.
public struct MediaDetail: Sendable, Hashable {
    public let kind: MediaKind
    public let tmdbId: Int
    public let title: String
    public let year: String?
    public let overview: String?
    public let tagline: String?
    public let posterPath: String?
    public let backdropPath: String?
    /// Short facts for under the title: "2h 14m", "4 seasons", "Drama".
    public let facts: [String]
    public let rating: Double?
    public let mediaInfo: SeerrMediaInfo?
    /// Season numbers TMDB knows about, without specials (TV only).
    public let seasons: [Int]
    public let tvdbId: Int?

    public init(movie: SeerrMovie) {
        kind = .movie
        tmdbId = movie.id
        title = movie.title ?? "Untitled"
        year = Seerr.year(movie.releaseDate)
        overview = movie.overview.nonEmpty
        tagline = movie.tagline.nonEmpty
        posterPath = movie.posterPath
        backdropPath = movie.backdropPath
        var facts: [String] = []
        if let runtime = movie.runtime, runtime > 0 {
            facts.append(runtime >= 60 ? "\(runtime / 60)h \(runtime % 60)m" : "\(runtime)m")
        }
        facts += movie.genres.prefix(2).map(\.name)
        self.facts = facts
        rating = movie.voteAverage.flatMap { $0 > 0 ? $0 : nil }
        mediaInfo = movie.mediaInfo
        seasons = []
        tvdbId = nil
    }

    public init(tv: SeerrTV) {
        kind = .tv
        tmdbId = tv.id
        title = tv.name ?? "Untitled"
        year = Seerr.year(tv.firstAirDate)
        overview = tv.overview.nonEmpty
        tagline = tv.tagline.nonEmpty
        posterPath = tv.posterPath
        backdropPath = tv.backdropPath
        let numbers = tv.seasons.map(\.seasonNumber).filter { $0 > 0 }.sorted()
        var facts: [String] = []
        if !numbers.isEmpty {
            facts.append(numbers.count == 1 ? "1 season" : "\(numbers.count) seasons")
        }
        if let status = tv.status.nonEmpty { facts.append(status) }
        facts += tv.genres.prefix(1).map(\.name)
        self.facts = facts
        rating = tv.voteAverage.flatMap { $0 > 0 ? $0 : nil }
        mediaInfo = tv.mediaInfo
        seasons = numbers
        tvdbId = tv.externalIds?.tvdbId ?? tv.mediaInfo?.tvdbId
    }

    public var summary: MediaSummary {
        MediaSummary(title: title, year: year, posterPath: posterPath)
    }

    /// Seasons nobody has asked for yet and that aren't in the library: the ones a
    /// new request would add. Declined requests don't count.
    public var requestableSeasons: [Int] {
        Seerr.requestableSeasons(seasons, media: mediaInfo)
    }

    /// Whether a request button makes sense: nothing requested or in the library
    /// yet, or (for shows) some seasons still missing.
    public var canRequest: Bool {
        switch kind {
        case .movie:
            switch mediaInfo?.mediaStatus ?? .unknown {
            case .unknown, .deleted: return true
            default: return false
            }
        case .tv:
            if mediaInfo?.mediaStatus == .blacklisted { return false }
            return !requestableSeasons.isEmpty
        }
    }

    /// Requests for this item that still need a decision.
    public var pendingRequests: [SeerrRequest] {
        (mediaInfo?.requests ?? []).filter(\.isPending)
    }
}

/// Title, year and poster: enough for a row. Kept on disk for the request list,
/// because Seerr's request list doesn't include them.
public struct MediaSummary: Codable, Sendable, Hashable {
    public let title: String
    public let year: String?
    public let posterPath: String?

    public init(title: String, year: String?, posterPath: String?) {
        self.title = title
        self.year = year
        self.posterPath = posterPath
    }

    public static func key(_ kind: MediaKind, _ tmdbId: Int) -> String {
        "\(kind.rawValue)-\(tmdbId)"
    }
}

/// How an item is doing, in plain words: "Waiting for approval",
/// "Downloading 45%", "Ready to watch".
public struct MediaState: Sendable, Hashable {
    public enum Tone: Sendable, Hashable {
        case ready
        case working
        case waiting
        case problem
        case quiet
    }

    public let label: String
    public let tone: Tone
    /// Download progress, 0–1, while downloading.
    public let progress: Double?

    public init(_ label: String, _ tone: Tone, progress: Double? = nil) {
        self.label = label
        self.tone = tone
        self.progress = progress
    }
}

extension SeerrMediaInfo {
    /// The library side of the story; nil when Seerr has nothing on it.
    public var state: MediaState? {
        switch mediaStatus {
        case .available:
            return MediaState("Ready to watch", .ready)
        case .partiallyAvailable:
            return MediaState("Partly available", .ready)
        case .processing:
            return downloadingState ?? MediaState("Requested", .working)
        case .pending:
            return MediaState("Waiting for approval", .waiting)
        case .blacklisted:
            return MediaState("Blocked", .problem)
        case .unknown, .deleted:
            return nil
        }
    }

    /// "Downloading 45%", averaged over everything Seerr sees in the queue.
    var downloadingState: MediaState? {
        let parts = downloadStatus.compactMap(\.progress)
        guard !parts.isEmpty else { return nil }
        let progress = parts.reduce(0, +) / Double(parts.count)
        return MediaState("Downloading \(Format.wholePercent(progress))%", .working, progress: progress)
    }
}

extension SeerrRequest {
    /// The request's own status first (pending, declined, failed), then the
    /// library's: "Requested → Downloading 45% → Ready to watch".
    public var state: MediaState {
        switch requestStatus {
        case .pending:
            return MediaState("Waiting for approval", .waiting)
        case .declined:
            return MediaState("Declined", .problem)
        case .failed:
            return MediaState("Failed", .problem)
        case .approved, .completed:
            if let media, media.mediaStatus != .pending, let state = media.state {
                return state
            }
            return requestStatus == .completed
                ? MediaState("Done", .quiet)
                : MediaState("Requested", .working)
        }
    }
}

public enum Seerr {
    /// The year from a TMDB date like `2010-07-15`.
    public static func year(_ date: String?) -> String? {
        guard let date, date.count >= 4 else { return nil }
        let year = String(date.prefix(4))
        return Int(year) == nil ? nil : year
    }

    /// Seerr's own rule for what a new request would add: seasons in any state
    /// but unknown or deleted are taken, and so are seasons in requests that
    /// weren't declined or completed (4K requests are separate).
    public static func requestableSeasons(_ all: [Int], media: SeerrMediaInfo?) -> [Int] {
        guard let media else { return all.filter { $0 > 0 } }
        var taken = Set<Int>()
        for season in media.seasons {
            switch season.status.flatMap(SeerrMediaStatus.init(rawValue:)) ?? .unknown {
            case .unknown, .deleted:
                break
            default:
                taken.insert(season.seasonNumber)
            }
        }
        let open: Set<SeerrRequestStatus> = [.pending, .approved, .failed]
        for request in media.requests where open.contains(request.requestStatus) && request.is4k != true {
            for season in request.seasons {
                taken.insert(season.seasonNumber)
            }
        }
        return all.filter { $0 > 0 && !taken.contains($0) }
    }

    /// "Season 2", "Seasons 1–3", "Seasons 1, 3, 5".
    public static func seasonsLabel(_ numbers: [Int]) -> String? {
        let sorted = Array(Set(numbers)).sorted()
        guard let first = sorted.first, let last = sorted.last else { return nil }
        if sorted.count == 1 { return "Season \(first)" }
        if last - first == sorted.count - 1 { return "Seasons \(first)–\(last)" }
        return "Seasons " + sorted.map(String.init).joined(separator: ", ")
    }
}

/// TMDB artwork. Seerr's results carry TMDB paths; the images are on a public
/// CDN, so the app loads them directly, without the gateway or its token.
public enum TMDB {
    public static let host = "image.tmdb.org"

    public static func poster(_ path: String?) -> String? {
        url(path, size: "w342")
    }

    public static func smallPoster(_ path: String?) -> String? {
        url(path, size: "w185")
    }

    public static func backdrop(_ path: String?) -> String? {
        url(path, size: "w780")
    }

    static func url(_ path: String?, size: String) -> String? {
        guard let path, path.hasPrefix("/"), path.count > 1, !path.contains(".."),
              path.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "/._-".contains($0)) })
        else { return nil }
        return "https://\(host)/t/p/\(size)\(path)"
    }

    /// Where TVDB keeps the posters of shows that aren't in the library yet.
    static let tvdbHost = "artworks.thetvdb.com"

    /// True for an https URL on TMDB's or TVDB's image host, the only places the
    /// app fetches images from without the gateway.
    public static func isImageURL(_ string: String) -> Bool {
        guard let url = URL(string: string) else { return false }
        return url.scheme == "https" && [host, tvdbHost].contains(url.host()) && url.user == nil
    }

    /// Fetches TMDB or TVDB artwork without any credentials.
    public static func image(_ string: String, session: URLSession = .shared) async throws -> Data {
        guard isImageURL(string), let url = URL(string: string) else { throw APIError.invalidURL }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(from: url)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw APIError.transport(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw APIError.server(status: status, code: "http_\(status)", message: "")
        }
        return data
    }
}
