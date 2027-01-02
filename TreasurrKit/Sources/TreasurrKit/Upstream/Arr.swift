import Foundation

// Radarr and Sonarr (API v3) through the gateway's passthrough. As with Seerr,
// only what the app shows is decoded, sizes are Doubles (the Arrs write some as
// 1234.0) and timestamps stay strings until they're shown.

public enum ArrApp: String, Codable, Sendable, Hashable {
    case radarr
    case sonarr

    public var name: String {
        switch self {
        case .radarr: "Radarr"
        case .sonarr: "Sonarr"
        }
    }
}

public struct ArrPage<T: Decodable & Sendable>: Decodable, Sendable {
    public let page: Int?
    public let pageSize: Int?
    public let totalRecords: Int?
    @OrEmpty public var records: [T]
}

public struct ArrImage: Decodable, Sendable, Hashable {
    public let coverType: String?
    public let url: String?
}

public enum ArrPoster {
    /// The gateway image path for a movie's or series' poster:
    /// `/v1/img/radarr/api/v3/mediacover/3/poster-500.jpg`, the Arr's local 500px
    /// copy (originals run to 1.5 MB), served to API-key callers only.
    ///
    /// It's built from the id rather than the image URL: only the movie and
    /// series endpoints rewrite `images[].url` to `/MediaCover/…`; the queue,
    /// calendar and wanted lists return the remote TMDB/TVDB URL. A movie or
    /// series without a poster gets none (and a missing file is a 404, which
    /// shows the placeholder).
    public static func path(_ app: ArrApp, id: Int, _ images: [ArrImage]) -> String? {
        guard images.contains(where: { $0.coverType == "poster" }) else { return nil }
        return "/v1/img/\(app.rawValue)/api/v3/mediacover/\(id)/poster-500.jpg"
    }
}

public struct ArrQuality: Decodable, Sendable, Hashable {
    public struct Inner: Decodable, Sendable, Hashable {
        public let name: String?
        public let resolution: Int?
    }

    public let quality: Inner?

    public var name: String? { quality?.name }
}

public struct ArrMovie: Decodable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let title: String
    public let year: Int?
    public let overview: String?
    public var monitored: Bool?
    public let hasFile: Bool?
    /// Released enough to be downloadable, by Radarr's rules.
    public let isAvailable: Bool?
    /// `tba`, `announced`, `inCinemas`, `released` or `deleted`.
    public let status: String?
    public let runtime: Int?
    public let sizeOnDisk: Double?
    public let inCinemas: String?
    public let digitalRelease: String?
    public let physicalRelease: String?
    public let tmdbId: Int?
    @OrEmpty public var images: [ArrImage]
    public let movieFile: ArrFile?
    public let sortTitle: String?
    public let minimumAvailability: String?
    public let added: String?
    public let imdbId: String?
    public let studio: String?
    @OrEmpty public var genres: [String]
    public let certification: String?
    public let qualityProfileId: Int?
    public let rootFolderPath: String?
    @OrEmpty public var tags: [Int]
    public let ratings: ArrRatings?
    public let youTubeTrailerId: String?
    public let originalLanguage: ArrNamed?

    public var poster: String? { ArrPoster.path(.radarr, id: id, images) }
    public var isMonitored: Bool { monitored ?? false }
    /// "2007 · Missing", for the missing list.
    public var missingLine: String {
        (facts.prefix(1) + [fileState.label]).joined(separator: " · ")
    }
    /// "2010", "148 min".
    public var facts: [String] {
        var facts: [String] = []
        if let year { facts.append(String(year)) }
        if let runtime, runtime > 0 { facts.append("\(runtime) min") }
        return facts
    }

    /// "Downloaded", "Missing", "Not released yet".
    public var fileState: MediaState {
        if hasFile == true {
            let quality = movieFile?.quality?.name.map { " · \($0)" } ?? ""
            return MediaState("Downloaded\(quality)", .ready)
        }
        if isAvailable == false {
            return MediaState(releaseLabel.map { "Out \($0)" } ?? "Not released yet", .quiet)
        }
        return MediaState(isMonitored ? "Missing" : "Missing, not monitored", isMonitored ? .waiting : .quiet)
    }

    /// The next release that counts for downloading, like "Nov 12".
    var releaseLabel: String? {
        let dates = [digitalRelease, physicalRelease].compactMap { $0.flatMap(GatewayDate.parse) }
        guard let next = dates.filter({ $0 > .now }).min() else { return nil }
        return next.formatted(.dateTime.month(.abbreviated).day())
    }
}

