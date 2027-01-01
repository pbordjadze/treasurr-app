import SwiftUI

@main
struct PaulsTVApp: App {
    @UIApplicationDelegateAdaptor(ScreenTurning.self) private var turning
    @State private var model = FamilyAppModel()

    init() {
        // Posters are cacheable for a day (Cache-Control: private, max-age=86400).
        URLCache.shared = URLCache(memoryCapacity: 20_000_000, diskCapacity: 150_000_000)
    }

    var body: some Scene {
        WindowGroup {
            FamilyRoot()
                .environment(model)
                .onOpenURL { url in model.open(url: url) }
                // An invite link opened in Safari that comes back as a
                // universal link later would arrive here too.
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { model.open(url: url) }
                }
        }
    }
}
