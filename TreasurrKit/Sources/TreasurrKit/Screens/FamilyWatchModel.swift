import Foundation
import Observation

/// Where notifications to this phone go, if anywhere.
public enum PhoneToken: Sendable, Equatable {
    case token(String)
    /// Its owner doesn't allow them.
    case refused
    case noAnswer
}

/// Live TV in Paul's TV: the channel list, and the one channel this phone plays.
/// One connection is shared by everyone, so the list also says when somebody
/// else has it. Anyone can join the channel that's on.
@MainActor
@Observable
public final class FamilyWatchModel {
    public enum Phase: Sendable, Equatable {
        case idle
        case starting
        /// A new `LiveStart` is a new stream: the player loads it.
        case playing(LiveStart)
        /// The picture was lost, and it's being fetched again.
        case recovering
        /// Plain words; "Try again" makes sense.
        case failed(String)
        /// It was on for hours, or paused for long: "Keep watching".
        case ended
    }

    public private(set) var channels: [LiveChannel] = []
    public private(set) var busy: LiveBusy?
    public private(set) var warning: LiveWarning?
    /// This person asked for Live TV.
    public private(set) var turn: LiveTurn?
    /// This phone is told once Live TV is free; nil when that isn't offered.
    public private(set) var waiting: Bool?
    /// How asking for that went.
    public private(set) var outcome: WriteOutcome?
    public private(set) var error: APIError?
    public private(set) var loaded = false
    /// The server doesn't offer watching in the app.
    public private(set) var unavailable = false

    /// What the player screen shows; nil while it's closed.
    public private(set) var watching: LiveChannel?
    public private(set) var phase: Phase = .idle
    /// Why another channel was refused while this one plays on.
    public private(set) var refusal: String?

    /// The time as of the last list. The screen's times go by this one: it's
    /// kept, so they move on even when the list is the same as before.
    private var checkedAt: Date
    private var allGames: [LiveGame] = []
    private var gamesDue = Date.distantPast

    private let cache: ResponseCache
    private let now: @Sendable () -> Date
    private let pollEvery: Duration
    private let recoverAfter: Duration
    private var restored = false
    private var refreshRun = 0
    /// Only the newest start may change the screen.
    private var startRun = 0
    private var starting: Task<LiveStart, any Error>?
    private var stopping: Task<Void, Never>?
    /// Lost pictures in a row, and since when this one has played.
    private var recoveries = 0
    private var playingSince: Date?

    static let cacheKey = "family-livetv"
    /// Lost pictures are fetched again by themselves this often, then it's "Try again".
    static let maxRecoveries = 3
    /// A picture that held this long wasn't part of the same trouble.
    static let steadyAfter: TimeInterval = 180

    public init(
        cache: ResponseCache = .shared, pollEvery: Duration = .seconds(10), recoverAfter: Duration = .seconds(2),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.cache = cache
        self.pollEvery = pollEvery
        self.recoverAfter = recoverAfter
        self.now = now
        checkedAt = now()
    }

    // MARK: The list

    /// The last list, without who was watching then.
    public func restore() {
        guard !restored else { return }
        restored = true
        if let board = cache.decoded(LiveBoard.self, Self.cacheKey) {
            channels = board.channels
        }
    }

    public func refresh(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        do {
            let (board, data) = try await client.familyLiveTV()
            guard run == refreshRun else { return }
            cache.write(Self.cacheKey, data)
            channels = board.channels
            busy = board.busy
            warning = board.warning
            waiting = board.waiting
            turn = board.turn
            unavailable = false
            error = context.report(nil)
            if let id = watching?.id, let fresh = channels.first(where: { $0.id == id }) { watching = fresh }
        } catch {
            guard run == refreshRun else { return }
            if case .server(404, _, _)? = error as? APIError {
                unavailable = true
                channels = []
                busy = nil
                warning = nil
                waiting = nil
                turn = nil
            } else if let apiError = context.report(error) {
                self.error = apiError
                busy = nil  // not known any more; a start finds out
                warning = nil
            } else {
                return
            }
        }
        checkedAt = now()
        loaded = true
        await refreshGames(client)
    }

