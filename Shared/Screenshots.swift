import Foundation

/// For ci/screenshots.sh: a debug build in the simulator opens signed in to a
/// pretend server on the same Mac, on the screen asked for. Nothing of this
/// works in a build people get.
enum Screenshots {
    #if DEBUG
    static let server = ProcessInfo.processInfo.environment["SCREENSHOT_SERVER"].flatMap(URL.init(string:))
    static let screen = ProcessInfo.processInfo.environment["SCREENSHOT_SCREEN"]
    #else
    static let server: URL? = nil
    static let screen: String? = nil
    #endif
}
