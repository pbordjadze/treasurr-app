import Foundation
import Observation

/// What they're in the middle of, for the Library's first row.
@MainActor
@Observable
public final class FamilyContinueModel {
    public private(set) var videos: [FamilyVideo] = []

    private let cache: ResponseCache
    private var run = 0
    static let cacheKey = "family-continue"

    public init(cache: ResponseCache = .shared) {
        self.cache = cache
    }

    public func restore() {
        guard videos.isEmpty, run == 0 else { return }
        videos = cache.decoded(FamilyVideoList.self, Self.cacheKey)?.videos ?? []
    }

    /// Without an answer the last list stays: the rest of the Library says what's wrong.
    public func refresh(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        run += 1
        let mine = run
        do {
            let (list, data) = try await client.familyContinue()
            guard mine == run else { return }
            cache.write(Self.cacheKey, data)
            videos = list.videos
        } catch {
            guard mine == run else { return }
            if case .server(404, _, _)? = error as? APIError { videos = [] }  // turned off
        }
    }
}

/// What can be watched on a title's page: the film, or an episode, and a show's
/// seasons once they're opened.
@MainActor
@Observable
public final class FamilyToWatchModel {
    public private(set) var video: FamilyVideo?
    /// The episodes of a season, once they've come.
    public private(set) var episodes: [Int: [FamilyVideo]] = [:]
    /// A season that's open on the page.
    public private(set) var open: Int?
    /// Why its episodes aren't there, in plain words.
    public private(set) var problem: String?

    public init() {}

    public func load(_ title: FamilyTitle, _ context: any GatewayContext) async {
        guard let client = context.client else { return }
        do {
            video = try await client.familyWhatToPlay(title.kind, title.tmdbId)
        } catch {
            // Not here (any more), or playing is turned off. Otherwise what was there stays.
            if case .server(404, _, _)? = error as? APIError { video = nil }
        }
        if let open { await load(season: open, title, context) }
    }

    public func toggle(season: Int, _ title: FamilyTitle, _ context: any GatewayContext) async {
        problem = nil
        open = open == season ? nil : season
        if open != nil { await load(season: season, title, context) }
    }

    private func load(season: Int, _ title: FamilyTitle, _ context: any GatewayContext) async {
        guard let client = context.client else { return }
        do {
            let list = try await client.familyEpisodes(show: title.tmdbId, season: season)
            episodes[season] = list
            if open == season { problem = nil }
        } catch {
            guard open == season, episodes[season] == nil, let error = APIError.from(error) else { return }
            context.note(error)
            problem = error.familyMessage
        }
    }
}

/// A film or episode playing on this phone. The player says where it is; this
/// asks the server for streams and tells it about the place.
@MainActor
@Observable
public final class FamilyPlayModel {
    public enum Phase: Sendable, Equatable {
        case idle
        case starting
        /// A new `PlayStart` is a new stream: the player loads it.
        case playing(PlayStart)
        /// The picture was lost, and it's being fetched again.
        case recovering
        /// Plain words; "Try again" makes sense.
        case failed(String)
        /// Played to the end.
        case finished
    }

    /// What the player screen shows; nil while it's closed.
    public private(set) var video: FamilyVideo?
    public private(set) var phase: Phase = .idle
    public private(set) var next: FamilyVideo?
    public private(set) var sound: [FamilyTrack] = []
    public private(set) var subtitles: [FamilyTrack] = []
    /// The subtitles that are on.
    public private(set) var subtitle: FamilyTrack?
    /// How those are that wait, for this stream.
    private var waiting: WaitingSubtitles?
    /// Something they chose that didn't work, while the film plays on.
    public private(set) var note: String?
    /// Counts what was stopped, once the server knows: lists of places change.
    public private(set) var stopped = 0
    /// The next episode may start by itself: not for ever with nobody there.
    public private(set) var goesOn = true

    /// This phone shows AV1 by itself. The app finds out.
    public var av1 = false
    /// It shows on a TV, and hardly any TV shows AV1.
    public var onTV = false

