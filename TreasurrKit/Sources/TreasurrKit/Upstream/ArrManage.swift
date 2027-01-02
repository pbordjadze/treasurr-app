import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Running Radarr and Sonarr through the gateway's own calls (`/v1/arr/…` in its
// API.md): the whole library, adding and editing, picking a release by hand and
// importing. The gateway holds the keys and the paths; the app sends ids.

/// `{"id", "name"}`, as the Arrs describe languages and custom formats.
public struct ArrNamed: Decodable, Sendable, Hashable {
    public let id: Int?
    public let name: String?
}

public struct ArrRating: Decodable, Sendable, Hashable {
    public let value: Double?
    public let votes: Int?
}

/// Radarr sends one rating per site; Sonarr a single value with its votes.
public struct ArrRatings: Decodable, Sendable, Hashable {
    public let imdb: ArrRating?
    public let tmdb: ArrRating?
    public let metacritic: ArrRating?
    public let rottenTomatoes: ArrRating?
    public let trakt: ArrRating?
    public let value: Double?
    public let votes: Int?

    /// The sites with a rating, named and written the way each one writes it.
    public var labels: [(site: String, value: String)] {
        func one(_ rating: ArrRating?) -> Double? { rating?.value.flatMap { $0 > 0 ? $0 : nil } }
        func decimal(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }
        var labels: [(String, String)] = []
        if let imdb = one(imdb) { labels.append(("IMDb", decimal(imdb))) }
        if let rotten = one(rottenTomatoes) { labels.append(("Rotten Tomatoes", "\(Int(rotten.rounded()))%")) }
        if let critic = one(metacritic) { labels.append(("Metacritic", "\(Int(critic.rounded()))")) }
        if let tmdb = one(tmdb) { labels.append(("TMDB", decimal(tmdb))) }
        if let trakt = one(trakt) { labels.append(("Trakt", decimal(trakt))) }
        if let value, value > 0 { labels.append(("TVDB", decimal(value))) }
        return labels
    }

    /// For sorting movies, out of 10: IMDb and Rotten Tomatoes together when
    /// there are both (Ruddarr's rule).
    var movieScore: Double {
        switch (imdb?.value, rottenTomatoes?.value) {
        case (let imdb?, let rotten?): (imdb + rotten / 10) / 2
        case (let imdb?, nil): imdb
        case (nil, let rotten?): rotten / 10
        case (nil, nil): tmdb?.value ?? 0
        }
    }

    /// For sorting shows: the value weighed by how many voted (Ruddarr's rule).
    var showScore: Double {
        guard let value, let votes, votes > 0 else { return 0 }
        return value * log(Double(votes) + 1)
    }
}

/// What's inside a file, as the Arr read it.
public struct ArrMediaInfo: Decodable, Sendable, Hashable {
    public let audioBitrate: Double?
    public let audioChannels: Double?
    public let audioCodec: String?
    public let audioLanguages: String?
    public let videoBitDepth: Int?
    public let videoBitrate: Double?
    public let videoCodec: String?
    public let videoFps: Double?
    public let resolution: String?
    public let runTime: String?
    public let scanType: String?
    public let videoDynamicRange: String?
    public let videoDynamicRangeType: String?
    public let subtitles: String?

    /// "H.265", whatever name the encoder went by.
    public var videoCodecLabel: String? {
        guard let codec = videoCodec.nonEmpty else { return nil }
        return switch codec.lowercased() {
        case "h264", "x264", "avc": "H.264"
        case "h265", "x265", "hevc": "H.265"
        case "h266", "x266", "vvc": "H.266"
        case "vc1": "VC-1"
        default: codec
        }
    }

    public var dynamicRangeLabel: String? {
        guard let range = videoDynamicRange.nonEmpty else { return nil }
        guard let type = videoDynamicRangeType.nonEmpty else { return range }
        return type.replacingOccurrences(of: " ", with: "/").replacingOccurrences(of: "HDR10Plus", with: "HDR10+")
    }

