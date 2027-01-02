import Foundation
import Observation

/// What the Library shows besides its titles: what leaves soon, and what other
/// people sent. Opens on the last copy. Nothing here is worth an error on the
/// front page: without an answer, the last copy stays.
@MainActor
@Observable
public final class FamilyShareModel {
    public private(set) var leaving: [FamilyLeaving] = []
    public private(set) var sent: [FamilySent] = []
    /// Who a title can be sent to. Empty: don't offer it.
    public private(set) var friends: [FamilyFriend] = []
    /// Kept since the app opened: they say so until the next look.
    public private(set) var kept: Set<String> = []
    /// Being kept right now.
    public private(set) var keeping: Set<String> = []
    /// Why keeping one didn't work, in plain words, and which.
    public struct Problem: Sendable, Equatable {
        public let id: FamilyLeaving.ID
        public let text: String
    }
    public private(set) var problem: Problem?

    private let cache: ResponseCache
    private var restored = false
    private var run = 0
    /// Counts what they changed, so an answer asked for before doesn't undo it.
    private var changes = 0

    static let leavingKey = "family-leaving"
    static let sentKey = "family-sent"
    static let friendsKey = "family-friends"

    public init(cache: ResponseCache = .shared) {
        self.cache = cache
    }

    public func restore() {
        guard !restored else { return }
        restored = true
        leaving = cache.decoded(FamilyLeavingList.self, Self.leavingKey)?.titles ?? []
        sent = cache.decoded(FamilySentList.self, Self.sentKey)?.sent ?? []
        friends = cache.decoded(FamilyFriendList.self, Self.friendsKey)?.people ?? []
    }

    public func refresh(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        run += 1
        let current = run, before = changes
        async let leavingCall = Self.result { try await client.familyLeaving() }
        async let sentCall = Self.result { try await client.familySent() }
        async let friendsCall = Self.result { try await client.familyFriends() }
        // Each on its own: one that fails doesn't hide the others.
        if let (list, data) = answer(await leavingCall, context), current == run, before == changes {
            cache.write(Self.leavingKey, data)
            leaving = list.titles
            kept = []
            problem = nil
        }
        if let (list, data) = answer(await sentCall, context), current == run, before == changes {
            cache.write(Self.sentKey, data)
            sent = list.sent
        }
        if let (list, data) = answer(await friendsCall, context), current == run {
            cache.write(Self.friendsKey, data)
            friends = list.people
        }
    }

    private nonisolated static func result<T: Sendable>(_ call: @Sendable () async throws -> T) async -> Result<T, any Error> {
        do { return .success(try await call()) } catch { return .failure(error) }
    }

    private func answer<T>(_ result: Result<T, any Error>, _ context: any GatewayContext) -> T? {
        switch result {
        case .success(let value): return value
        case .failure(let error):
            _ = context.report(error)
            return nil
        }
    }

    /// Keeps something in the Library. True once it's kept.
    @discardableResult
    public func keep(_ item: FamilyLeaving, _ context: any GatewayContext) async -> Bool {
        guard let client = context.client, let itemId = item.title.itemId,
              !keeping.contains(item.id), !kept.contains(item.id) else { return false }
        keeping.insert(item.id)
        problem = nil
        defer { keeping.remove(item.id) }
        do {
            try await client.familyKeep(itemId: itemId)
            changes += 1
            kept.insert(item.id)
            return true
        } catch {
            guard let apiError = context.report(error) else { return false }
            if case .server(404, _, _) = apiError {
                // Off the list already: it went, or somebody kept it.
                changes += 1
                leaving.removeAll { $0.id == item.id }
            } else {
                problem = Problem(id: item.id, text: apiError.familyMessage)
            }
            return false
        }
    }

    /// When a title leaves, for its own page; nil when it stays.
    public func leaving(_ title: FamilyTitle) -> FamilyLeaving? {
        leaving.first { $0.id == title.id }
    }

    /// Takes one off the list of what they were sent. It comes back if that
    /// didn't work.
    public func forget(_ item: FamilySent, _ context: any GatewayContext) async {
        guard let client = context.client, sent.contains(item) else { return }
        changes += 1
        sent.removeAll { $0.id == item.id }
        do {
            try await client.familyForgetSent(id: item.id)
        } catch {
            let apiError = context.report(error)
            var gone = false
            if case .server(404, _, _)? = apiError { gone = true }
            if !gone {
                guard !sent.contains(where: { $0.id == item.id }) else { return }
                sent.append(item)
                sent.sort { $0.at > $1.at }
                return
            }
        }
        // A look in between may have brought it back.
        changes += 1
        sent.removeAll { $0.id == item.id }
    }
}

/// "Send to someone": one title, to one person at a time.
@MainActor
@Observable
public final class FamilySendModel {
    public let title: FamilyTitle
    public private(set) var sending: FamilyFriend.ID?
    /// Who has it now.
    public private(set) var done: Set<FamilyFriend.ID> = []
    public private(set) var problem: String?

    public init(_ title: FamilyTitle) {
        self.title = title
    }

    public func send(to friend: FamilyFriend, _ context: any GatewayContext) async {
        guard let client = context.client, sending == nil, !done.contains(friend.id) else { return }
        sending = friend.id
        problem = nil
        defer { sending = nil }
        do {
            try await client.familySend(title, to: friend.id)
            done.insert(friend.id)
        } catch {
            guard let apiError = context.report(error) else { return }
            switch apiError {
            case .server(429, _, _): problem = "That's a lot for one day. Try again tomorrow."
            case .server(404, _, _): problem = "\(friend.name) can't get titles right now."
            default: problem = apiError.familyMessage
            }
        }
    }
}