    // MARK: Games

    /// By league, those with the soonest game first. Only on channels in the list.
    public func leagues(_ sport: String? = nil) -> [LiveLeague] {
        let ids = Set(channels.map(\.id))
        var order: [String] = []
        var byLeague: [String: [LiveGame]] = [:]
        for game in allGames where game.end > checkedAt && ids.contains(game.channelId) && (sport ?? game.sport) == game.sport {
            if byLeague[game.league] == nil { order.append(game.league) }
            byLeague[game.league, default: []].append(game)
        }
        return order.map { LiveLeague(name: $0, sport: byLeague[$0]?.first?.sport ?? "", games: byLeague[$0] ?? []) }
    }

    /// The sports that have games, in the same order.
    public var sports: [String] {
        var seen = Set<String>()
        return leagues().map(\.sport).filter { seen.insert($0).inserted }
    }

    public func isLive(_ game: LiveGame) -> Bool { game.isOn(checkedAt) }

    public func channel(of game: LiveGame) -> LiveChannel? {
        channels.first { $0.id == game.channelId }
    }

    /// The guide changes slowly. Without an answer the last games stay.
    private func refreshGames(_ client: APIClient) async {
        guard !unavailable, checkedAt >= gamesDue else { return }
        do {
            allGames = try await client.familyLiveGames()
            gamesDue = checkedAt.addingTimeInterval(600)
        } catch {
            // Cut short by leaving the tab: at once when it's back.
            if APIError.from(error) != nil { gamesDue = checkedAt.addingTimeInterval(60) }
        }
    }

    /// Reads the list every few seconds until the task is cancelled, so it
    /// opens up by itself when the other person stops.
    public func poll(_ context: any GatewayContext) async {
        while !Task.isCancelled {
            await refresh(context)
            try? await Task.sleep(for: unavailable ? .seconds(300) : pollEvery)
        }
    }

    /// The stream on this phone, while there is one.
    public var stream: LiveStart? {
        if case .playing(let stream) = phase { return stream }
        return nil
    }

    public func canWatch(_ channel: LiveChannel) -> Bool {
        busy?.channels.contains(channel.id) ?? true
    }

    /// Somebody else is on this channel.
    public func isOn(_ channel: LiveChannel) -> Bool {
        busy?.channels.contains(channel.id) ?? false
    }

    /// Above the list while somebody else has the connection.
    public var busyMessage: String? {
        guard let busy else { return nil }
        let names = channels.filter { busy.channels.contains($0.id) }.map(\.name)
        let join = names.isEmpty ? "" : " You can join \(names.formatted(.list(type: .or).locale(Locale(identifier: "en_US"))))."
        return switch busy.reason {
        case .recording: "Something is being recorded, so other channels can't play right now." + join
        case .reserved: "Someone has Live TV reserved, so other channels can't play right now." + join
        case .testing: "Paul is testing Live TV. It'll be back in a few minutes."
        case .watching, .unknown: "Someone else is watching, so other channels can't play right now." + join
        }
    }

    // MARK: Taking turns

