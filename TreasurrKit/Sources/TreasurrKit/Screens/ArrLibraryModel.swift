import Foundation
import Observation

// The whole library, sorted and filtered on the phone. The orders and filters,
// and how they're worked out, follow Ruddarr's (MIT, © 2024-2026 Till Krüss; the
// licence is in the app under Settings → Acknowledgements).

/// A movie or a show in a library grid.
public protocol LibraryTitle: Decodable, Sendable, Hashable, Identifiable where ID == Int {
    associatedtype Order: LibraryOrder where Order.Title == Self
    associatedtype Filter: LibraryFilter where Filter.Title == Self

    static var app: ArrApp { get }
    var title: String { get }
    var sortTitle: String? { get }
    var poster: String? { get }
    var rootFolderPath: String? { get }
    var qualityProfileId: Int? { get }
    var tags: [Int] { get }
    var isMonitored: Bool { get }
    /// "Downloaded", "9 of 14 episodes downloaded".
    var gridState: MediaState? { get }
    /// Its page on other sites.
    var links: [TitleSite] { get }
}

/// A title's page on another site.
public struct TitleSite: Sendable, Hashable, Identifiable {
    public let name: String
    public let url: URL
    public var id: String { name }

    init?(_ name: String, _ address: String) {
        guard let url = URL(string: address) else { return nil }
        self.name = name
        self.url = url
    }
}

public protocol LibraryOrder: RawRepresentable, CaseIterable, Codable, Sendable, Hashable, Identifiable
where RawValue == String, AllCases == [Self] {
    associatedtype Title
    static var byTitle: Self { get }
    static var initial: Self { get }
    var label: String { get }
    var symbol: String { get }
    /// Bigger sorts first when descending; titles are compared apart.
    func key(_ title: Title) -> Double
}

public protocol LibraryFilter: RawRepresentable, CaseIterable, Codable, Sendable, Hashable, Identifiable
where RawValue == String, AllCases == [Self] {
    associatedtype Title
    static var all: Self { get }
    var label: String { get }
    var symbol: String { get }
    func includes(_ title: Title) -> Bool
}

/// RFC 3339 dates as sortable numbers, without a date formatter per title.
enum QuickDate {
    /// `2026-05-01T10:00:00Z` as 20260501100000; 0 for none.
    static func number(_ text: String?) -> Double {
        guard let text else { return 0 }
        var value = 0.0
        var digits = 0
        for byte in text.utf8 where byte >= 48 && byte <= 57 {
            value = value * 10 + Double(byte - 48)
            digits += 1
            if digits == 14 { break }
        }
        return digits < 8 ? 0 : value * pow(10, Double(14 - digits))
    }
}

extension ArrMovie: LibraryTitle {
    public static let app = ArrApp.radarr
    public var gridState: MediaState? { fileState }
    public var links: [TitleSite] {
        let imdb = imdbId.nonEmpty.map(APIClient.escape)
        let trailer = youTubeTrailerId.nonEmpty.map(APIClient.escape)
        return [
            trailer.flatMap { TitleSite("Trailer", "https://www.youtube.com/watch?v=\($0)") },
            imdb.flatMap { TitleSite("IMDb", "https://www.imdb.com/title/\($0)") },
            tmdbId.flatMap { TitleSite("Letterboxd", "https://letterboxd.com/tmdb/\($0)") },
            imdb.flatMap { TitleSite("Trakt", "https://app.trakt.tv/movies/\($0)") },
            tmdbId.flatMap { TitleSite("TMDB", "https://www.themoviedb.org/movie/\($0)") },
        ].compactMap { $0 }
    }

    public enum Order: String, LibraryOrder {
        case byTitle, byYear, byAdded, byRating, byGrabbed, bySize, byRelease

        public static let initial = Order.byAdded
        public var id: Self { self }
        public var label: String {
            switch self {
            case .byTitle: "Title"
            case .byYear: "Year"
            case .byAdded: "Added"
            case .byRating: "Rating"
            case .byGrabbed: "Downloaded"
            case .bySize: "File size"
            case .byRelease: "Digital release"
            }
        }
        public var symbol: String {
            switch self {
            case .byTitle: "textformat.abc"
            case .byYear: "calendar"
            case .byAdded: "calendar.badge.plus"
            case .byRating: "star"
            case .byGrabbed: "arrow.down.circle"
            case .bySize: "internaldrive"
            case .byRelease: "play.tv"
            }
        }
        public func key(_ movie: ArrMovie) -> Double {
            switch self {
            case .byTitle: 0
            case .byYear: Double(movie.year ?? 0)
            case .byAdded: QuickDate.number(movie.added)
            case .byRating: movie.ratings?.movieScore ?? 0
            case .byGrabbed: QuickDate.number(movie.movieFile?.dateAdded)
            case .bySize: movie.sizeOnDisk ?? 0
            case .byRelease: QuickDate.number(movie.digitalRelease)
            }
        }
    }