    /// What the server keeps for this phone, also while another one is fetched.
    private var held: PlayStart?
    /// Where it is, in seconds.
    private var at = 0
    private var run = 0
    private var starting: Task<PlayStart, any Error>?
    private var recoveries = 0
    private var steadySince = 0
    private var unattended = 0
    /// By name, so that the next episode gets the same.
    private var wantedSound: String?
    private var wantedSubtitle: String?

    private let recoverAfter: Duration
    static let maxRecoveries = 3
    /// Having played on for this many seconds, a new loss is new trouble.
    static let steadyAfter = 120
    static let maxUnattended = 4

    public init(recoverAfter: Duration = .seconds(2)) {
        self.recoverAfter = recoverAfter
    }

    public var stream: PlayStart? {
        if case .playing(let stream) = phase { return stream }
        return nil
    }

    /// They chose subtitles that aren't there yet.
    public var subtitlesComing: Bool {
        subtitle?.waits == true && waiting != .ready
    }

    /// What the player should show now.
    public var shownSubtitle: FamilyTrack? { subtitlesComing ? nil : subtitle }

    // MARK: Starting

    /// Opens the player. `fromStart`: not where they were.
    public func play(_ new: FamilyVideo, fromStart: Bool = false, _ context: any GatewayContext) async {
        unattended = 0
        wantedSound = nil
        wantedSubtitle = nil
        await begin(new, at: fromStart || !new.started ? 0 : new.at, context)
    }

    /// The next episode. `byItself`: nobody pressed anything. `seen`: this one
    /// was at its credits, so it counts as watched.
    public func playNext(byItself: Bool = false, seen: Bool = false, _ context: any GatewayContext) async {
        guard let next else { return }
        unattended = byItself ? unattended + 1 : 0
        if seen, let video { at = video.seconds }
        leave(context)
        // It may have been watched before, so from the top.
        await begin(next, at: 0, context)
    }

    private func begin(_ new: FamilyVideo, at place: Int, _ context: any GatewayContext) async {
        goesOn = unattended < Self.maxUnattended
        recoveries = 0
        video = new
        next = nil
        sound = []
        subtitles = []
        subtitle = nil
        note = nil
        at = place
        steadySince = place
        await start(as: .starting, context)
    }

    /// "Try again".
    public func again(_ context: any GatewayContext) async {
        guard video != nil else { return }
        recoveries = 0
        await start(as: .starting, context)
    }

    private func start(as shown: Phase, sound: Int? = nil, draw: Int? = nil, _ context: any GatewayContext) async {
        guard let client = context.client, let video else { return }
        run += 1
        let mine = run
        starting?.cancel()
        phase = shown
        if shown == .recovering { try? await Task.sleep(for: recoverAfter) }
        guard mine == run else { return }
        var ask = PlayAsk(itemId: video.itemId, at: at, av1: av1 && !onTV)
        ask.sound = sound ?? self.sound.first { $0.name == wantedSound }?.id
        ask.subtitles = draw ?? (subtitle?.picture == true ? subtitle?.id : nil)
        do {
            var new = try await open(ask, client)
            // An episode's tracks are only known now.
            var better = ask
            if let wantedSound, let track = new.sound.first(where: { $0.name == wantedSound }), !track.on { better.sound = track.id }
            let drawn = new.subtitles.first { $0.name == wantedSubtitle && $0.picture }
            if let drawn, !drawn.on { better.subtitles = drawn.id }
            if better != ask, mine == run {
                held = new
                // Refused, the server keeps the first one going.
                if let other = try? await open(better, client) { new = other } else if mine == run { note = Self.notNow }
            }
            guard mine == run else {
                // Closed in the meantime.
                try? await client.familyStopPlaying(id: new.id, at: new.video.at)
                return
            }
            context.noteSuccess()
            starting = nil
            held = new
            self.video = new.video
            next = new.next
            self.sound = new.sound
            subtitles = new.subtitles
            waiting = nil
            subtitle = new.subtitles.first { $0.on } ?? new.subtitles.first { $0.name == wantedSubtitle && !$0.picture }
            at = new.video.at
            steadySince = at
            phase = .playing(new)
        } catch {
            guard mine == run else { return }
            starting = nil
            if ask.subtitles != nil {
                // Without them, rather than not at all.
                subtitle = nil
                wantedSubtitle = nil
                note = Self.notNow
                await start(as: shown, sound: sound, context)
                return
            }
            guard let apiError = APIError.from(error) else {
                phase = .failed("It didn't start. Try again in a minute.")
                return
            }
            context.note(apiError)
            phase = .failed(Self.message(apiError))
        }
    }