    /// "1 h 25 min": how long the other person has been watching.
    public var busyFor: String? {
        guard busy?.reason == .watching, let since = busy?.since else { return nil }
        let minutes = max(1, Int(checkedAt.timeIntervalSince(since) / 60))
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        return hours == 0 ? "\(rest) min" : rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// When they no longer have it to themselves, while that is still to come.
    public var opensAt: Date? {
        busy?.opens.flatMap { $0 > checkedAt ? $0 : nil }
    }

    /// They've had it for long: this person may ask for it.
    public var canAsk: Bool {
        guard turn == nil, let opens = busy?.opens else { return false }
        return opens <= checkedAt
    }

    /// Why asking isn't possible, or how the asking stands.
    public var turnMessage: String? {
        if let turn {
            let time = turn.at.formatted(date: .omitted, time: .shortened)
            return turn.at > checkedAt
                ? "Live TV is yours at \(time), or sooner if they stop."
                : "It's your turn. Pick a channel."
        }
        return switch busy?.blocked {
        case .recording: "Something is being recorded too, so you can't ask for Live TV right now."
        case .reserved: "Someone has Live TV reserved soon, so you can't ask for it right now."
        case .asked: "Someone else has asked for Live TV already."
        case .unknown: "You can't ask for Live TV right now."
        case nil: nil
        }
    }

    /// What can be asked for: not what's on already.
    public var askable: [LiveChannel] { channels.filter { !isOn($0) } }

    public func ask(for channel: LiveChannel, _ context: any GatewayContext) async -> Bool {
        guard let client = context.client else { return false }
        do {
            let asked = try await client.familyAskForLiveTV(channelId: channel.id)
            refreshRun += 1  // a list asked for before this doesn't know it yet
            turn = asked
            checkedAt = now()
            context.noteSuccess()
            outcome = WriteOutcome(message: "You asked for Live TV", succeeded: true)
            return true
        } catch {
            guard let apiError = APIError.from(error) else { return false }
            context.note(apiError)
            outcome = WriteOutcome(message: Self.askMessage(apiError), succeeded: false)
            if case .server(409, _, _) = apiError { await refresh(context) }
            return false
        }
    }

    public func dontAsk(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        do {
            try await client.familyEndTurn()
            refreshRun += 1
            turn = nil
            context.noteSuccess()
            outcome = WriteOutcome(message: "OK, they can keep watching", succeeded: true)
        } catch {
            guard let apiError = APIError.from(error) else { return }
            context.note(apiError)
            outcome = WriteOutcome(message: apiError.familyMessage, succeeded: false)
        }
    }

    static func askMessage(_ error: APIError) -> String {
        guard case .server(_, let code, _) = error else { return error.familyMessage }
        return switch code {
        case "free": "Live TV is free now. Pick a channel."
        case "in_use": "You can't ask for Live TV right now."
        case "reserved": "Someone has Live TV reserved, or asked for it first."
        default: error.familyMessage
        }
    }

    /// Asks to be told when Live TV is free.
    public func tellMe(_ phone: PhoneToken, _ context: any GatewayContext) async {
        guard let client = context.client else { return }
        guard case .token(let token) = phone else {
            outcome = WriteOutcome(
                message: phone == .refused
                    ? "Notifications are off. Turn them on in Settings, under Notifications, Paul's TV."
                    : "Notifications aren't working right now. Try again in a minute.",
                succeeded: false)
            return
        }
        await change(to: true, "We'll tell you when Live TV is free", context) {
            try await client.familyRegisterPhone(token: token)
            try await client.familyWaitForLiveTV(true)
        }
    }

    public func dontTellMe(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        await change(to: false, "OK, we won't tell you", context) { try await client.familyWaitForLiveTV(false) }
    }

    private func change(
        to wanted: Bool, _ done: String, _ context: any GatewayContext, _ ask: () async throws -> Void
    ) async {
        do {
            try await ask()
            refreshRun += 1  // a list asked for before this doesn't know it yet
            waiting = wanted
            context.noteSuccess()
            outcome = WriteOutcome(message: done, succeeded: true)
        } catch {
            guard let apiError = APIError.from(error) else { return }
            context.note(apiError)
            outcome = WriteOutcome(message: apiError.familyMessage, succeeded: false)
        }
    }

    /// Before a reservation or Paul stops what this phone plays.
    public var warningMessage: String? {
        guard let warning, watching != nil else { return nil }
        let time = warning.at.formatted(date: .omitted, time: .shortened)
        if warning.turn == true { return "Someone else would like Live TV. This channel stops at \(time)." }
        return warning.takeOver
            ? "Paul needs Live TV. This channel stops at \(time)."
            : "Someone has Live TV reserved. This channel stops at \(time)."
    }

    // MARK: Watching

    /// Opens a channel, or switches to it.
    public func watch(_ channel: LiveChannel, _ context: any GatewayContext) async {
        let before = watching.flatMap { old in stream.map { (old, $0) } }
        recoveries = 0
        refusal = nil
        watching = channel
        await start(channel, as: .starting, before: before, context)
    }

    /// "Try again" and "Keep watching".
    public func again(_ context: any GatewayContext) async {
        guard let channel = watching else { return }
        await watch(channel, context)
    }

    /// The player lost the picture of `stream`. Fetches it again, a few times.
    /// While `paused`, it waits to be asked: nobody may be looking, and someone
    /// else may want the connection.
    public func lost(_ stream: LiveStart, paused: Bool = false, _ context: any GatewayContext) async {
        guard let channel = watching, phase == .playing(stream) else { return }
        let date = now()
        guard !paused, date < stream.ends.addingTimeInterval(-5) else {
            phase = .ended
            return
        }
        if let playingSince, date.timeIntervalSince(playingSince) >= Self.steadyAfter { recoveries = 0 }
        guard recoveries < Self.maxRecoveries else {
            phase = .failed("\(channel.name) keeps stopping. Try again in a minute, or try another channel.")
            return
        }
        recoveries += 1
        await start(channel, as: .recovering, context)
    }

    /// Closes the player. The connection is given back for the next person.
    public func stop(_ context: any GatewayContext) {
        guard watching != nil else { return }
        startRun += 1
        starting?.cancel()
        starting = nil
        watching = nil
        refusal = nil
        phase = .idle
        guard let client = context.client else { return }
        let before = stopping
        // A new start waits for this, or it would stop the new channel.
        stopping = Task {
            await before?.value
            try? await client.familyStopWatching()
        }
    }

    /// `before`: what played until now. The server keeps it going when it says
    /// no to the new channel, so the phone goes back to it.
    private func start(
        _ channel: LiveChannel, as shown: Phase, before: (LiveChannel, LiveStart)? = nil,
        _ context: any GatewayContext
    ) async {
        guard let client = context.client else { return }
        startRun += 1
        let run = startRun
        starting?.cancel()
        phase = shown
        await stopping?.value
        if shown == .recovering { try? await Task.sleep(for: recoverAfter) }
        guard run == startRun else { return }
        let task = Task { try await client.familyWatch(channelId: channel.id) }
        starting = task
        do {
            let stream = try await task.value
            guard run == startRun else { return }
            context.noteSuccess()
            starting = nil
            playingSince = now()
            phase = .playing(stream)
        } catch {
            guard run == startRun else { return }
            starting = nil
            guard let apiError = APIError.from(error) else {
                phase = .failed("\(channel.name) didn't start. Try again.")
                return
            }
            context.note(apiError)
            let message = Self.message(apiError, channel)
            if let before, case .server(let status, _, _) = apiError, [404, 409, 429].contains(status) {
                watching = before.0
                refusal = message
                phase = .playing(before.1)
            } else {
                phase = .failed(message)
            }
            if case .server(409, _, _) = apiError { await refresh(context) }
        }
    }

    static func message(_ error: APIError, _ channel: LiveChannel) -> String {
        guard case .server(let status, let code, _) = error else { return error.familyMessage }
        switch (status, code) {
        case (_, "in_use"): return "Someone else is watching, so you can't watch this right now."
        case (_, "reserved"): return "Someone has Live TV reserved, so you can't watch this right now."
        case (404, _): return "\(channel.name) isn't there any more."
        case (502, _): return "\(channel.name) didn't start. Try again, or try another channel."
        default: return error.familyMessage
        }
    }
}
