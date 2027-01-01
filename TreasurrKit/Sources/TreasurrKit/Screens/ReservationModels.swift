import Foundation
import Observation

/// Reserving Live TV: who has it when, a channel's programmes, and booking one.
@MainActor
@Observable
public final class ReservationsModel {
    private var all: [LiveReservation] = []
    /// Counts reserving and taking back, so a list asked for before one is dropped.
    private var changes = 0
    /// Those that aren't over, soonest first.
    public var reservations: [LiveReservation] { all.filter { $0.end > now() } }
    /// The programmes of `guideFor`, by day, soonest first.
    public private(set) var days: [Day] = []
    public private(set) var guideFor: LiveChannel?
    public private(set) var loadingGuide = false
    public private(set) var error: APIError?
    public private(set) var working = false
    public private(set) var outcome: WriteOutcome?

    public struct Day: Identifiable, Sendable, Equatable {
        public let id: Date
        public let programmes: [LiveProgramme]
    }

    private let now: @Sendable () -> Date
    private let calendar: Calendar

    public init(calendar: Calendar = .current, now: @escaping @Sendable () -> Date = { Date() }) {
        self.calendar = calendar
        self.now = now
    }

    /// Others reserve too, and one nobody uses ends early.
    public func poll(_ context: any GatewayContext) async {
        while !Task.isCancelled {
            await refresh(context)
            try? await Task.sleep(for: .seconds(30))
        }
    }

    public func refresh(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        let asked = changes
        // Quiet: the tab has its own word about a server that doesn't answer.
        guard let list = try? await client.familyReservations(), asked == changes else { return }
        all = list
    }

    public func guide(_ channel: LiveChannel, _ context: any GatewayContext) async {
        guard let client = context.client else { return }
        guideFor = channel
        days = []
        error = nil
        loadingGuide = true
        defer { if guideFor == channel { loadingGuide = false } }
        do {
            let list = try await client.familyGuide(channelId: channel.id)
            guard guideFor == channel else { return }
            days = Dictionary(grouping: list) { calendar.startOfDay(for: max($0.start, now())) }
                .map { Day(id: $0.key, programmes: $0.value.sorted { $0.start < $1.start }) }
                .sorted { $0.id < $1.id }
            context.noteSuccess()
        } catch {
            guard guideFor == channel, let apiError = context.report(error) else { return }
            self.error = apiError
        }
    }

    /// The server tells whoever is watching this long before it moves them off.
    static let notice: TimeInterval = 5 * 60
    static let longest: TimeInterval = 5 * 3600

    /// Why a programme can't be reserved; nil when it can.
    public func refusal(_ programme: LiveProgramme) -> String? {
        if let taken = taken(programme) {
            return taken.mine ? "You have this time already" : "Someone has this time already"
        }
        if programme.end <= now().addingTimeInterval(Self.notice) { return "Almost over" }
        if programme.end.timeIntervalSince(programme.start) > Self.longest { return "Too long to reserve" }
        return nil
    }

    /// Somebody has (part of) that time already.
    public func taken(_ programme: LiveProgramme) -> LiveReservation? {
        reservations.first { $0.start < programme.end && programme.start < $0.end }
    }

    /// On the channel whose guide is open, or the one given.
    public func reserve(
        _ programme: LiveProgramme, on given: LiveChannel? = nil, _ context: any GatewayContext
    ) async -> Bool {
        guard let client = context.client, let channel = given ?? guideFor, !working else { return false }
        working = true
        defer { working = false }
        do {
            let new = try await client.familyReserve(channelId: channel.id, programme)
            context.noteSuccess()
            changes += 1
            all = (all + [new]).sorted { $0.start < $1.start }
            let soon = programme.start < now().addingTimeInterval(Self.notice)
            outcome = WriteOutcome(
                message: soon ? "Live TV is yours in 5 minutes" : "Live TV is yours for \(programme.title)",
                succeeded: true)
            return true
        } catch {
            guard let apiError = APIError.from(error) else { return false }
            context.note(apiError)
            outcome = WriteOutcome(message: Self.message(apiError), succeeded: false)
            if case .server(409, _, _) = apiError { await refresh(context) }
            return false
        }
    }

    public func cancel(_ reservation: LiveReservation, _ context: any GatewayContext) async {
        guard let client = context.client else { return }
        do {
            try await client.familyCancelReservation(id: reservation.id)
            context.noteSuccess()
            outcome = WriteOutcome(message: "Reservation taken back", succeeded: true)
        } catch {
            guard let apiError = APIError.from(error) else { return }
            if case .server(404, _, _) = apiError {} else {
                context.note(apiError)
                outcome = WriteOutcome(message: apiError.familyMessage, succeeded: false)
                return
            }
        }
        changes += 1
        all.removeAll { $0.id == reservation.id }
    }

    static func message(_ error: APIError) -> String {
        if case .server(_, "reserved", _) = error { return "Someone else has reserved that time." }
        if case .server(_, "in_use", _) = error {
            return "Someone is watching right now. Pick something that starts at least half an hour from now."
        }
        return error.familyMessage
    }
}

/// Treasurr: everyone's reservations, and taking over.
@MainActor
@Observable
public final class LiveHoldsModel {
    public private(set) var holds: [LiveHold] = []
    /// The server doesn't offer it (yet).
    public private(set) var unavailable = true
    private var missing = false
    public private(set) var outcome: WriteOutcome?

    public init() {}

    public var takeOver: LiveHold? { holds.first(where: \.isTakeOver) }
    public var reservations: [LiveHold] { holds.filter { !$0.isTakeOver } }

    /// Keeps "from 5:31" and a takeover that ran out up to date.
    public func poll(_ context: any GatewayContext) async {
        while !Task.isCancelled {
            await refresh(context)
            try? await Task.sleep(for: .seconds(missing ? 300 : 20))
        }
    }

    public func refresh(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        do {
            holds = try await client.liveHolds()
            unavailable = false
            missing = false
        } catch {
            if case .server(404, _, _)? = error as? APIError {
                unavailable = true
                missing = true
            }
        }
    }

    public func takeOver(for person: FamilyPersonInfo, _ context: any GatewayContext) async {
        outcome = await context.write("Take over Live TV", done: "Live TV is yours in a minute") {
            try await $0.takeOverLiveTV(personId: person.id)
        } ?? outcome
        await refresh(context)
    }

    public func remove(_ hold: LiveHold, _ context: any GatewayContext) async {
        outcome = await context.write(
            hold.isTakeOver ? "Give Live TV back" : "Remove a reservation",
            done: hold.isTakeOver ? "Live TV is free again" : "Reservation removed"
        ) {
            do {
                try await $0.removeLiveHold(id: hold.id)
            } catch APIError.server(404, _, _) {
                // It ended by itself: that's what was wanted.
            }
        } ?? outcome
        await refresh(context)
    }
}