    public enum Filter: String, LibraryFilter {
        case all, monitored, unmonitored, downloaded, wanted, missing, dangling

        public var id: Self { self }
        public var label: String {
            switch self {
            case .all: "All movies"
            case .monitored: "Monitored"
            case .unmonitored: "Not monitored"
            case .downloaded: "Downloaded"
            case .wanted: "Wanted"
            case .missing: "Missing"
            case .dangling: "Forgotten"
            }
        }
        public var symbol: String {
            switch self {
            case .all: "rectangle.stack"
            case .monitored: "bookmark.fill"
            case .unmonitored: "bookmark"
            case .downloaded: "internaldrive"
            case .wanted: "sparkle.magnifyingglass"
            case .missing: "exclamationmark.magnifyingglass"
            case .dangling: "questionmark.square"
            }
        }
        /// Wanted: monitored without a file. Missing: wanted and already out.
        /// Forgotten: no file, and not monitored either.
        public func includes(_ movie: ArrMovie) -> Bool {
            let has = movie.hasFile == true
            return switch self {
            case .all: true
            case .monitored: movie.isMonitored
            case .unmonitored: !movie.isMonitored
            case .downloaded: has
            case .wanted: movie.isMonitored && !has
            case .missing: movie.isMonitored && !has && movie.isAvailable == true
            case .dangling: !movie.isMonitored && !has
            }
        }
    }
}

extension ArrSeries: LibraryTitle {
    public static let app = ArrApp.sonarr
    public var gridState: MediaState? {
        episodesState ?? MediaState(status == "upcoming" ? "Not started yet" : "Nothing monitored", .quiet)
    }
    public var links: [TitleSite] {
        let imdb = imdbId.nonEmpty.map(APIClient.escape)
        return [
            imdb.flatMap { TitleSite("IMDb", "https://www.imdb.com/title/\($0)") },
            imdb.flatMap { TitleSite("Trakt", "https://app.trakt.tv/shows/\($0)") },
            tvdbId.flatMap { TitleSite("TVDB", "https://www.thetvdb.com/?tab=series&id=\($0)") },
            tmdbId.flatMap { $0 > 0 ? TitleSite("TMDB", "https://www.themoviedb.org/tv/\($0)") : nil },
        ].compactMap { $0 }
    }

    public enum Order: String, LibraryOrder {
        case byTitle, byYear, byAdded, byRating, bySize, byNextAiring, byPreviousAiring

        public static let initial = Order.byAdded
        public var id: Self { self }
        public var label: String {
            switch self {
            case .byTitle: "Title"
            case .byYear: "Year"
            case .byAdded: "Added"
            case .byRating: "Rating"
            case .bySize: "File size"
            case .byNextAiring: "Next episode"
            case .byPreviousAiring: "Latest episode"
            }
        }
        public var symbol: String {
            switch self {
            case .byTitle: "textformat.abc"
            case .byYear: "calendar"
            case .byAdded: "calendar.badge.plus"
            case .byRating: "star"
            case .bySize: "internaldrive"
            case .byNextAiring: "clock"
            case .byPreviousAiring: "clock.arrow.circlepath"
            }
        }
        public func key(_ show: ArrSeries) -> Double {
            switch self {
            case .byTitle: 0
            case .byYear: Double(show.year ?? 0)
            case .byAdded: QuickDate.number(show.added)
            case .byRating: show.ratings?.showScore ?? 0
            case .bySize: show.statistics?.sizeOnDisk ?? 0
            // Soonest first; shows with nothing coming go last.
            case .byNextAiring: show.nextAiring == nil ? -.infinity : -QuickDate.number(show.nextAiring)
            case .byPreviousAiring: QuickDate.number(show.previousAiring)
            }
        }
    }

    public enum Filter: String, LibraryFilter {
        case all, monitored, unmonitored, continuing, ended, missing, dangling

        public var id: Self { self }
        public var label: String {
            switch self {
            case .all: "All shows"
            case .monitored: "Monitored"
            case .unmonitored: "Not monitored"
            case .continuing: "Continuing"
            case .ended: "Ended"
            case .missing: "Missing episodes"
            case .dangling: "Forgotten"
            }
        }
        public var symbol: String {
            switch self {
            case .all: "rectangle.stack"
            case .monitored: "bookmark.fill"
            case .unmonitored: "bookmark"
            case .continuing: "play.fill"
            case .ended: "stop.fill"
            case .missing: "exclamationmark.magnifyingglass"
            case .dangling: "questionmark.square"
            }
        }
        public func includes(_ show: ArrSeries) -> Bool {
            let wanted = show.statistics?.episodeCount ?? 0
            return switch self {
            case .all: true
            case .monitored: show.isMonitored
            case .unmonitored: !show.isMonitored
            case .continuing: show.status == "continuing"
            case .ended: show.status == "ended"
            case .missing: wanted > (show.statistics?.episodeFileCount ?? 0)
            case .dangling: !show.isMonitored && wanted == 0
            }
        }
    }
}