public struct ArrStatistics: Decodable, Sendable, Hashable {
    public let episodeFileCount: Int?
    public let episodeCount: Int?
    public let totalEpisodeCount: Int?
    public let sizeOnDisk: Double?
    public let percentOfEpisodes: Double?
}

public struct ArrSeason: Decodable, Sendable, Hashable {
    public let seasonNumber: Int
    public var monitored: Bool?
    public let statistics: ArrStatistics?
}

public struct ArrSeries: Decodable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let title: String
    public let year: Int?
    public let overview: String?
    public var monitored: Bool?
    /// `continuing`, `ended` or `upcoming`.
    public let status: String?
    public let network: String?
    public let nextAiring: String?
    @OrEmpty public var images: [ArrImage]
    @OrEmpty public var seasons: [ArrSeason]
    public let statistics: ArrStatistics?
    public let sortTitle: String?
    public let previousAiring: String?
    public let firstAired: String?
    public let added: String?
    public let tvdbId: Int?
    public let tmdbId: Int?
    public let imdbId: String?
    public let runtime: Int?
    @OrEmpty public var genres: [String]
    public let certification: String?
    /// `standard`, `daily` or `anime`.
    public let seriesType: String?
    public let qualityProfileId: Int?
    public let rootFolderPath: String?
    @OrEmpty public var tags: [Int]
    public let ratings: ArrRatings?
    public let seasonFolder: Bool?
    /// `all` or `none`.
    public let monitorNewItems: String?
    public let originalLanguage: ArrNamed?

    public var poster: String? { ArrPoster.path(.sonarr, id: id, images) }
    public var isMonitored: Bool { monitored ?? false }
    /// "2022", "Apple TV+", "Continuing".
    public var facts: [String] {
        var facts: [String] = []
        if let year { facts.append(String(year)) }
        if let network = network.nonEmpty { facts.append(network) }
        if let status = status.nonEmpty { facts.append(status.prefix(1).uppercased() + status.dropFirst()) }
        return facts
    }

    /// "9 of 14 episodes downloaded", from Sonarr's statistics.
    public var episodesState: MediaState? {
        guard let stats = statistics, let total = stats.episodeCount, total > 0 else { return nil }
        let have = stats.episodeFileCount ?? 0
        return have >= total
            ? MediaState("All \(total) episodes downloaded", .ready)
            : MediaState("\(have) of \(total) episodes downloaded", .working, progress: Double(have) / Double(total))
    }
}

public struct ArrEpisode: Decodable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let seriesId: Int?
    public let seasonNumber: Int
    public let episodeNumber: Int
    public let title: String?
    public let airDateUtc: String?
    public let overview: String?
    public var monitored: Bool?
    public let hasFile: Bool?
    public let series: ArrSeries?
    public let runtime: Int?
    /// `series`, `season` or `midseason`, when the episode ends one.
    public let finaleType: String?
    public let episodeFile: ArrFile?

    public var isMonitored: Bool { monitored ?? false }
    public var aired: Date? { airDateUtc.flatMap(GatewayDate.parse) }
    /// `S01E02`.
    public var code: String { String(format: "S%02dE%02d", seasonNumber, episodeNumber) }
    /// "S06E04 · Lost & Found · 4 days ago", for the missing list.
    public var missingLine: String {
        guard let aired else { return label }
        return label + " · " + aired.formatted(.relative(presentation: .named))
    }

    /// `S01E02 · Title`.
    public var label: String {
        guard let title = title.nonEmpty, title != "TBA" else { return code }
        return "\(code) · \(title)"
    }
}

