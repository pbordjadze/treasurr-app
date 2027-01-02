import Foundation

// What one person might like, in rows that say why (D40).

public struct FamilySuggestionRow: Decodable, Sendable, Hashable, Identifiable {
    /// The title that led to these; nil for the mix of everything.
    public let because: String?
    /// They hearted it rather than watched it.
    public let loved: Bool
    public let titles: [FamilyTitle]

    private enum CodingKeys: CodingKey { case because, loved, titles }

    init(because: String?, loved: Bool, titles: [FamilyTitle]) {
        self.because = because
        self.loved = loved
        self.titles = titles
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        because = try values.decodeIfPresent(String.self, forKey: .because)
        loved = try values.decodeIfPresent(Bool.self, forKey: .loved) ?? false
        titles = try values.decode([FamilyTitle].self, forKey: .titles)
    }

    public var id: String { heading }

    public var heading: String {
        guard let because else { return "You might like" }
        return loved ? "Because you love \(because)" : "Because you watched \(because)"
    }

    func with(_ titles: [FamilyTitle]) -> FamilySuggestionRow {
        FamilySuggestionRow(because: because, loved: loved, titles: titles)
    }
}

struct FamilySuggestions: Decodable {
    let rows: [FamilySuggestionRow]
}

struct FamilyTitleList: Decodable {
    let titles: [FamilyTitle]
}

extension APIClient {
    func familySuggestions() async throws -> (FamilySuggestions, Data) {
        let data = try await fetch("/v1/family/suggestions")
        return (try Self.decode(FamilySuggestions.self, from: data), data)
    }

    /// "Not for me", or taking that back.
    public func familyNotForMe(_ title: FamilyTitle, _ not: Bool) async throws {
        _ = try await fetch("/v1/family/suggestions/not/\(title.kind.rawValue)/\(title.tmdbId)", method: not ? "PUT" : "DELETE")
    }

    /// "More like this".
    public func familySimilar(_ kind: MediaKind, _ tmdbId: Int) async throws -> [FamilyTitle] {
        let list: FamilyTitleList = try await get("/v1/family/titles/\(kind.rawValue)/\(tmdbId)/similar")
        return list.titles
    }
}
