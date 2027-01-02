import Foundation
import Observation

/// Sorting and filtering the releases of a search, after Ruddarr's (MIT,
/// © 2024-2026 Till Krüss).
public struct ReleaseChoices: Codable, Sendable, Equatable {
    public enum Order: String, Codable, CaseIterable, Sendable, Identifiable {
        case byWeight, byAge, byQuality, bySeeders, bySize, byScore

        public var id: Self { self }
        public var label: String {
            switch self {
            case .byWeight: "Best first"
            case .byAge: "Age"
            case .byQuality: "Quality"
            case .bySeeders: "Seeders"
            case .bySize: "File size"
            case .byScore: "Format score"
            }
        }
        public var symbol: String {
            switch self {
            case .byWeight: "scalemass"
            case .byAge: "calendar"
            case .byQuality: "slider.horizontal.3"
            case .bySeeders: "person.wave.2"
            case .bySize: "internaldrive"
            case .byScore: "number"
            }
        }
        /// Lowest first is this order's natural way round.
        var startsLow: Bool { self == .byWeight || self == .byAge }

        func key(_ release: ArrRelease) -> Double {
            switch self {
            case .byWeight: Double(release.weight)
            case .byAge: release.ageMinutes
            case .byQuality: Double(release.resolution)
            case .bySeeders: Double(release.seeders ?? 0)
            case .bySize: release.size
            case .byScore: Double(release.score)
            }
        }
    }

    public enum Pack: String, Codable, CaseIterable, Sendable, Identifiable {
        case any, episode, season, seasons

        public var id: Self { self }
        public var label: String {
            switch self {
            case .any: "Any"
            case .episode: "Episodes"
            case .season: "Whole season"
            case .seasons: "Several seasons"
            }
        }
        func includes(_ release: ArrRelease) -> Bool {
            switch self {
            case .any: true
            case .episode: !release.fullSeason && release.seasons.count <= 1
            case .season: release.fullSeason && release.seasons.count <= 1
            case .seasons: release.seasons.count > 1
            }
        }
    }

    public var order = Order.byWeight
    /// Turned round from the order's natural way.
    public var reversed = false
    public var indexer: String?
    public var quality: String?
    public var language: String?
    public var `protocol`: String?
    public var format: String?
    public var group: String?
    public var pack = Pack.any
    public var approvedOnly = false
    public var freeleechOnly = false

    public init() {}

    public var isFiltered: Bool {
        indexer != nil || quality != nil || language != nil || `protocol` != nil || format != nil || group != nil
            || pack != .any || approvedOnly || freeleechOnly
    }

    public mutating func clearFilters() {
        let (order, reversed) = (order, reversed)
        self = ReleaseChoices()
        self.order = order
        self.reversed = reversed
    }

    public func apply(_ releases: [ArrRelease], search: String = "") -> [ArrRelease] {
        let words = search.lowercased().split(whereSeparator: { $0 == " " || $0 == "." })
        let up = order.startsLow != reversed
        return releases.filter { release in
            (indexer == nil || release.indexer == indexer)
                && (quality == nil || release.quality == quality)
                && (language == nil || release.languages.contains(language!))
                && (`protocol` == nil || release.protocol == `protocol`)
                && (format == nil || release.formats.contains(format!))
                && (group == nil || release.group?.caseInsensitiveCompare(group!) == .orderedSame)
                && pack.includes(release)
                && (!approvedOnly || !release.rejected)
                && (!freeleechOnly || release.isFreeleech)
                && words.allSatisfy { release.title.lowercased().contains($0) }
        }
        .sorted { a, b in
            let (x, y) = (order.key(a), order.key(b))
            if x != y { return up ? x < y : x > y }
            return a.weight < b.weight
        }
    }
}

/// Picking a release by hand. The gateway searches in the background and
/// answers "searching" until the indexers have; the model keeps asking.
@MainActor
@Observable
public final class ReleasesModel {
    public let target: ReleaseTarget
    public private(set) var releases: [ArrRelease] = []
    public private(set) var visible: [ArrRelease] = []
    public private(set) var searching = false
    public private(set) var loaded = false
    /// Why the search failed, in words.
    public private(set) var problem: String?
    public private(set) var outcome: WriteOutcome?
    /// The release being sent to the download client.
    public private(set) var grabbing: String?
    /// Releases sent this time.
    public private(set) var grabbed: Set<String> = []
    public var choices: ReleaseChoices {
        didSet {
            guard choices != oldValue else { return }
            // Filters are about one search; only the order is remembered.
            var kept = ReleaseChoices()
            kept.order = choices.order
            kept.reversed = choices.reversed
            settings?.set(try? JSONEncoder().encode(kept), forKey: Self.key)
            arrange()
        }
    }
    public var search = "" {
        didSet { if search != oldValue { arrange() } }
    }

    static let key = "release-order"
    /// A search that takes longer than this isn't coming back.
    static let patience: TimeInterval = 180

    private let settings: UserDefaults?
    private let pause: Duration
    private var run = 0

    public init(_ target: ReleaseTarget, settings: UserDefaults? = .standard, pause: Duration = .seconds(1)) {
        self.target = target
        self.settings = settings
        self.pause = pause
        choices = settings?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(ReleaseChoices.self, from: $0) }
            ?? ReleaseChoices()
    }

    public func load(again: Bool = false, _ context: GatewayContext) async {
        guard let client = context.client else { return }
        run += 1
        let run = run
        searching = true
        problem = nil
        defer { if run == self.run { searching = false } }
        let started = Date.now
        var again = again
        do {
            while true {
                let answer = try await client.arrReleases(target, again: again)
                guard run == self.run else { return }
                again = false
                _ = context.report(nil)
                switch answer.state {
                case .done:
                    releases = answer.releases
                    loaded = true
                    arrange()
                    return
                case .failed:
                    problem = answer.error.nonEmpty ?? "The search didn't work. Try again in a moment."
                    return
                case .searching:
                    guard Date.now.timeIntervalSince(started) < Self.patience else {
                        problem = "The indexers are taking too long. Try again in a moment."
                        return
                    }
                    try await Task.sleep(for: pause)
                }
            }
        } catch {
            guard run == self.run else { return }
            if let apiError = context.report(error) { problem = apiError.localizedDescription }
        }
    }

    public func grab(_ release: ArrRelease, _ context: GatewayContext) async -> Bool {
        guard grabbing == nil else { return false }
        grabbing = release.id
        defer { grabbing = nil }
        let app = target.app
        let name = shortName(release.title)
        let result = await context.write("Download \(name)", done: "Downloading \(name)") { client in
            try await client.arrGrab(app, releaseId: release.id)
        }
        guard let result else { return false }
        outcome = result
        if result.succeeded { grabbed.insert(release.id) }
        return result.succeeded
    }

    /// The values a filter can take, from this search.
    public func values(_ of: (ArrRelease) -> [String]) -> [String] {
        Array(Set(releases.flatMap(of))).filter { !$0.isEmpty }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func arrange() {
        visible = choices.apply(releases, search: search)
    }
}