/// How a library is shown, remembered between launches.
public struct LibraryChoices<Title: LibraryTitle>: Codable, Sendable, Equatable {
    public var order = Title.Order.initial
    public var ascending = false
    public var filter = Title.Filter.all
    public var folder: String?
    public var tag: Int?
    public var profile: Int?

    public init() {}

    public var isFiltered: Bool { filter != .all || folder != nil || tag != nil || profile != nil }

    public mutating func clearFilters() {
        filter = .all
        folder = nil
        tag = nil
        profile = nil
    }

    /// The titles to show, in order.
    public func apply(_ titles: [Title], search: String = "") -> [Title] {
        let words = Self.fold(search).split(separator: " ")
        let kept = titles.filter { title in
            guard filter.includes(title) else { return false }
            if let folder, ArrFolder.trimmed(title.rootFolderPath ?? "") != ArrFolder.trimmed(folder) { return false }
            if let tag, !title.tags.contains(tag) { return false }
            if let profile, title.qualityProfileId != profile { return false }
            guard !words.isEmpty else { return true }
            let name = Self.fold(title.title)
            return words.allSatisfy { name.contains($0) }
        }
        let names = kept.map { (title: $0, name: $0.sortTitle ?? $0.title.lowercased(), key: order.key($0)) }
        let sorted = names.sorted { a, b in
            if order != .byTitle, a.key != b.key { return ascending ? a.key < b.key : a.key > b.key }
            if order == .byTitle, !ascending { return a.name > b.name }
            return a.name < b.name
        }
        return sorted.map(\.title)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// A library tab: every movie or every show. Opens on the last copy, like the
/// other screens, and keeps it when the gateway doesn't answer.
@MainActor
@Observable
public final class LibraryModel<Title: LibraryTitle> {
    public private(set) var titles: [Title] = []
    /// What the grid shows.
    public private(set) var visible: [Title] = []
    public var choices: LibraryChoices<Title> {
        didSet {
            guard choices != oldValue else { return }
            settings?.set(try? JSONEncoder().encode(choices), forKey: Self.choicesKey)
            arrange()
        }
    }
    public var search = "" {
        didSet { if search != oldValue { arrange() } }
    }
    public private(set) var options: ArrOptions?
    public private(set) var error: APIError?
    public private(set) var loaded = false

    private let cache: ResponseCache
    private let settings: UserDefaults?
    private var restored = false
    private var refreshRun = 0

    static var cacheKey: String { "\(Title.app.rawValue)-library" }
    static var choicesKey: String { "library-\(Title.app.rawValue)" }

    public init(cache: ResponseCache = .shared, settings: UserDefaults? = .standard) {
        self.cache = cache
        self.settings = settings
        choices = settings?.data(forKey: Self.choicesKey)
            .flatMap { try? JSONDecoder().decode(LibraryChoices<Title>.self, from: $0) } ?? LibraryChoices()
    }

    /// Shows the last copy from disk, once.
    public func restore() {
        guard !restored else { return }
        restored = true
        guard let cached = cache.decoded([Title].self, Self.cacheKey) else { return }
        titles = cached
        loaded = true
        arrange()
    }

    public func refresh(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        do {
            let data = try await client.arrLibraryData(Title.app)
            // A few thousand titles take a moment to read; not on the main thread.
            let fresh = try await Self.read(data)
            guard run == refreshRun else { return }
            titles = fresh
            loaded = true
            cache.write(Self.cacheKey, data)
            error = context.report(nil)
            arrange()
        } catch {
            guard run == refreshRun else { return }
            if let apiError = context.report(error) { self.error = apiError }
            return
        }
        // Only names for the filters, so the grid doesn't wait for them.
        if let fresh = try? await client.arrOptions(Title.app) { options = fresh }
    }

    nonisolated private static func read(_ data: Data) async throws -> [Title] {
        try await Task.detached(priority: .userInitiated) {
            try APIClient.decode([Title].self, from: data)
        }.value
    }

    private func arrange() {
        visible = choices.apply(titles, search: search)
    }

    /// The folders titles are in; a choice only when there's more than one.
    public var folders: [String] {
        Array(Set(titles.compactMap { $0.rootFolderPath.map(ArrFolder.trimmed) })).sorted()
    }

    /// "412 movies", "12 of 412 movies".
    public var summary: String {
        let noun = Title.app == .radarr ? "movie" : "show"
        let all = titles.count == 1 ? "1 \(noun)" : "\(Format.count(titles.count)) \(noun)s"
        return visible.count == titles.count ? all : "\(Format.count(visible.count)) of \(all)"
    }
}
