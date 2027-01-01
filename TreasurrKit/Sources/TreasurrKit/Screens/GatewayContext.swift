import Foundation

/// What a screen's model needs from the app: the client for the paired gateway,
/// somewhere to report how calls went (so a revoked token shows up on every
/// tab), and Face ID before a write. `AppModel` is the real one.
@MainActor
public protocol GatewayContext: AnyObject, Sendable {
    var client: APIClient? { get }
    func note(_ error: any Error)
    func noteSuccess()
    /// Face ID (or the passcode) before a write. False means don't write.
    func confirmWrite(_ reason: String) async -> Bool
}

/// How a write went, for a short confirmation and a haptic. Every outcome is
/// new (its own id), so the same message twice still shows twice.
public struct WriteOutcome: Sendable, Equatable, Identifiable {
    public let id = UUID()
    public let message: String
    public let succeeded: Bool

    public init(message: String, succeeded: Bool) {
        self.message = message
        self.succeeded = succeeded
    }
}

extension GatewayContext {
    /// Face ID, then the write. Returns what to show, or nil when there's
    /// nothing to say: not paired, Face ID cancelled, or the task cancelled.
    func write(
        _ reason: String, done: String, _ call: @Sendable (APIClient) async throws -> Void
    ) async -> WriteOutcome? {
        guard let client else { return nil }
        guard await confirmWrite(reason) else { return nil }
        do {
            try await call(client)
            noteSuccess()
            return WriteOutcome(message: done, succeeded: true)
        } catch {
            guard let apiError = APIError.from(error) else { return nil }
            note(apiError)
            return WriteOutcome(message: apiError.localizedDescription, succeeded: false)
        }
    }

    /// Reports a read's outcome: success, or the error (nil when cancelled).
    func report(_ error: (any Error)?) -> APIError? {
        guard let error else {
            noteSuccess()
            return nil
        }
        guard let apiError = APIError.from(error) else { return nil }
        note(apiError)
        return apiError
    }
}

/// Face ID prompts name what's being changed; long torrent names are cut short.
func shortName(_ name: String, limit: Int = 48) -> String {
    name.count > limit ? String(name.prefix(limit - 1)) + "…" : name
}
