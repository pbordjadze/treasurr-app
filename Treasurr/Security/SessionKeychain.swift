import Foundation

/// The pairing (base URL + device token) as one Keychain item (Shared/Keychain).
extension Keychain {
    private static let service = "treasurr.session"
    private static let account = "gateway"

    static func loadSession() -> StoredSession? {
        load(StoredSession.self, service: service, account: account)
    }

    static func saveSession(_ session: StoredSession) throws {
        try save(session, service: service, account: account)
    }

    static func deleteSession() {
        delete(service: service, account: account)
    }
}
