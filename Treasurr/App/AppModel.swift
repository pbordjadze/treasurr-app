import SwiftUI
import TreasurrKit

/// What the Keychain holds after pairing.
struct StoredSession: Codable, Equatable {
    var baseURL: URL
    var token: String
    var device: DeviceInfo
    var pairedAt: Date

    var canRevokeItself: Bool { device.scopes.contains("admin") }
}

enum PairingError: Error {
    case cancelled
}

/// App-wide state: the pairing, the lock, and links waiting to be confirmed.
@MainActor
@Observable
final class AppModel {
    private(set) var session: StoredSession?
    private(set) var isLocked: Bool
    /// Set when the app locks, so the lock screen asks for Face ID once by itself
    /// rather than every time the app becomes active again.
    var autoUnlockPending: Bool
    /// The gateway rejected our token: this phone was revoked.
    private(set) var needsRepair = false
    /// A pairing link (from the camera, the scanner or manual entry) waiting for confirmation.
    var pendingLink: PairingLink?
    /// A message for the pairing screen, e.g. after unpairing.
    var notice: String?
    /// Face ID is up. The app goes inactive under it, and the privacy cover
    /// stays off so the screen being confirmed stays in view.
    private(set) var authenticating = false

    private var backgroundedAt: Date?

    /// How long the app can sit in the background before it locks again.
    static let relockAfter: TimeInterval = 120

    init() {
        let pretend = Screenshots.server.map {
            StoredSession(
                baseURL: $0, token: "pretend", device: DeviceInfo(id: "1", name: "iPhone", scopes: ["read", "write", "admin"]),
                pairedAt: .now)
        }
        let stored = pretend ?? Keychain.loadSession()
        session = stored
        isLocked = stored != nil && (pretend == nil || Screenshots.screen == "lock")
        autoUnlockPending = stored != nil && pretend == nil
        ImageLoader.shared.client = stored.map { APIClient(baseURL: $0.baseURL, token: $0.token) }
    }

    var client: APIClient? {
        session.map { APIClient(baseURL: $0.baseURL, token: $0.token) }
    }

    /// Deleting needs the gateway's admin scope, which only Paul's phone has.
    var canDelete: Bool { session?.device.scopes.contains("admin") ?? false }

    // MARK: Lock

    func unlock() async {
        guard isLocked else { return }
        if await authenticate("Unlock Treasurr") {
            // Only unlocking fades; locking is at once.
            withAnimation(.easeOut(duration: 0.25)) { isLocked = false }
        }
    }

    /// Face ID before a write. Every write in the app goes through this.
    func confirmWrite(_ reason: String) async -> Bool {
        await authenticate(reason)
    }

    private func authenticate(_ reason: String) async -> Bool {
        authenticating = true
        defer { authenticating = false }
        return await AppLock.authenticate(reason: reason)
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            backgroundedAt = .now
        case .active:
            if let backgroundedAt, session != nil,
               Date.now.timeIntervalSince(backgroundedAt) > Self.relockAfter {
                isLocked = true
                autoUnlockPending = true
            }
            backgroundedAt = nil
        default:
            break
        }
    }

    // MARK: Pairing

    /// Handles `treasurr://pair?url=…&code=…` from the Camera app or another app.
    func open(url: URL) {
        guard url.scheme?.lowercased() == "treasurr" else { return }
        if let link = PairingLink(url: url) {
            pendingLink = link
        } else {
            notice = "That pairing link isn't valid. Make a new code on the server."
        }
    }

    func pair(_ link: PairingLink, deviceName: String) async throws {
        // Replacing an existing pairing is a write: someone holding my unlocked
        // phone shouldn't be able to point the app at another server.
        if session != nil {
            guard await authenticate("Replace this phone's pairing") else {
                throw PairingError.cancelled
            }
        }
        let result = try await APIClient.claim(baseURL: link.baseURL, code: link.code, deviceName: deviceName)
        // Keep using the address we actually contacted, whatever the gateway calls itself.
        let stored = StoredSession(baseURL: link.baseURL, token: result.token, device: result.device, pairedAt: .now)
        try Keychain.saveSession(stored)
        ResponseCache.shared.clear()
        LibrarySpotlight.clear()
        session = stored
        ImageLoader.shared.client = client
        isLocked = false
        autoUnlockPending = false
        needsRepair = false
        notice = nil
        pendingLink = nil
    }

    /// Revokes this phone on the gateway (it has the admin scope), then forgets it.
    func unpair() async {
        guard let session else { return }
        guard await authenticate("Unpair this phone") else { return }
        var warning: String?
        let manual = "On the server, run: treasurr-api devices revoke \(session.device.id)"
        if session.canRevokeItself {
            do {
                try await client?.revokeDevice(id: session.device.id)
            } catch let error as APIError where error.isUnauthorized {
                // Already revoked.
            } catch {
                warning = "Couldn't reach the gateway to revoke this phone. \(manual)"
            }
        } else {
            warning = "This phone isn't allowed to revoke itself. \(manual)"
        }
        forget()
        notice = warning
    }

    /// Removes the token and cached data without contacting the gateway.
    func forget() {
        Keychain.deleteSession()
        ResponseCache.shared.clear()
        LibrarySpotlight.clear()
        ImageLoader.shared.client = nil
        session = nil
        isLocked = false
        autoUnlockPending = false
        needsRepair = false
    }

    // MARK: Errors

    /// Screens report API errors here so a revoked token shows up everywhere.
    func note(_ error: Error) {
        if let error = error as? APIError, error.isUnauthorized {
            needsRepair = true
        }
    }

    func noteSuccess() {
        needsRepair = false
    }
}

/// Screens' models (in TreasurrKit) reach the gateway, report errors and ask
/// for Face ID through this.
extension AppModel: GatewayContext {}
