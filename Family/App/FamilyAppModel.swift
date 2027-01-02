import SwiftUI
import TreasurrKit

/// App-wide state for Paul's TV: who's signed in (the Keychain), an invite
/// waiting to be accepted, and a note for the welcome screen. No Face ID: the
/// app can only ask for things.
@MainActor
@Observable
final class FamilyAppModel {
    private(set) var account: FamilyAccount?
    /// An invite opened from a link or the Camera, for the welcome screen.
    var pendingInvite: FamilyInvite?
    /// A note for the welcome screen (signed out, a link that didn't work).
    var notice: String?
    /// Set when an invite is opened while someone is signed in already.
    var alreadySignedIn = false

    enum Tab: Hashable {
        case home, liveTV, find
    }

    /// The tab that shows. A notification can open one.
    var tab = Tab.home
    /// A title a tapped notification is about; Home opens its page.
    var titleToOpen: FamilyTitleRef?
    /// Counts those taps: a sheet in the way closes.
    private(set) var titlesOpened = 0

    /// Paul's TV itself, or Treasurr showing Paul what it looks like (its own
    /// Keychain item; Treasurr's cache and poster loader are left alone).
    enum Role {
        case app, preview
    }

    let role: Role

    nonisolated static let keychainService = "paulstv.account"
    nonisolated static let previewKeychainService = "treasurr.familyPreview"
    nonisolated static let keychainAccount = "family"
    nonisolated static let lastServerKey = "lastServer"

    init(role: Role = .app) {
        self.role = role
        let pretend = Screenshots.server.map {
            FamilyAccount(
                baseURL: $0, token: "pretend", person: FamilyPerson(id: "1", name: "Ada"),
                device: FamilyJoinResult.Device(id: "1", name: "iPhone"))
        }
        let stored = pretend ?? Keychain.load(FamilyAccount.self, service: Self.service(role), account: Self.keychainAccount)
        account = stored
        if role == .app {
            ImageLoader.shared.client = stored.map { APIClient(baseURL: $0.baseURL, token: $0.token) }
        }
        switch Screenshots.screen {
        case "livetv": tab = .liveTV
        case "find": tab = .find
        case "title": titleToOpen = FamilyTitleRef("movie-1")
        default: break
        }
    }

    private static func service(_ role: Role) -> String {
        role == .app ? keychainService : previewKeychainService
    }

    var client: APIClient? {
        account.map { APIClient(baseURL: $0.baseURL, token: $0.token) }
    }

    /// Where "Sign in with your TV account" goes: the server this build was
    /// made for (CI sets it), else the last invite's.
    var server: URL? {
        if let text = Bundle.main.object(forInfoDictionaryKey: "PaulsTVServer") as? String,
           let url = PairingLink.validBaseURL(text) {
            return url
        }
        return UserDefaults.standard.url(forKey: Self.lastServerKey)
    }

    /// Handles `paulstv://join?…` and `https://…/join/<code>`.
    func open(url: URL) {
        guard let invite = FamilyInvite(url: url) else {
            notice = "That link isn't a working invite. Ask Paul for a new one."
            return
        }
        UserDefaults.standard.set(invite.baseURL, forKey: Self.lastServerKey)
        if account != nil {
            alreadySignedIn = true
            return
        }
        notice = nil
        pendingInvite = invite
    }

    /// A tapped notification.
    func open(_ note: PhoneNotifications.Note) {
        switch note.kind {
        case "livetv": tab = .liveTV
        case "title":
            tab = .home
            titleToOpen = note.ref.flatMap { FamilyTitleRef($0) }
            titlesOpened += 1
        default: break
        }
    }

    /// Keeps a new sign-in in the Keychain and opens the app on it.
    func signedIn(_ new: FamilyAccount) {
        do {
            try Keychain.save(new, service: Self.service(role), account: Self.keychainAccount)
        } catch {
            notice = "Couldn't save the sign-in on this \(ThisDevice.word). Try again."
            return
        }
        account = new
        guard role == .app else { return }
        ResponseCache.shared.clear()
        UserDefaults.standard.set(new.baseURL, forKey: Self.lastServerKey)
        ImageLoader.shared.client = client
        pendingInvite = nil
        notice = nil
    }

    /// Signs this phone out on the server too (best effort), then forgets it.
    func signOut() async {
        if let client {
            try? await client.familySignOut()
        }
        forget(notice: nil)
    }

    /// Removes the sign-in and everything cached, without asking the server.
    func forget(notice: String?) {
        Keychain.delete(service: Self.service(role), account: Self.keychainAccount)
        account = nil
        tab = .home
        titleToOpen = nil
        self.notice = notice
        UserDefaults.standard.removeObject(forKey: FamilyHomeModel.seenKey)
        guard role == .app else { return }
        ResponseCache.shared.clear()
        ImageLoader.shared.client = nil
    }
}

/// The screens' models (TreasurrKit) reach the server through this.
extension FamilyAppModel: GatewayContext {
    func note(_ error: any Error) {
        // The server no longer knows this phone (Paul revoked it, or the
        // account was deleted): back to the welcome screen.
        if let error = error as? APIError, error.isUnauthorized, account != nil {
            forget(notice: "You've been signed out of Paul's TV. Ask Paul for a new invite, or sign in again.")
        }
    }

    func noteSuccess() {}

    /// Paul's TV doesn't use Face ID.
    func confirmWrite(_ reason: String) async -> Bool { true }
}
