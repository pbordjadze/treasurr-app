import Foundation
import Observation

/// Reserving Live TV: who has it when, a channel's programmes, and booking one.
@MainActor
@Observable
public final class ReservationsModel {
    public private(set) var reservations: [LiveReservation] = []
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

    public func refresh(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        // Quiet: the tab has its own word about a server that doesn't answer.
        if let list = try? await client.familyReservations() { reservations = list }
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

    /// Somebody has (part of) that time already.
    public func taken(_ programme: LiveProgramme) -> LiveReservation? {
        reservations.first { $0.start < programme.end && programme.start < $0.end }
    }

    public func reserve(_ programme: LiveProgramme, _ context: any GatewayContext) async -> Bool {
        guard let client = context.client, let channel = guideFor, !working else { return false }
        working = true
        defer { working = false }
        do {
            let new = try await client.familyReserve(channelId: channel.id, programme)
            context.noteSuccess()
            reservations = (reservations + [new]).sorted { $0.start < $1.start }
            outcome = WriteOutcome(message: "Live TV is yours for \(programme.title)", succeeded: true)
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
        reservations.removeAll { $0.id == reservation.id }
    }

    static func message(_ error: APIError) -> String {
        if case .server(_, "reserved", _) = error { return "Someone else has reserved that time." }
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
    public private(set) var outcome: WriteOutcome?

    public init() {}

    public var takeOver: LiveHold? { holds.first(where: \.isTakeOver) }
    public var reservations: [LiveHold] { holds.filter { !$0.isTakeOver } }

    public func refresh(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        do {
            holds = try await client.liveHolds()
            unavailable = false
        } catch {
            if case .server(404, _, _)? = error as? APIError { unavailable = true }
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
            try await $0.removeLiveHold(id: hold.id)
        } ?? outcome
        await refresh(context)
    }
}
