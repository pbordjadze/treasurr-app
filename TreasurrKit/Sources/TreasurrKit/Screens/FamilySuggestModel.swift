import Foundation
import Observation

/// The Library's suggestions. Opens on the last copy; without an answer that
/// stays, since nothing here is worth an error on the front page.
@MainActor
@Observable
public final class FamilySuggestModel {
    public private(set) var rows: [FamilySuggestionRow] = []
    /// "Not for me" a moment ago, to take back.
    public private(set) var undo: FamilyTitle?
    /// Why "Not for me" didn't work, in plain words.
    public private(set) var problem: String?

    private let cache: ResponseCache
    private var restored = false
    private var run = 0
    /// Said no to since the app opened. An older answer, or the last copy,
    /// still has them.
    private var not: Set<String> = []
    private var fetched: [FamilySuggestionRow] = []
    private var at: Date?
    /// One "Not for me" or Undo at a time, in the order they were tapped.
    private var writing: Task<Void, Never>?
    private var taps = 0
    /// The latest tap on each title, and what the server last agreed to.
    private var lastTap: [String: Int] = [:]
    private var agreed: [String: Bool] = [:]

    static let cacheKey = "family-suggestions"
    /// The server remembers them all; these are for the last copy.
    static let notKey = "family-suggestions-not"
    static let notLimit = 200
    /// They change slowly, and cost the server some work.
    static let keepFor: TimeInterval = 15 * 60

    public init(cache: ResponseCache = .shared) {
        self.cache = cache
    }

    public func restore() {
        guard !restored else { return }
        restored = true
        not = Set((cache.decoded([String].self, Self.notKey) ?? []).suffix(Self.notLimit))
        show(cache.decoded(FamilySuggestions.self, Self.cacheKey)?.rows ?? [])
    }

    /// Asks again when the last answer is old, or when they ask (`now`).
    public func refresh(_ context: any GatewayContext, now: Bool = false) async {
        guard let client = context.client else { return }
        restore()
        if !now, let at, Date.now.timeIntervalSince(at) < Self.keepFor { return }
        run += 1
        let current = run
        do {
            let (answer, data) = try await client.familySuggestions()
            guard current == run else { return }
            cache.write(Self.cacheKey, data)
            at = .now
            problem = nil
            show(answer.rows)
        } catch {
            _ = context.report(error)
        }
    }

    private func show(_ rows: [FamilySuggestionRow]) {
        fetched = rows
        self.rows = rows.compactMap { row in
            let titles = row.titles.filter { !not.contains($0.id) }
            return titles.isEmpty ? nil : row.with(titles)
        }
    }

    /// It's one of these, so "Not for me" makes sense on its page.
    public func has(_ title: FamilyTitle) -> Bool {
        rows.contains { $0.titles.contains { $0.id == title.id } }
    }

    /// "Not for me": gone at once, and never suggested again.
    public func notForMe(_ title: FamilyTitle, _ context: any GatewayContext) async {
        await set(title, not: true, context)
    }

    /// Takes the last one back.
    public func takeBack(_ context: any GatewayContext) async {
        guard let title = undo else { return }
        await set(title, not: false, context)
    }

    private func set(_ title: FamilyTitle, not isNot: Bool, _ context: any GatewayContext) async {
        guard let client = context.client else { return }
        problem = nil
        if agreed[title.id] == nil { agreed[title.id] = not.contains(title.id) }
        mark(title, isNot)
        taps += 1
        lastTap[title.id] = taps
        let tap = taps, before = writing
        let write = Task {
            await before?.value
            do {
                try await client.familyNotForMe(title, isNot)
                agreed[title.id] = isNot
            } catch {
                // What they chose since for this title counts, not this.
                guard let apiError = context.report(error), tap == lastTap[title.id] else { return }
                mark(title, agreed[title.id] ?? !isNot)
                if undo?.id == title.id { undo = nil }
                problem = apiError.familyMessage
            }
        }
        writing = write
        await write.value
    }

    private func mark(_ title: FamilyTitle, _ isNot: Bool) {
        if isNot {
            not.insert(title.id)
            undo = title
        } else {
            not.remove(title.id)
            if undo?.id == title.id { undo = nil }
        }
        if let data = try? JSONEncoder().encode(Array(not)) { cache.write(Self.notKey, data) }
        show(fetched)
    }

    /// The note with "Undo" has been there long enough.
    public func forgetUndo(_ title: FamilyTitle) {
        if undo?.id == title.id { undo = nil }
    }

    /// After asking for something: its new status.
    public func asked(_ request: FamilyRequest) {
        show(fetched.map { row in
            row.with(row.titles.map {
                $0.kind == request.kind && $0.tmdbId == request.tmdbId && !$0.status.isReady ? $0.with(request.status) : $0
            })
        })
    }
}

/// "More like this" on a title's page. Nothing to show is fine.
@MainActor
@Observable
public final class FamilySimilarModel {
    public private(set) var titles: [FamilyTitle] = []
    private var loaded = false

    public init() {}

    public func load(_ title: FamilyTitle, _ context: any GatewayContext) async {
        guard !loaded, let client = context.client else { return }
        do {
            titles = try await client.familySimilar(title.kind, title.tmdbId)
            loaded = true
        } catch {
            _ = context.report(error)
        }
    }
}