    public var audioLabel: String? {
        let channels = audioChannels.flatMap { $0 > 0 ? $0.formatted(.number.precision(.fractionLength(1))) : nil }
        let parts = [audioCodec.nonEmpty, channels].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    public var audioLanguageNames: [String] { Self.names(audioLanguages) }
    public var subtitleNames: [String] { Self.names(subtitles) }

    /// "eng/spa" as "English", "Spanish", each once, in the file's order.
    static func names(_ codes: String?) -> [String] {
        var seen: Set<String> = []
        return (codes ?? "").split(separator: "/").compactMap { code in
            let code = code.trimmingCharacters(in: .whitespaces)
            guard !code.isEmpty else { return nil }
            let name = Locale.current.localizedString(forLanguageCode: code) ?? code.uppercased()
            return seen.insert(name).inserted ? name : nil
        }
    }
}

/// A movie's or an episode's file.
public struct ArrFile: Decodable, Sendable, Hashable, Identifiable {
    /// 0 in lists that leave it out.
    public let id: Int
    public let size: Double?
    public let quality: ArrQuality?
    public let relativePath: String?
    public let dateAdded: String?
    public let releaseGroup: String?
    public let mediaInfo: ArrMediaInfo?
    @OrEmpty public var languages: [ArrNamed]
    @OrEmpty public var customFormats: [ArrNamed]
    public let customFormatScore: Int?

    enum CodingKeys: String, CodingKey {
        case id, size, quality, relativePath, dateAdded, releaseGroup, mediaInfo, languages, customFormats
        case customFormatScore
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        size = try c.decodeIfPresent(Double.self, forKey: .size)
        quality = try c.decodeIfPresent(ArrQuality.self, forKey: .quality)
        relativePath = try c.decodeIfPresent(String.self, forKey: .relativePath)
        dateAdded = try c.decodeIfPresent(String.self, forKey: .dateAdded)
        releaseGroup = try c.decodeIfPresent(String.self, forKey: .releaseGroup)
        // Only for show, so an odd value mustn't lose the whole file.
        mediaInfo = try? c.decodeIfPresent(ArrMediaInfo.self, forKey: .mediaInfo)
        _languages = try c.decode(OrEmpty<[ArrNamed]>.self, forKey: .languages)
        _customFormats = try c.decode(OrEmpty<[ArrNamed]>.self, forKey: .customFormats)
        customFormatScore = try c.decodeIfPresent(Int.self, forKey: .customFormatScore)
    }

    public var name: String? { relativePath?.split(separator: "/").last.map(String.init) }

    /// "Bluray-1080p · H.265 · HDR10 · 12.9 GB".
    public var summary: String {
        [quality?.name, mediaInfo?.videoCodecLabel, mediaInfo?.dynamicRangeLabel, size.map { Format.bytes($0) }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// Everything known about it, for its page.
    public var details: [(label: String, value: String)] {
        var rows: [(String, String)] = []
        func add(_ label: String, _ value: String?) {
            if let value = value.nonEmpty { rows.append((label, value)) }
        }
        func bitrate(_ value: Double?) -> String? {
            guard let value, value > 0 else { return nil }
            return value >= 1_000_000
                ? "\((value / 1_000_000).formatted(.number.precision(.fractionLength(1)))) Mbps"
                : "\(Int((value / 1000).rounded())) kbps"
        }
        add("Quality", quality?.name)
        add("Size", size.map { Format.bytes($0) })
        add("Resolution", mediaInfo?.resolution)
        add("Video", mediaInfo?.videoCodecLabel)
        add("Range", mediaInfo?.dynamicRangeLabel)
        add("Bit depth", mediaInfo?.videoBitDepth.flatMap { $0 > 0 ? "\($0)-bit" : nil })
        add("Video bitrate", bitrate(mediaInfo?.videoBitrate))
        add("Frame rate", mediaInfo?.videoFps.flatMap { $0 > 0 ? "\($0.formatted(.number.precision(.fractionLength(0...3)))) fps" : nil })
        add("Audio", mediaInfo?.audioLabel)
        add("Audio bitrate", bitrate(mediaInfo?.audioBitrate))
        add("Languages", (mediaInfo?.audioLanguageNames.isEmpty == false ? mediaInfo?.audioLanguageNames : languages.compactMap(\.name))?
            .joined(separator: ", "))
        add("Subtitles", mediaInfo?.subtitleNames.joined(separator: ", "))
        add("Runtime", mediaInfo?.runTime)
        add("Group", releaseGroup)
        add("Formats", customFormats.compactMap(\.name).joined(separator: ", "))
        if !customFormats.isEmpty { add("Score", customFormatScore.map(ArrScore.label)) }
        add("Added", dateAdded.flatMap(GatewayDate.parse)?.formatted(date: .abbreviated, time: .shortened))
        return rows
    }
}

/// A subtitle, .nfo or other file beside a movie.
public struct ArrExtraFile: Decodable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let relativePath: String?
    public let type: String?
    public let `extension`: String?

    public var name: String { relativePath?.split(separator: "/").last.map(String.init) ?? "File" }
}

public enum ArrScore {
    /// `+50`, `-10`, `0`.
    public static func label(_ score: Int) -> String { score > 0 ? "+\(score)" : "\(score)" }
}

// MARK: - Options, adding and editing

public struct ArrProfile: Codable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let name: String
}

public struct ArrFolder: Codable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let path: String
    public let freeSpace: Double?
    public let accessible: Bool?

