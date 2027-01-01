import Foundation
@testable import TreasurrKit

/// Example gateway responses. The shapes are the gateway's; the people, titles, ids
/// and numbers are invented. Never put a real response here: this repository is public.
enum Fixtures {
    static func data(_ name: String) -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { fatalError("Missing fixture \(name).json") }
        return data
    }

    static func load<T: Decodable>(_ type: T.Type, _ name: String) -> T {
        do {
            return try APIClient.decode(type, from: data(name))
        } catch {
            fatalError("Fixture \(name).json doesn't decode as \(T.self): \(error)")
        }
    }

    static var dashboard: Dashboard { load(Dashboard.self, "dashboard") }
    static var watch: Envelope<WatchSeries> { load(Envelope<WatchSeries>.self, "stat-watch") }
    static var topShows: Envelope<[Ranked]> { load(Envelope<[Ranked]>.self, "stat-top-shows") }
    static var topMovies: Envelope<[Ranked]> { load(Envelope<[Ranked]>.self, "stat-top-movies") }
    static var users: Envelope<[Ranked]> { load(Envelope<[Ranked]>.self, "stat-users") }
    static var heatmap: Envelope<Heatmap> { load(Envelope<Heatmap>.self, "stat-heatmap") }
    static var streaks: Envelope<Streaks> { load(Envelope<Streaks>.self, "stat-streaks") }
    static var library: Envelope<LibraryStats> { load(Envelope<LibraryStats>.self, "stat-library") }
    static var growth: Envelope<Growth> { load(Envelope<Growth>.self, "stat-growth") }
    static var upcoming: Envelope<[UpcomingItem]> { load(Envelope<[UpcomingItem]>.self, "stat-upcoming") }
    static var torrents: Envelope<TorrentStats> { load(Envelope<TorrentStats>.self, "stat-torrents") }
    static var disk: Envelope<DiskStats> { load(Envelope<DiskStats>.self, "stat-disk") }
    static var uptime: Envelope<UptimeStats> { load(Envelope<UptimeStats>.self, "stat-uptime") }
    static var me: Me { load(Me.self, "me") }
    static var playback: Envelope<PlaybackStats> { load(Envelope<PlaybackStats>.self, "stat-playback") }
    static var plays: Envelope<[RecentPlay]> { load(Envelope<[RecentPlay]>.self, "stat-plays") }
    static var suggestions: Envelope<Suggestions> { load(Envelope<Suggestions>.self, "stat-suggestions") }
}
