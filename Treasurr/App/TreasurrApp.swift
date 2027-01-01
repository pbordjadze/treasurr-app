import SwiftUI

@main
struct TreasurrApp: App {
    @UIApplicationDelegateAdaptor(ScreenTurning.self) private var turning
    @State private var model = AppModel()

    init() {
        // Posters are cacheable for a day (Cache-Control: private, max-age=86400).
        URLCache.shared = URLCache(memoryCapacity: 20_000_000, diskCapacity: 150_000_000)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { url in model.open(url: url) }
        }
    }
}