    /// The last part of the path: what tells folders apart.
    public var name: String { Self.name(path) }

    static func name(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }
    static func trimmed(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

public struct ArrTag: Codable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let label: String
}

/// The choices when adding or editing.
public struct ArrOptions: Decodable, Sendable, Hashable {
    @OrEmpty public var profiles: [ArrProfile]
    @OrEmpty public var folders: [ArrFolder]
    @OrEmpty public var tags: [ArrTag]

    public func profileName(_ id: Int?) -> String? { profiles.first { $0.id == id }?.name }
    public func tagNames(_ ids: [Int]) -> [String] { tags.filter { ids.contains($0.id) }.map(\.label) }
    public func folder(at path: String?) -> ArrFolder? {
        guard let path else { return nil }
        return folders.first { ArrFolder.trimmed($0.path) == ArrFolder.trimmed(path) }
    }
}

/// When Radarr may start downloading a movie.
public enum ArrAvailability: String, CaseIterable, Codable, Sendable, Identifiable {
    case announced, inCinemas, released

    public var id: Self { self }
    public var label: String {
        switch self {
        case .announced: "As soon as it's announced"
        case .inCinemas: "Once it's in cinemas"
        case .released: "Once it's released"
        }
    }
}

public enum ArrSeriesType: String, CaseIterable, Codable, Sendable, Identifiable {
    case standard, daily, anime

    public var id: Self { self }
    public var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// What to monitor of something new, in the Arrs' own words.
public enum ArrMonitor: String, Codable, Sendable, Identifiable {
    case movieOnly, movieAndCollection
    case all, future, missing, existing, firstSeason, lastSeason, pilot, recent, monitorSpecials, unmonitorSpecials
    case none

    public var id: Self { self }

    public static func choices(_ app: ArrApp) -> [ArrMonitor] {
        switch app {
        case .radarr: [.movieOnly, .movieAndCollection, .none]
        case .sonarr:
            [.all, .future, .missing, .existing, .recent, .pilot, .firstSeason, .lastSeason, .monitorSpecials,
             .unmonitorSpecials, .none]
        }
    }

    public var label: String {
        switch self {
        case .movieOnly: "This movie"
        case .movieAndCollection: "This movie and its collection"
        case .all: "All episodes"
        case .future: "Future episodes"
        case .missing: "Missing episodes"
        case .existing: "Existing episodes"
        case .firstSeason: "First season"
        case .lastSeason: "Last season"
        case .pilot: "Pilot episode"
        case .recent: "Recent episodes"
        case .monitorSpecials: "Monitor specials"
        case .unmonitorSpecials: "Don't monitor specials"
        case .none: "Nothing"
        }
    }
}

/// `POST /v1/arr/{app}/add`. Also what the app remembers for next time.
public struct ArrAdd: Codable, Sendable, Hashable {
    /// TMDB's id for a movie, TVDB's for a show.
    public var id = 0
    public var profileId = 0
    public var folderId = 0
    public var tags: [Int] = []
    public var monitor: ArrMonitor
    public var search = true
    public var availability: ArrAvailability?
    public var seriesType: ArrSeriesType?
    public var seasonFolder: Bool?
    public var searchCutoff: Bool?

