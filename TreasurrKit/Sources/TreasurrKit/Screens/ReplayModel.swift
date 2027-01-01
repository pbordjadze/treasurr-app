import Foundation
import Observation

/// Watch while recording (A26): recordings in progress, the TVs on their
/// Replay channels, and the remote that moves a channel. Treasurr's Live TV
/// tab (every TV) and Paul's TV (the person's own) share it.
///
/// Positions move on by themselves between reads (`displayed`), at normal
/// speed from when they were read. A seek shows where it lands straight
/// away. Seeks asked while one is on its way go after it, newest only, and
/// count from where the last one lands: three taps on "ahead 30 seconds" go
/// 90 seconds. Seeks go at least half a second apart (the gateway takes
/// about 2 a second), and taps meanwhile go as one. No Face ID: a remote
/// changes nothing that's stored.
@MainActor
@Observable
public final class ReplayModel {
    public enum Route: Sendable, Equatable {
        /// Treasurr: every TV. Moving one needs the `admin` scope.
        case owner
        /// Paul's TV: the person's own TVs.
        case family
    }

    public let route: Route
    public private(set) var recordings: [ReplayRecording] = []
    /// When the gateway read the list.
    public private(set) var updated: Date?
    public private(set) var error: APIError?
    public private(set) var loaded = false
    /// Nothing to show here: an older gateway, replays turned off, or no
    /// Live TV for this person.
    public private(set) var unavailable = false
    /// Recordings with a seek on its way, or waiting its turn.
    public private(set) var seeking: Set<String> = []
    /// Where the seek on its way (or the one waiting) lands, shown meanwhile.
    public private(set) var pending: [String: Int] = [:]
    /// The seek to send once the one on its way is back; only the newest waits.
    public private(set) var queued: [String: ReplaySeek] = [:]
    /// Why the last seek didn't go through.
    public private(set) var outcome: WriteOutcome?

    private let cache: ResponseCache
    private let pollEvery: Duration
    private let now: @Sendable () -> Date
    private var restored = false
    private var refreshRun = 0
    /// Reads in a row that failed (cancelled and overtaken ones don't count).
    private var misses = 0
    /// Polls running, oldest first; only the newest reads.
    private var pollers: [Int] = []
    private var pollerCount = 0
    /// When each recording was read, by this phone's clock: it moves on from there.
    private var since: [String: Date] = [:]
    /// No seek goes before this: half a second after the last one, or a
    /// second after one was turned away for coming too soon.
    private var seekNotBefore: ContinuousClock.Instant?
    /// Seeks that landed; only the newest one's read-again goes.
    private var landings = 0

    /// A copy on disk older than this (by this phone's clock) isn't shown:
    /// what was recording then may well be over.
    static let freshFor: TimeInterval = 15 * 60
    /// Seeks go at least this far apart: the gateway takes about 2 a second
    /// from a phone, in bursts of up to 5.
    static let seekSpacing: Duration = .milliseconds(500)
    /// A seek turned away for coming too soon (429) goes again after this, once.
    static let retryAfter: Duration = .seconds(1)
    /// The list is read again this long after a seek lands: the seek's answer
    /// has the channel's state from before it, and the playout takes a
    /// moment to pick the seek up.
    static let rereadAfter: Duration = .milliseconds(1500)

    var cacheKey: String { route == .owner ? "replay" : "family-replay" }

    /// Cheap; the cache is read in `restore()`. `pollEvery` (how often `poll`
    /// reads while something records) and `now` are for tests.
    public init(
        cache: ResponseCache = .shared, route: Route = .owner, pollEvery: Duration = .seconds(5),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.cache = cache
        self.route = route
        self.pollEvery = pollEvery
        self.now = now
    }

    /// Shows the last list from disk, once, if this phone got it recently.
    public func restore() {
        guard !restored else { return }
        restored = true
        // Both times by this phone's clock: the gateway's may be off.
        guard let saved = cache.decoded(Saved.self, cacheKey) else { return }
        let received = Date(timeIntervalSince1970: saved.received)
        guard abs(now().timeIntervalSince(received)) < Self.freshFor else { return }
        show(saved.response, readAt: received)
        loaded = true
    }