public struct ArrStatusMessage: Decodable, Sendable, Hashable {
    public let title: String?
    @OrEmpty public var messages: [String]
}

/// One entry in a Radarr or Sonarr download queue.
public struct ArrQueueRecord: Decodable, Sendable, Hashable {
    public let id: Int
    public let movieId: Int?
    public let seriesId: Int?
    public let title: String?
    public let size: Double?
    public let sizeleft: Double?
    public let timeleft: String?
    /// `downloading`, `paused`, `queued`, `completed`, `delay`, `failed`, `warning`, …
    public let status: String?
    /// `ok`, `warning` or `error`.
    public let trackedDownloadStatus: String?
    /// `downloading`, `importPending`, `importing`, `importBlocked`, `imported`, `failedPending`, `failed`, `ignored`.
    public let trackedDownloadState: String?
    @OrEmpty public var statusMessages: [ArrStatusMessage]
    public let errorMessage: String?
    /// The download client's id; for qBittorrent, the torrent hash in upper case.
    public let downloadId: String?
    public let downloadClient: String?
    public let indexer: String?
    public let quality: ArrQuality?
    public let movie: ArrMovie?
    public let series: ArrSeries?
    public let episode: ArrEpisode?
    public let episodeId: Int?
    public let added: String?
    public let estimatedCompletionTime: String?
    @OrEmpty public var languages: [ArrNamed]
    @OrEmpty public var customFormats: [ArrNamed]
    public let customFormatScore: Int?
}

/// A queue entry from either Arr, ready for a row.
public struct DownloadItem: Sendable, Hashable, Identifiable {
    public let app: ArrApp
    public let queueId: Int
    public let title: String
    public let subtitle: String?
    public let poster: String?
    public let progress: Double
    public let sizeBytes: Double
    /// `12m`, `1h 4m`; nil when the Arr doesn't know.
    public let timeLeft: String?
    /// "Downloading", "Importing", "Paused", "Queued", "Failed", …
    public let status: String
    /// Warnings and errors from the Arr, in its own words.
    public let problem: String?
    public let isPaused: Bool
    public let movieId: Int?
    public let seriesId: Int?
    /// The matching qBittorrent torrent, when the download is a torrent.
    public let torrentHash: String?
    /// The queue entry as the Arr sent it, for the download's own page.
    public let record: ArrQueueRecord

    public var id: String { "\(app.rawValue)-\(queueId)" }

    public init(_ app: ArrApp, _ record: ArrQueueRecord) {
        self.app = app
        self.record = record
        queueId = record.id
        movieId = record.movieId ?? record.movie?.id
        seriesId = record.seriesId ?? record.series?.id
        if let movie = record.movie {
            title = movie.title
            subtitle = movie.year.map(String.init)
            poster = movie.poster
        } else if let series = record.series {
            title = series.title
            subtitle = record.episode?.label
            poster = series.poster
        } else {
            title = record.title ?? "Unknown download"
            subtitle = nil
            poster = nil
        }
        let size = record.size ?? 0
        sizeBytes = size
        progress = size > 0 ? max(0, min(1, 1 - (record.sizeleft ?? 0) / size)) : 0
        timeLeft = Format.timeLeft(record.timeleft)
        let state = record.trackedDownloadState ?? ""
        let raw = record.status ?? ""
        isPaused = raw == "paused"
        status = switch (state, raw) {
        case ("importing", _), ("importPending", _): "Importing"
        case ("importBlocked", _): "Can't import"
        case ("failed", _), ("failedPending", _), (_, "failed"): "Failed"
        case (_, "paused"): "Paused"
        case (_, "queued"): "Queued"
        case (_, "delay"): "Delayed"
        case (_, "completed"): "Downloaded"
        case (_, "downloading"): "Downloading"
        case (_, "downloadClientUnavailable"): "Client unavailable"
        default: raw.isEmpty ? "Waiting" : raw.prefix(1).uppercased() + raw.dropFirst()
        }
        var messages = record.statusMessages.flatMap { message in
            message.messages.isEmpty ? [message.title].compactMap { $0 } : message.messages
        }
        if let error = record.errorMessage.nonEmpty { messages.insert(error, at: 0) }
        let flagged = record.trackedDownloadStatus == "warning" || record.trackedDownloadStatus == "error"
            || state == "importBlocked" || status == "Failed"
        problem = flagged && !messages.isEmpty ? messages.joined(separator: " ") : (flagged ? status : nil)
        if let id = record.downloadId?.lowercased(), id.count == 40, id.allSatisfy({ $0.isASCII && $0.isHexDigit }) {
            torrentHash = id
        } else {
            torrentHash = nil
        }
    }