    public init(_ app: ArrApp) {
        switch app {
        case .radarr:
            monitor = .movieOnly
            availability = .released
        case .sonarr:
            monitor = .all
            seriesType = .standard
            seasonFolder = true
            searchCutoff = false
        }
    }

    /// Fills in the first choice wherever the remembered one is gone.
    public mutating func settle(_ options: ArrOptions) {
        if !options.profiles.contains(where: { $0.id == profileId }) { profileId = options.profiles.first?.id ?? 0 }
        if !options.folders.contains(where: { $0.id == folderId }) { folderId = options.folders.first?.id ?? 0 }
        tags.removeAll { id in !options.tags.contains { $0.id == id } }
    }
}

/// `POST /v1/arr/{app}/edit`: the id and only what changes.
public struct ArrEdit: Encodable, Sendable, Hashable {
    public let id: Int
    public var monitored: Bool?
    public var profileId: Int?
    /// Moves the files.
    public var folderId: Int?
    public var tags: [Int]?
    public var availability: ArrAvailability?
    public var seriesType: ArrSeriesType?
    public var seasonFolder: Bool?
    public var monitorNewItems: String?

    public init(id: Int) { self.id = id }

    public var isEmpty: Bool { self == ArrEdit(id: id) }
}

/// A search result when adding: a movie from TMDB or a show from TVDB.
public struct ArrLookup: Decodable, Sendable, Hashable, Identifiable {
    public struct Image: Decodable, Sendable, Hashable {
        let coverType: String?
        let remoteUrl: String?
    }

    /// Its id in the library, when it's already there.
    private let libraryId: Int?
    public let title: String
    public let year: Int?
    public let overview: String?
    public let tmdbId: Int?
    public let tvdbId: Int?
    public let runtime: Int?
    public let network: String?
    public let studio: String?
    public let certification: String?
    public let status: String?
    @OrEmpty public var genres: [String]
    public let ratings: ArrRatings?
    public let popularity: Double?
    let remotePoster: String?
    @OrEmpty var images: [Image]

    enum CodingKeys: String, CodingKey {
        case libraryId = "id"
        case title, year, overview, tmdbId, tvdbId, runtime, network, studio, certification, status, genres, ratings
        case popularity, remotePoster, images
    }

    public var id: String { "\(tvdbId ?? 0)-\(tmdbId ?? 0)-\(title)" }
    public var inLibrary: Int? { libraryId.flatMap { $0 > 0 ? $0 : nil } }

    /// What the Arr adds it by.
    public func addId(_ app: ArrApp) -> Int? {
        let id = app == .radarr ? tmdbId : tvdbId
        return id.flatMap { $0 > 0 ? $0 : nil }
    }

    /// TMDB's poster at a size for a phone (the lookup links the original), or TVDB's.
    public var poster: String? {
        guard let url = remotePoster.nonEmpty ?? images.first(where: { $0.coverType == "poster" })?.remoteUrl,
              TMDB.isImageURL(url)
        else { return nil }
        if url.contains(TMDB.host), let file = url.split(separator: "/").last { return TMDB.poster("/\(file)") }
        return url
    }

    public var facts: String {
        var facts: [String] = []
        if let year, year > 0 { facts.append(String(year)) }
        if let maker = network.nonEmpty ?? studio.nonEmpty { facts.append(maker) }
        if let runtime, runtime > 0 { facts.append("\(runtime) min") }
        if let certification = certification.nonEmpty { facts.append(certification) }
        return facts.joined(separator: " · ")
    }
}

// MARK: - Releases

/// What to look for when picking a release by hand.
public enum ReleaseTarget: Sendable, Hashable {
    case movie(Int)
    case episode(Int)
    case season(seriesId: Int, season: Int)

