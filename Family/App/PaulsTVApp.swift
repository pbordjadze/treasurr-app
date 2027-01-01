import SwiftUI
import TreasurrKit

@main
struct PaulsTVApp: App {
    @UIApplicationDelegateAdaptor(PaulsTVDelegate.self) private var delegate
    @State private var model = FamilyAppModel()

    init() {
        // Posters are cacheable for a day (Cache-Control: private, max-age=86400).
        URLCache.shared = URLCache(memoryCapacity: 20_000_000, diskCapacity: 150_000_000)
    }

    var body: some Scene {
        WindowGroup {
            FamilyRoot()
                .environment(model)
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

/// What only the app itself hears: Apple's answer about notifications.
final class PaulsTVDelegate: ScreenTurning {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PhoneNotifications.shared.answer(deviceToken.map { String(format: "%02x", $0) }.joined())
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        PhoneNotifications.shared.answer(nil)
    }
}
