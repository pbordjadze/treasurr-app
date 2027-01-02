import Foundation
import Observation

/// The one big library: what they can watch and what they can ask for, in one
/// list that goes on as they scroll. Opens on the last copy of "Everything".
@MainActor
@Observable
public final class FamilyLibraryModel {
    public private(set) var filter = FamilyLibraryFilter()
    public private(set) var titles: [FamilyTitle] = []
    public private(set) var loading = false
    /// The page to ask for next; nil when that was everything.
    public private(set) var next: Int?
    public private(set) var error: APIError?
    /// The list shown is an answer for `filter` (not an empty start).
    public private(set) var loaded = false

    private let cache: ResponseCache
    private var restored = false
    private var run = 0
    private var pages = 0

    static let cacheKey = "family-library"
    /// A page can come back empty, or with only titles seen already.
    static let emptyPages = 4

    public init(cache: ResponseCache = .shared) {
        self.cache = cache
    }

    public func restore() {
        guard !restored else { return }
        restored = true
        guard filter.isAll, titles.isEmpty, let page = cache.decoded(FamilyLibraryPage.self, Self.cacheKey) else { return }
        titles = Self.unique(page.titles)
        loaded = true
    }

    /// Another choice: the list starts over.
    public func show(_ filter: FamilyLibraryFilter, _ context: any GatewayContext) async {
        guard filter != self.filter else { return }
        self.filter = filter
        run += 1
        titles = []
        pages = 0
        next = nil
        error = nil
        loaded = false
        loading = false
        await refresh(context)
    }

    /// The first page again. Someone who scrolled on keeps their place (only
    /// what's listed is brought up to date) unless they ask, with `startOver`.
    public func refresh(_ context: any GatewayContext, startOver: Bool = false) async {
        guard let client = context.client else { return }
        restore()
        run += 1
        let current = run
        let wanted = filter
        loading = true
        defer {
            if current == run { loading = false }
        }
        do {
            let (page, data) = try await client.familyLibrary(wanted)
            guard current == run else { return }
            if wanted.isAll { cache.write(Self.cacheKey, data) }
            if pages > 1, !startOver {
                let fresh = Dictionary(page.titles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                titles = titles.map { fresh[$0.id] ?? $0 }
            } else {
                titles = Self.unique(page.titles)
                next = page.next
                pages = 1
            }
            loaded = true
            error = context.report(nil)
        } catch {
            guard current == run, let apiError = context.report(error) else { return }
            self.error = apiError
        }
    }

    /// The next page, when the end of the list shows.
    public func more(_ context: any GatewayContext) async {
        guard let client = context.client, !loading, next != nil else { return }
        run += 1
        let current = run
        loading = true
        defer {
            if current == run { loading = false }
        }
        var tries = 0
        while let number = next, tries < Self.emptyPages {
            tries += 1
            do {
                let (page, _) = try await client.familyLibrary(filter, page: number)
                guard current == run else { return }
                let known = Set(titles.map(\.id))
                let new = Self.unique(page.titles).filter { !known.contains($0.id) }
                titles += new
                next = page.next
                pages += 1
                error = context.report(nil)
                if !new.isEmpty { return }
            } catch {
                guard current == run, let apiError = context.report(error) else { return }
                self.error = apiError
                return
            }
        }
    }

    /// After asking for something, or when its page knew better.
    public func asked(_ request: FamilyRequest) {
        titles = titles.map { $0.kind == request.kind && $0.tmdbId == request.tmdbId && !$0.status.isReady ? $0.with(request.status) : $0 }
    }

    private static func unique(_ list: [FamilyTitle]) -> [FamilyTitle] {
        var seen: Set<String> = []
        return list.filter { seen.insert($0.id).inserted }
    }
}