    public var app: ArrApp {
        if case .movie = self { .radarr } else { .sonarr }
    }

    var query: [String: String] {
        switch self {
        case .movie(let id): ["movieId": String(id)]
        case .episode(let id): ["episodeId": String(id)]
        case .season(let id, let season): ["seriesId": String(id), "season": String(season)]
        }
    }
}

public struct ArrRelease: Decodable, Sendable, Hashable, Identifiable {
    /// The gateway's own; it stops working a while after the search.
    public let id: String
    public let title: String
    public let size: Double
    public let ageMinutes: Double
    /// `torrent` or `usenet`.
    public let `protocol`: String
    public let indexer: String
    public let seeders: Int?
    public let leechers: Int?
    public let quality: String
    public let resolution: Int
    public let proper: Bool
    public let repack: Bool
    @OrEmpty public var languages: [String]
    public let group: String?
    @OrEmpty public var formats: [String]
    public let score: Int
    @OrEmpty public var flags: [String]
    @OrEmpty public var rejections: [String]
    public let rejected: Bool
    /// The Arr can download it.
    public let allowed: Bool
    /// The Arr's own order, lowest best.
    public let weight: Int
    public let link: String?
    public let fullSeason: Bool
    @OrEmpty public var seasons: [Int]
    @OrEmpty public var episodes: [Int]

    /// Radarr writes `G_Freeleech`, Sonarr `Freeleech`; one list of plain names.
    public var flagNames: [String] {
        flags.map { $0.hasPrefix("G_") ? String($0.dropFirst(2)) : $0 }
    }
    public var isFreeleech: Bool { flagNames.contains { $0.caseInsensitiveCompare("Freeleech") == .orderedSame } }
    public var isTorrent: Bool { `protocol` == "torrent" }
    /// Only a web address; anything else isn't opened.
    public var webLink: URL? {
        guard let url = link.flatMap(URL.init(string:)), url.scheme == "https" || url.scheme == "http" else { return nil }
        return url
    }
    public var languageLabel: String {
        languages.count > 2 ? "Multiple languages" : languages.joined(separator: ", ")
    }
    /// "12 min", "5 h", "3 days", "2 years".
    public var ageLabel: String {
        func unit(_ n: Double, _ word: String) -> String {
            let n = Int(n)
            return n == 1 ? "1 \(word)" : "\(n) \(word)s"
        }
        let hours = ageMinutes / 60
        let days = hours / 24
        if ageMinutes < 60 { return "\(max(Int(ageMinutes), 0)) min" }
        if hours < 24 { return "\(Int(hours)) h" }
        if days < 90 { return unit(days, "day") }
        if days < 730 { return unit(days / 30, "month") }
        return unit(days / 365, "year")
    }
    /// "S02 · whole season", "S02E03".
    public var coverage: String? {
        guard !seasons.isEmpty else { return nil }
        if seasons.count > 1, let first = seasons.min(), let last = seasons.max() {
            return String(format: "S%02d to S%02d", first, last)
        }
        let season = String(format: "S%02d", seasons[0])
        if fullSeason { return "\(season) · whole season" }
        guard let first = episodes.min(), let last = episodes.max() else { return season }
        return season + (first == last ? String(format: "E%02d", first) : String(format: "E%02d to E%02d", first, last))
    }
}

public struct ReleaseSearch: Decodable, Sendable {
    public enum State: String, Decodable, Sendable { case searching, done, failed }

    public let state: State
    public let error: String?
    public let searchedAt: String?
    @OrEmpty public var releases: [ArrRelease]
}

// MARK: - Import

/// A downloaded file the Arr couldn't place by itself.
public struct ArrImportFile: Decodable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let name: String
    public let size: Double
    public let quality: String
    @OrEmpty public var languages: [String]
    public let group: String?
    /// The movie or show it was matched to.
    public let title: String?
    public let season: Int?
    @OrEmpty public var episodes: [Int]
    @OrEmpty public var rejections: [String]
    /// Matched well enough to import.
    public let ready: Bool
    /// Importing it takes another file's place.
    public let replaces: Bool