    /// "45% · 12m left", "Importing".
    public var detail: String {
        switch status {
        case "Downloading":
            let percent = "\(Format.wholePercent(progress))%"
            return timeLeft.map { "\(percent) · \($0) left" } ?? percent
        case "Paused", "Queued", "Delayed":
            return "\(status) · \(Format.wholePercent(progress))%"
        default:
            return status
        }
    }

    /// Downloaded, but the Arr couldn't tell where it goes.
    public var needsImport: Bool { status == "Can't import" && record.downloadId.nonEmpty != nil }

    /// Both queues as one list: problems first, then by how far along they are.
    public static func merge(radarr: [ArrQueueRecord], sonarr: [ArrQueueRecord]) -> [DownloadItem] {
        let items = radarr.map { DownloadItem(.radarr, $0) } + sonarr.map { DownloadItem(.sonarr, $0) }
        return items.sorted { a, b in
            if (a.problem != nil) != (b.problem != nil) { return a.problem != nil }
            if a.progress != b.progress { return a.progress > b.progress }
            return a.title < b.title
        }
    }
}

/// What a command call returns; the id can be polled with `GET /api/v3/command/{id}`.
public struct ArrCommandResult: Decodable, Sendable {
    public let id: Int?
    public let name: String?
    public let status: String?
}

/// The Arr commands the gateway allows, with exactly the fields it allows.
public enum ArrCommand: Sendable, Equatable {
    case moviesSearch(movieIds: [Int])
    case seriesSearch(seriesId: Int)
    case seasonSearch(seriesId: Int, seasonNumber: Int)
    case episodeSearch(episodeIds: [Int])
    /// Reads the title again from TMDB or TVDB, and its files from the disk.
    case refreshMovie(movieIds: [Int])
    case refreshSeries(seriesId: Int)

    public var app: ArrApp {
        switch self {
        case .moviesSearch, .refreshMovie: .radarr
        case .seriesSearch, .seasonSearch, .episodeSearch, .refreshSeries: .sonarr
        }
    }

    /// The JSON body, keys sorted.
    public var body: Data {
        let object: [String: CommandValue] = switch self {
        case .moviesSearch(let ids): ["name": .text("MoviesSearch"), "movieIds": .numbers(ids)]
        case .seriesSearch(let id): ["name": .text("SeriesSearch"), "seriesId": .number(id)]
        case .seasonSearch(let id, let season):
            ["name": .text("SeasonSearch"), "seriesId": .number(id), "seasonNumber": .number(season)]
        case .episodeSearch(let ids): ["name": .text("EpisodeSearch"), "episodeIds": .numbers(ids)]
        case .refreshMovie(let ids): ["name": .text("RefreshMovie"), "movieIds": .numbers(ids)]
        case .refreshSeries(let id): ["name": .text("RefreshSeries"), "seriesId": .number(id)]
        }
        return JSONBody.encode(object)
    }

    enum CommandValue: Encodable {
        case text(String)
        case number(Int)
        case numbers([Int])

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .text(let value): try container.encode(value)
            case .number(let value): try container.encode(value)
            case .numbers(let value): try container.encode(value)
            }
        }
    }
}

enum JSONBody {
    /// Sorted keys, so bodies are predictable (and testable against the gateway's validators).
    static func encode<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)) ?? Data("{}".utf8)
    }
}
