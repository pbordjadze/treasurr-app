import UIKit

/// The apps stay upright on a phone, except while Live TV plays: then turning
/// the phone fills the screen. An iPad turns always.
final class ScreenTurning: NSObject, UIApplicationDelegate {
    private static var allowed = false

    static func allow(_ allow: Bool) {
        guard UIDevice.current.userInterfaceIdiom == .phone, allow != allowed else { return }
        allowed = allow
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            if !allow {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
        }
    }

    func application(
        _ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        return Self.allowed ? .allButUpsideDown : .portrait
    }
}