    /// "Severance S02E03", "Inception"; nil when it wasn't matched.
    public var match: String? {
        guard let title = title.nonEmpty else { return nil }
        guard let season else { return title }
        let numbers = episodes.map { String(format: "E%02d", $0) }.joined()
        return "\(title) \(String(format: "S%02d", season))\(numbers)"
    }
}

// MARK: - History

/// One line of an Arr's history.
public struct ArrHistoryEvent: Decodable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let eventType: String?
    public let date: String?
    public let sourceTitle: String?
    public let movieId: Int?
    public let seriesId: Int?
    public let episodeId: Int?
    public let quality: ArrQuality?
    @OrEmpty public var languages: [ArrNamed]
    @OrEmpty public var customFormats: [ArrNamed]
    public let customFormatScore: Int?
    /// Loose facts, many of them private (download addresses): only the ones
    /// named below are ever shown.
    private let data: [String: String?]?
    public let movie: ArrMovie?
    public let series: ArrSeries?
    public let episode: ArrEpisode?

    public enum Kind: String, CaseIterable, Sendable, Identifiable {
        case grabbed, imported, failed, deleted, renamed, ignored, other

        public var id: Self { self }
        public var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        public var symbol: String {
            switch self {
            case .grabbed: "arrow.down.circle"
            case .imported: "checkmark.circle"
            case .failed: "exclamationmark.triangle"
            case .deleted: "trash"
            case .renamed: "pencil"
            case .ignored: "eye.slash"
            case .other: "circle"
            }
        }

        /// The Arrs filter by number, and the numbers differ.
        func number(_ app: ArrApp) -> Int? {
            switch (self, app) {
            case (.grabbed, _): 1
            case (.imported, _): 3
            case (.failed, _): 4
            case (.deleted, .radarr): 6
            case (.deleted, .sonarr): 5
            case (.renamed, .radarr): 8
            case (.renamed, .sonarr): 6
            case (.ignored, .radarr): 9
            case (.ignored, .sonarr): 7
            case (.other, _): nil
            }
        }
    }

    public var kind: Kind {
        switch eventType {
        case "grabbed": .grabbed
        case "downloadFolderImported", "movieFolderImported", "seriesFolderImported": .imported
        case "downloadFailed": .failed
        case "downloadIgnored": .ignored
        case "movieFileRenamed", "episodeFileRenamed": .renamed
        case "movieFileDeleted", "episodeFileDeleted": .deleted
        default: .other
        }
    }

    public var when: Date? { date.flatMap(GatewayDate.parse) }
    /// A release name, or the last part of a path.
    public var source: String? { sourceTitle?.split(separator: "/").last.map(String.init) }
    public var app: ArrApp { movieId != nil && seriesId == nil ? .radarr : .sonarr }

    func fact(_ key: String) -> String? { (data?[key] ?? nil).nonEmpty }

    public var indexer: String? { fact("indexer")?.replacingOccurrences(of: " (Prowlarr)", with: "") }

    /// What happened, in a sentence (wording after Ruddarr's).
    public var story: String {
        let what = app == .radarr ? "Movie" : "Episode"
        let client = fact("downloadClientName") ?? fact("downloadClient") ?? "the download client"
        switch kind {
        case .grabbed: return "\(what) grabbed from \(indexer ?? "an indexer") and sent to \(client)."
        case .imported:
            return eventType == "downloadFolderImported"
                ? "\(what) downloaded and imported from \(client)." : "Imported from a folder."
        case .failed: return fact("message") ?? "The download failed."
        case .ignored: return fact("message") ?? "The download was ignored."
        case .renamed: return "The file was renamed."
        case .deleted:
            return switch fact("reason") {
            case "Manual": "The file was deleted by hand or by another app."
            case "MissingFromDisk": "The file wasn't on the disk anymore, so it was unlinked."
            case "Upgrade": "The file was replaced by a better one."
            default: "The file was deleted."
            }
        case .other: return "Something else happened."
        }
    }