    /// The list on disk, and when this phone got it.
    struct Saved: Decodable {
        /// Seconds since 1970, by this phone's clock.
        let received: Double
        let response: ReplayList
    }

    /// Keeps the list as it came, with when this phone got it:
    /// `{"received": seconds since 1970, "response": the list}`.
    private func save(_ data: Data, receivedAt received: Date) {
        var saved = Data(#"{"received": \#(received.timeIntervalSince1970), "response": "#.utf8)
        saved.append(data)
        saved.append(Data("}".utf8))
        cache.write(cacheKey, saved)
    }

    // MARK: Reading

    public func refresh(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        do {
            let (list, data) = try await load(client)
            guard run == refreshRun else { return }
            let received = now()
            save(data, receivedAt: received)
            show(list, readAt: received)
            unavailable = false
            misses = 0
            error = context.report(nil)
        } catch {
            // Cancelled (the screen went away) or overtaken (a newer read, or
            // a seek that landed): nothing learned, and not loaded if it was
            // the first.
            guard !Task.isCancelled, run == refreshRun, let apiError = APIError.from(error) else { return }
            switch apiError {
            case .server(404, _, _), .server(403, "forbidden_scope", _):
                unavailable = true
                recordings = []
                misses = 0
                self.error = nil
            default:
                misses += 1
                self.error = context.report(apiError)
            }
        }
        loaded = true
    }

    /// Reads the list until the task is cancelled: every 5 seconds while
    /// something records, less often otherwise (`pause`). A newer `poll`
    /// (another screen on the same model) takes over while it runs; this one
    /// carries on after it.
    ///
    /// A token the gateway turns down (401) stops every poll: it stays
    /// turned down until the phone is paired again, and 20 of them in 10
    /// minutes ban the gateway's whole IP, family phones at home included.
    /// The next `poll` (the screen coming back) asks again, once.
    public func poll(_ context: any GatewayContext) async {
        pollerCount += 1
        let me = pollerCount
        pollers.append(me)
        defer { pollers.removeAll { $0 == me } }
        var asked = false
        while !Task.isCancelled {
            if pollers.last == me {
                // Turned down since this poll last asked (a newer poll's read, say).
                if asked, error?.isUnauthorized == true { return }
                asked = true
                await refresh(context)
                if error?.isUnauthorized == true { return }
            }
            let wait = Self.pause(misses: misses, unavailable: unavailable, empty: recordings.isEmpty, every: pollEvery)
            do {
                try await Task.sleep(for: wait)
            } catch {
                return  // cancelled: the screen went away
            }
        }
    }

    /// How long `poll` waits before reading again: `every` (5 seconds)
    /// while something records; three times that (15 seconds) while nothing
    /// does, since the gateway itself looks for new recordings only every 30;
    /// twelve times (a minute) while there's nothing here at all. After
    /// reads that failed in a row, twice as long each time from the second,
    /// up to six times (30 seconds).
    nonisolated static func pause(misses: Int, unavailable: Bool, empty: Bool, every: Duration) -> Duration {
        if unavailable { return every * 12 }
        let usual = empty ? every * 3 : every
        guard misses > 1 else { return usual }
        return min(usual * (1 << min(misses - 1, 6)), every * 6)
    }

    /// A recording as it is now: moved on since it was read, and at the
    /// target of a seek on its way. Nil when it isn't listed.
    public func displayed(_ id: String, at date: Date? = nil) -> ReplayRecording? {
        guard let recording = recordings.first(where: { $0.id == id }) else { return nil }
        let at = date ?? now()
        let moved = recording.advanced(by: at.timeIntervalSince(since[id] ?? updated ?? at))
        guard let target = pending[id] else { return moved }
        return moved.at(target)
    }

    private func show(_ list: ReplayList, readAt read: Date) {
        recordings = list.recordings
        updated = list.updated ?? read
        since = Dictionary(list.recordings.map { ($0.id, read) }, uniquingKeysWith: { first, _ in first })
    }

    private func load(_ client: APIClient) async throws -> (ReplayList, Data) {
        switch route {
        case .owner: return try await client.replay()
        case .family: return try await client.familyReplay()
        }
    }

    // MARK: Moving

    /// Moves a recording's Replay channel. Where it lands shows straight
    /// away. While a seek is on its way (or waiting its turn) this one waits
    /// (only the newest does), counted from where the last one lands. Seeks
    /// go at least half a second apart, and one turned away for coming too
    /// soon goes again a second later, once, with any taps meanwhile. True
    /// when it went through, or waits its turn.
    @discardableResult
    public func seek(_ id: String, _ move: ReplaySeek, _ context: any GatewayContext) async -> Bool {
        guard let client = context.client, let current = displayed(id) else { return false }
        guard let target = current.target(of: move) else {
            outcome = WriteOutcome(message: notWatching(current), succeeded: false)
            return false
        }
        pending[id] = target
        if seeking.contains(id) {
            queued[id] = move == .live ? .live : .to(target)
            return true
        }
        seeking.insert(id)
        var request = move
        var retried = false
        var landedAny = false
        var failure: (any Error)?
        while true {
            do {
                try await waitToSeek()
                // Taps while it waited go as one: the newest counts from all of them.
                if let newer = queued.removeValue(forKey: id) { request = newer }
                seekNotBefore = .now + Self.seekSpacing
                let landed = try await send(client, id, request)
                context.noteSuccess()
                // A read sent before this seek landed would move it back.
                refreshRun += 1
                replace(landed.afterSeek())
                landedAny = true
                retried = false
                guard let newer = queued.removeValue(forKey: id) else { break }
                request = newer
            } catch APIError.server(429, _, _) where !retried {
                // Too many at once: again in a moment, still showing where it
                // lands, with any taps meanwhile.
                retried = true
                seekNotBefore = .now + Self.retryAfter
            } catch {
                failure = error
                break
            }
        }
        // Done (or refused): what's shown is the gateway's again, and the
        // next tap starts afresh.
        seeking.remove(id)
        pending[id] = nil
        queued[id] = nil
        if landedAny { readAgainSoon(context) }
        guard let failure else { return true }
        guard let apiError = APIError.from(failure) else { return false }  // cancelled
        context.note(apiError)
        outcome = WriteOutcome(message: message(apiError, current), succeeded: false)
        // Over (404), or nobody on it any more (409): show it as it is.
        if case .server(let status, _, _) = apiError, status == 404 || status == 409 {
            await refresh(context)
        }
        return false
    }

    /// Waits for a seek's turn (`seekNotBefore`).
    private func waitToSeek() async throws {
        guard let at = seekNotBefore, at > .now else { return }
        try await Task.sleep(until: at, clock: .continuous)
    }

    /// Reads the list again a moment after a seek landed (`rereadAfter`), for
    /// the channel's state after it. Only after the newest landing, and not
    /// while a seek is on its way: that one reads again when it lands.
    private func readAgainSoon(_ context: any GatewayContext) {
        landings += 1
        let landing = landings
        Task { [weak self] in
            try? await Task.sleep(for: Self.rereadAfter)
            guard let self, landing == self.landings, self.seeking.isEmpty else { return }
            await self.refresh(context)
        }
    }

    private func send(_ client: APIClient, _ id: String, _ seek: ReplaySeek) async throws -> ReplayRecording {
        switch route {
        case .owner: return try await client.seekReplay(id: id, seek)
        case .family: return try await client.familySeekReplay(id: id, seek)
        }
    }

    private func replace(_ recording: ReplayRecording) {
        guard let index = recordings.firstIndex(where: { $0.id == recording.id }) else { return }
        recordings[index] = recording
        since[recording.id] = now()
    }

    /// Nobody's TV is on its Replay channel, in each app's words.
    private func notWatching(_ recording: ReplayRecording) -> String {
        switch route {
        case .owner:
            guard let tv = recording.tvChannel.nonEmpty else { return "No TV is on its Replay channel right now." }
            return "No TV is on \(tv) right now."
        case .family:
            return "Your TV isn't on \(recording.familyChannel) right now."
        }
    }

    /// Treasurr says it in the gateway's words, Paul's TV in plain ones.
    private func message(_ error: APIError, _ recording: ReplayRecording) -> String {
        if case .server(409, "not_watching", _) = error { return notWatching(recording) }
        if case .server(404, _, _) = error { return "That recording is over." }
        switch route {
        case .owner: return LiveTVModel.message(error)
        case .family: return error.familyMessage
        }
    }
}
