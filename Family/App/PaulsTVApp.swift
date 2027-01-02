import SwiftUI
import TreasurrKit
import UserNotifications

@main
struct PaulsTVApp: App {
    @UIApplicationDelegateAdaptor(PaulsTVDelegate.self) private var delegate
    @State private var model = FamilyAppModel()

    init() {
        Look.styleNavigationTitles()
        // Posters are cacheable for a day (Cache-Control: private, max-age=86400).
        URLCache.shared = URLCache(memoryCapacity: 20_000_000, diskCapacity: 150_000_000)
    }

    var body: some Scene {
        WindowGroup {
            FamilyRoot()
                .environment(model)
                .preferredColorScheme(Screenshots.look)
                .onAppear {
                    PhoneNotifications.shared.onOpen = { [model] note in
                        model.open(note)
                    }
                }
                .task(id: model.account?.token) {
                    guard let client = model.client, let token = await PhoneNotifications.shared.tokenIfAllowed() else { return }
                    try? await client.familyRegisterPhone(token: token)
                }
                .onOpenURL { url in model.open(url: url) }
                // An invite link opened in Safari that comes back as a
                // universal link later would arrive here too.
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { model.open(url: url) }
                }
        }
    }
}

/// What only the app itself hears: Apple's answers about notifications, and the
/// ones that arrive while it's open or are tapped.
final class PaulsTVDelegate: ScreenTurning, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PhoneNotifications.shared.answer(.token(deviceToken.map { String(format: "%02x", $0) }.joined()))
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        PhoneNotifications.shared.answer(.noAnswer)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        if let kind = info["kind"] as? String {
            let note = PhoneNotifications.Note(kind: kind, ref: info["ref"] as? String)
            Task { @MainActor in PhoneNotifications.shared.open(note) }
        }
        completionHandler()
    }
}