    public var details: [(label: String, value: String)] {
        var rows: [(String, String)] = []
        func add(_ label: String, _ value: String?) {
            if let value = value.nonEmpty { rows.append((label, value)) }
        }
        add("Quality", quality?.name)
        add("Languages", languages.compactMap(\.name).joined(separator: ", "))
        add("Indexer", indexer)
        add("Group", fact("releaseGroup"))
        add("Formats", customFormats.compactMap(\.name).joined(separator: ", "))
        if !customFormats.isEmpty { add("Score", customFormatScore.map(ArrScore.label)) }
        add("Found by", fact("releaseSource").map { source in
            switch source {
            case "Rss": "New releases feed"
            case "Search": "Automatic search"
            case "UserInvokedSearch": "A search you started"
            case "InteractiveSearch": "Picked by hand"
            case "ReleasePush": "Pushed by another app"
            default: source
            }
        })
        add("Size", fact("size").flatMap(Double.init).map { Format.bytes($0) })
        add("When", when?.formatted(date: .abbreviated, time: .shortened))
        return rows
    }
}

// MARK: - Calls

extension APIClient {
    /// Calls that wait for an Arr's own work (a search, a lookup) outlast the usual 20 s.
    private func patient(
        _ path: String, query: [String: String] = [:], method: String = "GET", body: Data? = nil,
        seconds: TimeInterval = 60
    ) async throws -> Data {
        var request = try makeRequest(path, query: query, method: method, body: body)
        request.timeoutInterval = seconds
        return try await send(request)
    }

    public func arrLibraryData(_ app: ArrApp) async throws -> Data {
        try await patient("/v1/arr/\(app.rawValue)/library")
    }

    public func arrOptions(_ app: ArrApp) async throws -> ArrOptions {
        try await get("/v1/arr/\(app.rawValue)/options")
    }

    public func arrLookup(_ app: ArrApp, _ term: String) async throws -> [ArrLookup] {
        let kind = app == .radarr ? "movie" : "series"
        let data = try await patient("/v1/\(app.rawValue)/api/v3/\(kind)/lookup", query: ["term": term])
        return try Self.decode([ArrLookup].self, from: data)
    }

    /// The new title's id in the Arr.
    @discardableResult
    public func arrAdd(_ app: ArrApp, _ add: ArrAdd) async throws -> Int {
        struct Added: Decodable { let id: Int }
        let data = try await patient("/v1/arr/\(app.rawValue)/add", method: "POST", body: JSONBody.encode(add))
        return try Self.decode(Added.self, from: data).id
    }

    public func arrEdit(_ app: ArrApp, _ edit: ArrEdit) async throws {
        _ = try await patient("/v1/arr/\(app.rawValue)/edit", method: "POST", body: JSONBody.encode(edit))
    }

    public func sonarrSetMonitored(seriesId: Int, season: Int, _ monitored: Bool) async throws {
        struct Body: Encodable { let seriesId, season: Int; let monitored: Bool }
        _ = try await patient(
            "/v1/arr/sonarr/season", method: "POST",
            body: JSONBody.encode(Body(seriesId: seriesId, season: season, monitored: monitored)))
    }

    /// `again` asks the indexers afresh instead of showing the last search.
    public func arrReleases(_ target: ReleaseTarget, again: Bool = false) async throws -> ReleaseSearch {
        var query = target.query
        if again { query["again"] = "1" }
        let data = try await patient("/v1/arr/\(target.app.rawValue)/releases", query: query, seconds: 40)
        return try Self.decode(ReleaseSearch.self, from: data)
    }

    public func arrGrab(_ app: ArrApp, releaseId: String) async throws {
        _ = try await patient(
            "/v1/arr/\(app.rawValue)/releases/grab", method: "POST", body: JSONBody.encode(["id": releaseId]))
    }

    public func arrImportFiles(_ app: ArrApp, downloadId: String) async throws -> [ArrImportFile] {
        let data = try await patient("/v1/arr/\(app.rawValue)/import", query: ["downloadId": downloadId])
        return try Self.decode([ArrImportFile].self, from: data)
    }

