import SwiftUI
import TreasurrKit

@main
struct TreasurrApp: App {
    @UIApplicationDelegateAdaptor(ScreenTurning.self) private var turning
    @State private var model = AppModel()

    init() {
        // Posters are cacheable for a day (Cache-Control: private, max-age=86400).
        URLCache.shared = URLCache(memoryCapacity: 20_000_000, diskCapacity: 150_000_000)
        if let dir = Self.demo["DEMO_DIR"] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".json") {
                if let data = FileManager.default.contents(atPath: dir + "/" + name) {
                    ResponseCache.shared.write(String(name.dropLast(5)), data)
                }
            }
        }
    }

    static let demo = ProcessInfo.processInfo.environment

    var body: some Scene {
        WindowGroup {
            Group {
                switch Self.demo["DEMO_SCREEN"] {
                case "home": HomeView()
                case "stats": StatsView()
                default: RootView()
                }
            }
                .environment(model)
        }
    }
}
