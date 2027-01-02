import SwiftUI

/// For ci/screenshots.sh: a debug build in the simulator opens signed in to a
/// pretend server on the same Mac, on the screen asked for. Nothing of this
/// works in a build people get.
enum Screenshots {
    #if DEBUG
    static let server = ProcessInfo.processInfo.environment["SCREENSHOT_SERVER"].flatMap(URL.init(string:))
    static let screen = ProcessInfo.processInfo.environment["SCREENSHOT_SCREEN"]
    /// Set here because asking the simulator to change its look can take minutes.
    static let look: ColorScheme? = switch ProcessInfo.processInfo.environment["SCREENSHOT_LOOK"] {
    case "dark": .dark
    case "light": .light
    default: nil
    }
    #else
    static let server: URL? = nil
    static let screen: String? = nil
    static let look: ColorScheme? = nil
    #endif
}
