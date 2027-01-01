import Foundation
import Observation

/// Activity → Watched: the gateway's newest finished plays, grouped by day.
/// The gateway serves them from its cache, so refreshing costs the box nothing;
/// the last good copy shows first.
@MainActor
@Observable
public final class PlaysModel {
    public private(set) var days: [PlayDay] = []
    public private(set) var stale = false
    public private(set) var error: APIError?
    public private(set) var loaded = false
    /// The gateway is older than `/v1/stats/plays` and needs a deploy.
    public private(set) var unavailable = false

    private let cache: ResponseCache
    private let calendar: Calendar
    private var restored = false
    private var refreshRun = 0

    static let cacheKey = "stat-plays"

    /// Cheap; the cache is read in `restore()`.
    public init(cache: ResponseCache = .shared, calendar: Calendar = .current) {
        self.cache = cache
        self.calendar = calendar
    }

    /// Shows the last plays from disk, once.
    public func restore() {
        guard !restored else { return }
        restored = true
        if let envelope = cache.decoded(Envelope<[RecentPlay]>.self, Self.cacheKey) {
            show(envelope)
            loaded = true
        }
    }

    public func refresh(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        do {
            let data = try await client.fetch("/v1/stats/plays")
            let envelope = try APIClient.decode(Envelope<[RecentPlay]>.self, from: data)
            guard run == refreshRun else { return }
            cache.write(Self.cacheKey, data)
            show(envelope)
            unavailable = false
            error = context.report(nil)
        } catch {
            guard run == refreshRun else { return }
            switch APIError.from(error) {
            case .server(404, _, _):
                unavailable = true
                self.error = nil
            case .server(503, "upstream_down", _):
                // Not collected yet; keep whatever is shown.
                break
            default:
                if let apiError = context.report(error) { self.error = apiError }
            }
        }
        loaded = true
    }

    private func show(_ envelope: Envelope<[RecentPlay]>) {
        days = PlayDay.group(envelope.data, calendar: calendar)
        stale = envelope.stale
    }
}

/// The plays that started on one day, newest first.
public struct PlayDay: Sendable, Hashable, Identifiable {
    /// The start of the day, in the phone's calendar.
    public let day: Date
    public let plays: [RecentPlay]

    public var id: Date { day }

    static func group(_ plays: [RecentPlay], calendar: Calendar) -> [PlayDay] {
        var days: [PlayDay] = []
        for play in plays.sorted(by: { $0.start > $1.start }) {
            let day = calendar.startOfDay(for: play.start)
            if let last = days.last, last.day == day {
                days[days.count - 1] = PlayDay(day: day, plays: last.plays + [play])
            } else {
                days.append(PlayDay(day: day, plays: [play]))
            }
        }
        return days
    }
}
