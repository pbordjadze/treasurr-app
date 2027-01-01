import UIKit
import UserNotifications

/// Apple's token for notifications to this phone. Asks for permission only when
/// its owner wants to be told something.
@MainActor
final class PhoneNotifications {
    static let shared = PhoneNotifications()

    private var waiting: [CheckedContinuation<String?, Never>] = []

    private init() {}

    /// nil when they said no, or Apple didn't answer.
    func ask() async -> String? {
        let allowed = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        return allowed == true ? await token() : nil
    }

    /// For each start of the app: Apple changes the token now and then.
    func tokenIfAllowed() async -> String? {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .authorized ? await token() : nil
    }

    private func token() async -> String? {
        let timeout = Task {
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { answer(nil) }
        }
        defer { timeout.cancel() }
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func answer(_ token: String?) {
        let all = waiting
        waiting = []
        for continuation in all { continuation.resume(returning: token) }
    }
}