    static let notNow = "That didn't work right now, so it plays without it. Try again later."

    static let noSubtitles = "Those subtitles can't be shown on a phone. Try other ones, or watch it on your TV."

    private func open(_ ask: PlayAsk, _ client: APIClient) async throws -> PlayStart {
        let task = Task { try await client.familyPlay(ask) }
        starting = task
        return try await task.value
    }

    static func message(_ error: APIError) -> String {
        guard case .server(_, let code, _) = error else { return error.familyMessage }
        return switch code {
        case "not_found": "That isn't here to watch any more."
        case "busy": "This one takes extra work to play on a phone, and others are using that right now. Try again later, or pick something else."
        case "upstream_error": "It didn't start. Try again in a minute."
        default: error.familyMessage
        }
    }

    // MARK: While it plays

    /// The player is here now: every few seconds, and after a pause or a skip.
    public func report(_ stream: PlayStart, at place: Int, paused: Bool, _ context: any GatewayContext) async {
        guard phase == .playing(stream), let client = context.client else { return }
        at = place
        if place - steadySince >= Self.steadyAfter { recoveries = 0 }
        if place < steadySince || recoveries == 0 { steadySince = place }
        do {
            let now = try await client.familyPlayProgress(id: stream.id, at: place, paused: paused, subtitles: subtitlesComing)
            guard phase == .playing(stream), let now else { return }
            waiting = now
            if now == .failed, subtitlesComing {
                subtitle = nil
                wantedSubtitle = nil
                note = Self.noSubtitles
            }
        } catch {
            // The server let it go, for instance after a long pause: a new one, at the same place.
            if case .server(404, _, _)? = error as? APIError, !paused { await lost(stream, at: place, context) }
        }
    }

    /// The player lost the picture. Fetches it again, a few times.
    public func lost(_ stream: PlayStart, at place: Int, _ context: any GatewayContext) async {
        guard phase == .playing(stream) else { return }
        at = place
        guard recoveries < Self.maxRecoveries else {
            stop(context)
            phase = .failed("It keeps stopping. Try again in a minute, or watch it on your TV.")
            return
        }
        recoveries += 1
        await start(as: .recovering, context)
    }

    public func finished(_ stream: PlayStart, _ context: any GatewayContext) {
        guard phase == .playing(stream) else { return }
        at = stream.video.seconds
        stop(context)
        phase = .finished
    }

    public func choose(sound track: FamilyTrack, at place: Int, _ context: any GatewayContext) async {
        guard stream != nil, track.id != sound.first(where: \.on)?.id else { return }
        wantedSound = track.name
        note = nil
        unattended = 0
        at = place
        await start(as: .starting, sound: track.id, context)
    }

    /// nil: off. Those in the picture need a new stream, also to get rid of them.
    public func choose(subtitle track: FamilyTrack?, at place: Int, _ context: any GatewayContext) async {
        guard stream != nil, track != subtitle else { return }
        let again = track?.picture == true || subtitle?.picture == true
        wantedSubtitle = track?.name
        note = nil
        subtitle = track
        unattended = 0
        guard again else { return }
        at = place
        await start(as: .starting, context)
    }

    // MARK: Closing

    public func close(at place: Int? = nil, _ context: any GatewayContext) {
        guard video != nil else { return }
        if let place, stream != nil { at = place }
        leave(context)
        video = nil
        next = nil
    }

    private func leave(_ context: any GatewayContext) {
        run += 1
        // A start that still gets through ends by itself: nobody fetches it.
        starting?.cancel()
        starting = nil
        stop(context)
        phase = .idle
    }

    private func stop(_ context: any GatewayContext) {
        guard let stream = held, let client = context.client else { return }
        held = nil
        let place = at
        Task {
            try? await client.familyStopPlaying(id: stream.id, at: place)
            stopped += 1
        }
    }
}