    public func arrImport(_ app: ArrApp, downloadId: String, files: [Int], replace: Bool) async throws {
        struct Body: Encodable { let downloadId: String; let files: [Int]; let replace: Bool }
        _ = try await patient(
            "/v1/arr/\(app.rawValue)/import", method: "POST",
            body: JSONBody.encode(Body(downloadId: downloadId, files: files, replace: replace)))
    }

    /// Takes a movie or show out of the Arr, with its files on disk when asked.
    /// The gateway checks that `title` is still that id's.
    public func arrDelete(_ app: ArrApp, id: Int, title: String, files: Bool, exclude: Bool) async throws {
        struct Body: Encodable { let id: Int; let title: String; let files, exclude: Bool }
        _ = try await patient(
            "/v1/arr/\(app.rawValue)/delete", method: "POST",
            body: JSONBody.encode(Body(id: id, title: title, files: files, exclude: exclude)))
    }

    /// Deletes some of a title's files; the title stays.
    public func arrDeleteFiles(_ app: ArrApp, id: Int, title: String, files: [Int]) async throws {
        struct Body: Encodable { let id: Int; let title: String; let files: [Int] }
        _ = try await patient(
            "/v1/arr/\(app.rawValue)/files/delete", method: "POST",
            body: JSONBody.encode(Body(id: id, title: title, files: files)))
    }

    /// Takes a download off the Arr's list. `remove` also deletes it, with its
    /// data, from the download client; otherwise the download itself stays.
    public func arrUnqueue(_ app: ArrApp, queueId: Int, remove: Bool, block: Bool, search: Bool) async throws {
        struct Body: Encodable { let id: Int; let block, search: Bool }
        _ = try await patient(
            "/v1/arr/\(app.rawValue)/queue/\(remove ? "remove" : "ignore")", method: "POST",
            body: JSONBody.encode(Body(id: queueId, block: block, search: search)))
    }

    public func radarrFiles(movieId: Int) async throws -> [ArrFile] {
        try await get("/v1/radarr/api/v3/moviefile", query: ["movieId": String(movieId)])
    }

    public func radarrExtraFiles(movieId: Int) async throws -> [ArrExtraFile] {
        try await get("/v1/radarr/api/v3/extrafile", query: ["movieId": String(movieId)])
    }

    /// Everything that happened to one title, newest first.
    public func arrHistory(_ app: ArrApp, titleId: Int) async throws -> [ArrHistoryEvent] {
        switch app {
        case .radarr: try await get("/v1/radarr/api/v3/history/movie", query: ["movieId": String(titleId)])
        case .sonarr:
            try await get(
                "/v1/sonarr/api/v3/history/series",
                query: ["seriesId": String(titleId), "includeEpisode": "true"])
        }
    }

    public func arrHistory(_ app: ArrApp, kind: ArrHistoryEvent.Kind?, page: Int) async throws -> ArrPage<ArrHistoryEvent> {
        var query = ["page": String(page), "pageSize": "50", "sortKey": "date", "sortDirection": "descending"]
        switch app {
        case .radarr: query["includeMovie"] = "true"
        case .sonarr:
            query["includeSeries"] = "true"
            query["includeEpisode"] = "true"
        }
        if let number = kind?.number(app) { query["eventType"] = String(number) }
        return try await get("/v1/\(app.rawValue)/api/v3/history", query: query)
    }

    public func radarrCalendar(from start: Date, to end: Date) async throws -> [ArrMovie] {
        // Radarr's days are midnight UTC, which west of it is the day before.
        try await get("/v1/radarr/api/v3/calendar", query: Self.span(start.addingTimeInterval(-86_400), end))
    }

    public func sonarrCalendar(from start: Date, to end: Date) async throws -> [ArrEpisode] {
        try await get(
            "/v1/sonarr/api/v3/calendar",
            query: Self.span(start, end).merging(["includeSeries": "true"]) { a, _ in a })
    }

    private static func span(_ start: Date, _ end: Date) -> [String: String] {
        ["start": start.formatted(.iso8601), "end": end.formatted(.iso8601), "unmonitored": "true"]
    }
}
