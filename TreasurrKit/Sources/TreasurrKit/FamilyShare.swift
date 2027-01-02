import Foundation

// What leaves the Library soon, and titles people send each other (D38).

/// A title that goes soon, unless somebody keeps it.
public struct FamilyLeaving: Decodable, Sendable, Hashable, Identifiable {
    public let title: FamilyTitle
    /// The earliest day it goes ("2027-01-15"). It can stay longer.
    public let goes: String?

    private enum CodingKeys: CodingKey { case goes }

    public init(title: FamilyTitle, goes: String?) {
        self.title = title
        self.goes = goes
    }

    /// The title's own fields, with `goes` among them.
    public init(from decoder: any Decoder) throws {
        title = try FamilyTitle(from: decoder)
        goes = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .goes)
    }

    public var id: String { title.id }

    /// "Goes around January 15".
    public func sentence(now: Date = .now) -> String {
        guard let goes, let date = GatewayDay.parse(goes), let day = FamilyTitleDetail.day(goes, now: now) else { return "Goes soon" }
        return date > now ? "Goes around \(day)" : "Goes any day now"
    }
}

/// Somebody else who has the app.
public struct FamilyFriend: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
}

/// A title somebody sent.
public struct FamilySent: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    /// Who sent it, by name.
    public let from: String
    public let at: Date
    public let title: FamilyTitle
}

struct FamilyLeavingList: Decodable {
    let titles: [FamilyLeaving]
}

struct FamilyFriendList: Decodable {
    let people: [FamilyFriend]
}

struct FamilySentList: Decodable {
    let sent: [FamilySent]
}

/// What a notification about a title points at: "movie-949".
public struct FamilyTitleRef: Sendable, Hashable {
    public let kind: MediaKind
    public let tmdbId: Int

    public init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let kind = MediaKind(rawValue: String(parts[0])), let id = Int(parts[1]), id > 0 else { return nil }
        self.kind = kind
        tmdbId = id
    }
}

extension FamilyTitle {
    /// Only which one: its page finds out the rest.
    public init(_ ref: FamilyTitleRef) {
        self.init(kind: ref.kind, tmdbId: ref.tmdbId, title: "", status: FamilyStatus(stage: .none))
    }
}

extension APIClient {
    func familyLeaving() async throws -> (FamilyLeavingList, Data) {
        let data = try await fetch("/v1/family/leaving")
        return (try Self.decode(FamilyLeavingList.self, from: data), data)
    }

    /// Keeps it in the Library.
    public func familyKeep(itemId: String) async throws {
        _ = try await fetch("/v1/family/leaving/\(Self.escape(itemId))/keep", method: "POST")
    }

    func familyFriends() async throws -> (FamilyFriendList, Data) {
        let data = try await fetch("/v1/family/friends")
        return (try Self.decode(FamilyFriendList.self, from: data), data)
    }

    public func familySend(_ title: FamilyTitle, to personId: String) async throws {
        struct Body: Encodable {
            let personId: String
            let kind: MediaKind
            let tmdbId: Int
        }
        let body = try JSONEncoder().encode(Body(personId: personId, kind: title.kind, tmdbId: title.tmdbId))
        _ = try await fetch("/v1/family/sent", method: "POST", body: body)
    }

    func familySent() async throws -> (FamilySentList, Data) {
        let data = try await fetch("/v1/family/sent")
        return (try Self.decode(FamilySentList.self, from: data), data)
    }

    public func familyForgetSent(id: String) async throws {
        _ = try await fetch("/v1/family/sent/\(Self.escape(id))", method: "DELETE")
    }
}
