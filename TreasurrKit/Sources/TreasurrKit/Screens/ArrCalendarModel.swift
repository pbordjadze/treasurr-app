import Foundation
import Observation

/// A release or an episode on a day.
public struct CalendarEntry: Sendable, Hashable, Identifiable {
    public enum What: Sendable, Hashable {
        case movie(ArrMovie, release: String)
        case episode(ArrEpisode)
    }

    public let what: What
    public let date: Date
    /// Episodes have a time; movie releases only a day.
    public let hasTime: Bool

    public var id: String {
        switch what {
        case .movie(let movie, let release): "movie-\(movie.id)-\(release)"
        case .episode(let episode): "episode-\(episode.id)"
        }
    }
    public var isMonitored: Bool {
        switch what {
        case .movie(let movie, _): movie.isMonitored
        case .episode(let episode): episode.isMonitored && (episode.series?.isMonitored ?? true)
        }
    }
    public var hasFile: Bool {
        switch what {
        case .movie(let movie, _): movie.hasFile == true
        case .episode(let episode): episode.hasFile == true
        }
    }
    public var title: String {
        switch what {
        case .movie(let movie, _): movie.title
        case .episode(let episode): episode.series?.title ?? "Show"
        }
    }
    public var subtitle: String {
        switch what {
        case .movie(_, let release): release
        case .episode(let episode): episode.label
        }
    }
    public var poster: String? {
        switch what {
        case .movie(let movie, _): movie.poster
        case .episode(let episode): episode.series?.poster
        }
    }
    /// "Series premiere", "Season finale".
    public var badge: String? {
        guard case .episode(let episode) = what else { return nil }
        switch episode.finaleType {
        case "series": return "Series finale"
        case "season": return "Season finale"
        case "midseason": return "Midseason finale"
        default: break
        }
        guard episode.episodeNumber == 1, episode.seasonNumber > 0 else { return nil }
        return episode.seasonNumber == 1 ? "Series premiere" : "Season premiere"
    }
    var isSpecial: Bool {
        if case .episode(let episode) = what { episode.seasonNumber == 0 } else { false }
    }
}

public struct CalendarChoices: Codable, Sendable, Equatable {
    public enum Show: String, Codable, CaseIterable, Sendable, Identifiable {
        case everything, movies, shows
        public var id: Self { self }
        public var label: String {
            switch self {
            case .everything: "Movies and shows"
            case .movies: "Movies"
            case .shows: "Shows"
            }
        }
    }

    public var show = Show.everything
    public var monitoredOnly = false
    public var hideSpecials = false
    public var premieresAndFinales = false

    public init() {}

    public var isFiltered: Bool { self != CalendarChoices() }

    func includes(_ entry: CalendarEntry) -> Bool {
        if monitoredOnly, !entry.isMonitored { return false }
        if hideSpecials, entry.isSpecial { return false }
        switch entry.what {
        case .movie: return show != .shows
        case .episode: return show != .movies && (!premieresAndFinales || entry.badge != nil)
        }
    }
}

public struct CalendarDay: Sendable, Hashable, Identifiable {
    public let day: Date
    public let entries: [CalendarEntry]
    public var id: Date { day }
}

/// Library → Calendar: when things come out, both Arrs in one list.
@MainActor
@Observable
public final class ArrCalendarModel {
    public private(set) var days: [CalendarDay] = []
    public var choices: CalendarChoices {
        didSet {
            guard choices != oldValue else { return }
            settings?.set(try? JSONEncoder().encode(choices), forKey: Self.key)
            arrange()
        }
    }
    public private(set) var error: APIError?
    public private(set) var loaded = false
    public private(set) var loading = false

    static let key = "calendar"
    private let settings: UserDefaults?
    private let calendar: Calendar
    private var entries: [String: CalendarEntry] = [:]
    /// The days asked for: `start` up to `end`.
    public private(set) var start: Date
    public private(set) var end: Date
    private var run = 0

    public init(settings: UserDefaults? = .standard, now: Date = .now, calendar: Calendar = .current) {
        self.settings = settings
        self.calendar = calendar
        let today = calendar.startOfDay(for: now)
        start = calendar.date(byAdding: .day, value: -2, to: today) ?? today
        end = calendar.date(byAdding: .day, value: 28, to: today) ?? today
        choices = settings?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(CalendarChoices.self, from: $0) }
            ?? CalendarChoices()
    }

    public func refresh(_ context: GatewayContext) async {
        await load(from: start, to: end, replacing: true, context)
    }

    /// Four more weeks.
    public func later(_ context: GatewayContext) async {
        guard !loading, loaded, let next = calendar.date(byAdding: .day, value: 28, to: end) else { return }
        await load(from: end, to: next, replacing: false, context)
    }

    /// Two weeks back.
    public func earlier(_ context: GatewayContext) async {
        guard !loading, loaded, let previous = calendar.date(byAdding: .day, value: -14, to: start) else { return }
        if await load(from: previous, to: start, replacing: false, context) {
            start = previous
            arrange()
        }
    }

    @discardableResult
    private func load(from: Date, to: Date, replacing: Bool, _ context: GatewayContext) async -> Bool {
        guard let client = context.client else { return false }
        run += 1
        let run = run
        loading = true
        defer { if run == self.run { loading = false } }
        async let moviesCall = client.radarrCalendar(from: from, to: to)
        async let episodesCall = client.sonarrCalendar(from: from, to: to)
        var failure: (any Error)?
        var fresh: [CalendarEntry] = []
        var answered = false
        do {
            fresh += Self.entries(try await moviesCall, calendar)
            answered = true
        } catch { failure = error }
        do {
            fresh += Self.entries(try await episodesCall)
            answered = true
        } catch { failure = failure ?? error }
        guard run == self.run else { return false }
        if let failure {
            if let apiError = context.report(failure) { error = apiError }
            // One Arr down: show the other's, without forgetting what was there.
            for entry in fresh { entries[entry.id] = entry }
        } else {
            error = context.report(nil)
            if replacing { entries = [:] }
            for entry in fresh { entries[entry.id] = entry }
        }
        if answered {
            loaded = true
            end = max(end, to)
        }
        arrange()
        return answered
    }

    private func arrange() {
        let (start, end) = (start, end)
        let kept = entries.values.filter { $0.date >= start && $0.date < end && choices.includes($0) }
        days = Dictionary(grouping: kept) { calendar.startOfDay(for: $0.date) }
            .map { day, entries in
                CalendarDay(day: day, entries: entries.sorted { a, b in
                    if a.date != b.date { return a.date < b.date }
                    return (a.title, a.subtitle) < (b.title, b.subtitle)
                })
            }
            .sorted { $0.day < $1.day }
    }

    nonisolated static func entries(_ movies: [ArrMovie], _ calendar: Calendar) -> [CalendarEntry] {
        movies.flatMap { movie in
            [("In cinemas", movie.inCinemas), ("Digital release", movie.digitalRelease), ("On disc", movie.physicalRelease)]
                .compactMap { label, text in
                    // Radarr's release dates are days at midnight UTC; a day stays that day here.
                    guard let day = text.flatMap({ GatewayDay.parse(String($0.prefix(10))) }) else { return nil }
                    return CalendarEntry(
                        what: .movie(movie, release: label), date: calendar.startOfDay(for: day), hasTime: false)
                }
        }
    }

    nonisolated static func entries(_ episodes: [ArrEpisode]) -> [CalendarEntry] {
        episodes.compactMap { episode in
            episode.aired.map { CalendarEntry(what: .episode(episode), date: $0, hasTime: true) }
        }
    }
}
