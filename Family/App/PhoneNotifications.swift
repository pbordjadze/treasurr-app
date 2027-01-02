import TreasurrKit
import UIKit
import UserNotifications

/// Notifications to this phone: Apple's token for it, and the ones that are
/// tapped. Asks for permission only when its owner wants to be told something.
@MainActor
final class PhoneNotifications {
    static let shared = PhoneNotifications()

    /// What one is about: "livetv", or "title" and which one.
    nonisolated struct Note: Sendable {
        let kind: String
        let ref: String?
    }

    private var waiting: [UUID: CheckedContinuation<PhoneToken, Never>] = [:]
    /// Tapped before the app was ready to go there.
    private var opened: Note?
    /// Opens what a notification is about.
    var onOpen: ((Note) -> Void)? {
        didSet {
            if let opened, let onOpen {
                self.opened = nil
                onOpen(opened)
            }
        }
    }

    private init() {}

    func ask() async -> PhoneToken {
        let allowed = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        return allowed == true ? await token() : .refused
    }

    /// For each start of the app: Apple changes the token now and then.
    func tokenIfAllowed() async -> String? {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized, case .token(let token) = await token() else { return nil }
        return token
    }

    private func token() async -> PhoneToken {
        let id = UUID()
        let timeout = Task {
            try? await Task.sleep(for: .seconds(15))
            waiting.removeValue(forKey: id)?.resume(returning: .noAnswer)
        }
        defer { timeout.cancel() }
        return await withCheckedContinuation { continuation in
            waiting[id] = continuation
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    /// Apple's answer, for everyone who asked.
    func answer(_ token: PhoneToken) {
        let all = waiting
        waiting = [:]
        for continuation in all.values { continuation.resume(returning: token) }
    }

    func open(_ note: Note) {
        if let onOpen { onOpen(note) } else { opened = note }
    }
}
