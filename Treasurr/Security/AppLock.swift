import LocalAuthentication

/// Face ID (or Touch ID), falling back to the device passcode.
enum AppLock {
    /// True when the owner authenticated. Also true when the phone has no passcode
    /// at all, since there's nothing to check against.
    static func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return error?.code == LAError.Code.passcodeNotSet.rawValue
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
