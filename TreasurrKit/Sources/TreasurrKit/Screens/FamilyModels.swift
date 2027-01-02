import Foundation
import Observation

// The family app's screens. Every call goes through a
// GatewayContext whose `confirmWrite` always says yes: Paul's TV has no Face ID.

// MARK: - Joining

/// The welcome screen: an invite (from a QR code or a link) or a Jellyfin
/// sign-in, ending in a `FamilyAccount` for the Keychain.
@MainActor
@Observable
public final class FamilyJoinModel {
    /// The invite being looked at, and who it's for once the gateway said so.
    public private(set) var invite: FamilyInvite?
    public private(set) var preview: FamilyInvitePreview?
    public private(set) var checking = false
    public private(set) var working = false
    /// What went wrong, in plain words.
    public private(set) var problem: String?

    public var username = ""
    public var password = ""

    private let makeClient: @Sendable (URL) -> APIClient
    private var openRun = 0

    /// `makeClient` builds a client without a token for a server (tests swap it).
    public init(makeClient: @escaping @Sendable (URL) -> APIClient = { APIClient(baseURL: $0, token: nil) }) {
        self.makeClient = makeClient
    }

    /// Looks up who an invite is for. A used or expired one says so.
    public func open(_ invite: FamilyInvite) async {
        openRun += 1
        let run = openRun
        self.invite = invite
        preview = nil
        problem = nil
        checking = true
        defer {
            if run == openRun { checking = false }
        }
        do {
            let found = try await makeClient(invite.baseURL).familyInvitePreview(code: invite.code)
            guard run == openRun else { return }
            preview = found
        } catch {
            guard run == openRun, let apiError = APIError.from(error) else { return }
            if case .server(404, _, _) = apiError {
                problem = "This invite has expired or was already used. Ask Paul for a new one."
            } else {
                problem = apiError.familyMessage
            }
        }
    }

    /// A scanned QR code or a pasted link; false if it isn't an invite.
    @discardableResult
    public func open(scanned text: String) async -> Bool {
        guard let invite = FamilyInvite(scanned: text) else {
            problem = "That code isn't an invite to Paul's TV. Ask Paul for a new one."
            return false
        }
        await open(invite)
        return true
    }

    public func cancelInvite() {
        openRun += 1
        invite = nil
        preview = nil
        checking = false
        problem = nil
    }

    /// Before trying another way in: one way's problem isn't the next one's.
    public func clearProblem() {
        problem = nil
    }

    /// Joins with the open invite.
    public func join(deviceName: String? = nil) async -> FamilyAccount? {
        guard let invite, !working else { return nil }
        working = true
        problem = nil
        defer { working = false }
        do {
            let result = try await makeClient(invite.baseURL).familyJoin(code: invite.code, deviceName: deviceName)
            return FamilyAccount(baseURL: invite.baseURL, result)
        } catch {
            problem = APIError.from(error)?.familyMessage
            return nil
        }
    }

    public var canSignIn: Bool {
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty && !working
    }

    /// Signs in with the Jellyfin username and password used on the TV.
    public func signIn(server: URL, deviceName: String? = nil) async -> FamilyAccount? {
        guard canSignIn else { return nil }
        working = true
        problem = nil
        defer { working = false }
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let result = try await makeClient(server).familySignIn(username: name, password: password, deviceName: deviceName)
            password = ""
            return FamilyAccount(baseURL: server, result)
        } catch {
            problem = APIError.from(error)?.familyMessage
            return nil
        }
    }
}

// MARK: - Home

/// Home: who they are, their requests (ready first), what's new, and picks.
/// Opens on the last copy and refreshes quietly.
@MainActor
@Observable
public final class FamilyHomeModel {
    public private(set) var me: FamilyMe?
    /// Ready first, then what's moving, then the rest; newest first within each.
    public private(set) var requests: [FamilyRequest] = []
    public private(set) var picks: [FamilyTitle] = []
    public private(set) var new: [FamilyTitle] = []
    public private(set) var error: APIError?
    public private(set) var loaded = false
    /// Requests that became ready since the app last showed them. Celebrate,
    /// then call `celebrated()`.
    public private(set) var newlyReady: [FamilyRequest] = []

    private let cache: ResponseCache
    private let defaults: UserDefaults
    private var restored = false
    private var refreshRun = 0

    static let homeKey = "family-home"
    static let meKey = "family-me"
    /// The requests already celebrated. Cleared on sign-out, so the next
    /// person on the phone isn't greeted with confetti for all of theirs.
    public static let seenKey = "family.readySeen"
    static let seenLimit = 200

    public init(cache: ResponseCache = .shared, defaults: UserDefaults = .standard) {
        self.cache = cache
        self.defaults = defaults
    }

    /// Shows the last copy from disk, once.
    public func restore() {
        guard !restored else { return }
        restored = true
        me = cache.decoded(FamilyMe.self, Self.meKey)
        if let home = cache.decoded(FamilyHome.self, Self.homeKey) {
            show(home)
            // The last copy is an answer: "Nothing asked for yet" shows
            // straight away rather than a spinner.
            if home.requests != nil { loaded = true }
        }
    }

    public var canRequest: Bool { me?.canRequest ?? true }
    public var hasLiveTV: Bool { me?.liveTV ?? false }

    public func refresh(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        async let meCall = client.familyMe()
        async let homeCall = client.familyHome()
        do {
            let (me, meData) = try await meCall
            let (home, homeData) = try await homeCall
            guard run == refreshRun else { return }
            cache.write(Self.meKey, meData)
            self.me = me
            if home.requests != nil {
                cache.write(Self.homeKey, homeData)
            }
            show(home)
            error = context.report(nil)
        } catch {
            guard run == refreshRun else { return }
            if let apiError = context.report(error) {
                self.error = apiError
            }
        }
        loaded = true
    }

    /// After asking for something: shows the request right away, and the
    /// title's new status wherever it's listed.
    public func asked(_ request: FamilyRequest) {
        var list = requests.filter { $0.id != request.id }
        list.append(request)
        requests = Self.sorted(list)
        picks = picks.map { $0.kind == request.kind && $0.tmdbId == request.tmdbId && !$0.status.isReady ? $0.with(request.status) : $0 }
    }

    /// Where a title in a list stands: their own request knows best how far
    /// along it is.
    public func status(of title: FamilyTitle) -> FamilyStatus {
        guard !title.status.isReady,
              let request = requests.first(where: { $0.kind == title.kind && $0.tmdbId == title.tmdbId }),
              request.status.isOnItsWay || request.status.isReady
        else { return title.status }
        return request.status
    }

    /// Something they asked for is on its way: the Library looks now and then.
    public var hasMoving: Bool { requests.contains { $0.status.isOnItsWay && !$0.status.isReady } }

    /// Marks these (default: all of `newlyReady`) as celebrated.
    public func celebrated(_ ids: [Int]? = nil) {
        let done = Set(ids ?? newlyReady.map(\.id))
        var seen = seenReady ?? []
        seen.formUnion(done)
        save(seen)
        newlyReady.removeAll { done.contains($0.id) }
    }

    private func show(_ home: FamilyHome) {
        if let list = home.requests {
            requests = Self.sorted(list)
        }
        picks = home.picks
        new = home.new
        noteReady()
    }

    /// Finds requests that are ready and weren't before. The first time (just
    /// joined), whatever is ready already is taken as seen.
    private func noteReady() {
        let ready = requests.filter(\.status.isReady)
        guard let seen = seenReady else {
            save(Set(ready.map(\.id)))
            newlyReady = []
            return
        }
        newlyReady = ready.filter { !seen.contains($0.id) }
    }

    private var seenReady: Set<Int>? {
        (defaults.array(forKey: Self.seenKey) as? [Int]).map(Set.init)
    }

    private func save(_ seen: Set<Int>) {
        // Seerr's ids only grow: keep the newest.
        defaults.set(Array(seen.sorted(by: >).prefix(Self.seenLimit)), forKey: Self.seenKey)
    }

    // MARK: The Library's row of requests

    /// How many requests the Library's row shows; the rest are a tap away.
    public static let homeLimit = 6
    /// What was asked for this recently stays in the row.
    static let recentDays = 14

    /// The Library's row of requests, at most `homeLimit`: what just became ready, then
    /// what's on its way, then anything asked for in the last two weeks.
    public func recent(now: Date = .now) -> [FamilyRequest] {
        let since = now.addingTimeInterval(-Double(Self.recentDays) * 86_400)
        let fresh = Set(newlyReady.map(\.id))
        func rank(_ r: FamilyRequest) -> Int? {
            if fresh.contains(r.id) { return 0 }
            switch r.status.stage {
            case .downloading, .approved, .waiting, .unknown: return 1
            default: return r.created >= since ? 2 : nil
            }
        }
        let ranked = requests.compactMap { r in rank(r).map { (r, $0) } }
        let ordered = ranked.enumerated().sorted { a, b in
            a.element.1 != b.element.1 ? a.element.1 < b.element.1 : a.offset < b.offset
        }
        return Array(ordered.prefix(Self.homeLimit).map(\.element.0))
    }

    /// A group on the "See all" screen.
    public struct RequestGroup: Identifiable, Sendable {
        public let title: String
        public let requests: [FamilyRequest]
        public var id: String { title }
    }

    /// Every request, for "See all": ready, on its way, didn't work out.
    public var requestGroups: [RequestGroup] {
        let byNewest = requests.sorted { $0.created != $1.created ? $0.created > $1.created : $0.id > $1.id }
        let groups: [(String, (FamilyStatus) -> Bool)] = [
            ("Ready to watch", { $0.isReady }),
            ("On its way", { [.waiting, .approved, .downloading, .unknown].contains($0.stage) }),
            ("Didn't work out", { [.failed, .declined, .unavailable, .none].contains($0.stage) }),
        ]
        return groups.compactMap { title, test in
            let list = byNewest.filter { test($0.status) }
            return list.isEmpty ? nil : RequestGroup(title: title, requests: list)
        }
    }

    static func sorted(_ list: [FamilyRequest]) -> [FamilyRequest] {
        list.sorted { a, b in
            if a.status.order != b.status.order { return a.status.order < b.status.order }
            if a.created != b.created { return a.created > b.created }
            return a.id > b.id
        }
    }

    /// Forgets the celebration bookkeeping (signing out).
    public func forget() {
        defaults.removeObject(forKey: Self.seenKey)
        me = nil
        requests = []
        picks = []
        new = []
        newlyReady = []
        error = nil
        loaded = false
        restored = false
    }
}

// MARK: - A title

/// A title's page: what it is, one button that says what will happen, and
/// where it's at, live, until it's ready.
@MainActor
@Observable
public final class FamilyTitleModel {
    /// What the page shows straight away (from the list it was opened from).
    public let title: FamilyTitle
    public private(set) var detail: FamilyTitleDetail?
    public private(set) var error: APIError?
    /// What's being asked for right now.
    public private(set) var asking: FamilySeasons?
    /// The last thing they asked for here.
    public private(set) var asked: FamilyRequest?
    /// Why asking didn't work, in plain words.
    public private(set) var problem: String?

    private var loadRun = 0

    public init(_ title: FamilyTitle) {
        self.title = title
    }

    public var status: FamilyStatus {
        let known = detail?.status ?? title.status
        guard known.stage == .none else { return known }
        // Just asked, and the server's page hasn't caught up.
        if let asked { return asked.status }
        // Opened from their declined request: Seerr has forgotten the title
        // again, but Paul's answer is what matters to them.
        return title.status.stage == .declined ? title.status : known
    }

    public var seasons: [FamilySeason] { detail?.seasonList ?? [] }

    /// What the big button does.
    public enum Action: Equatable, Sendable {
        /// "Request", or "Request the rest" of a show that's partly here.
        case ask(String)
        /// Only one season or so at a time: from the list.
        case pickSeason
        /// Nothing to do: the status says where it's at.
        case none
        /// Their limit is used up; the sentence says so.
        case limit(String)
        /// Seerr has no account for them yet.
        case notSetUp
    }

    public func action(_ me: FamilyMe?) -> Action {
        let stage = status.stage
        let rest = stage == .partial && title.kind == .tv && seasons.contains(where: \.canAsk)
        guard stage == .none || rest else { return .none }
        guard me?.canRequest ?? true else { return .notSetUp }
        if let limit = me?.limits?.limit(for: title.kind), limit.left < 1,
           let sentence = me?.limits?.sentence(for: title.kind) {
            return .limit(sentence)
        }
        // All of it is too much, and the newest season is here: the season
        // list below has the buttons.
        if title.kind == .tv, !seasons.isEmpty, !canAskForAll(me), !canAskForNewest { return .pickSeason }
        return .ask(rest ? "Request the rest" : "Request")
    }

    /// Whether the whole show (what's missing of it) fits in what they may
    /// still ask for. Otherwise they pick seasons.
    public func canAskForAll(_ me: FamilyMe?) -> Bool {
        guard let left = me?.limits?.seasons?.left else { return true }
        let missing = seasons.isEmpty ? detail?.seasons ?? 1 : seasons.filter(\.canAsk).count
        return missing <= left
    }

    /// The newest season is there to be asked for.
    public var canAskForNewest: Bool {
        seasons.isEmpty || seasons.max { $0.number < $1.number }?.canAsk == true
    }

    public func canAsk(for season: FamilySeason, _ me: FamilyMe?) -> Bool {
        ![.declined, .unavailable].contains(status.stage) && season.canAsk && me?.canRequest ?? true && (me?.limits?.seasons?.left ?? 1) > 0
    }

    // MARK: Requested, downloading, ready

    /// Something about it can change by itself: keep looking.
    public var isMoving: Bool {
        Self.isMoving(status) || seasons.contains { Self.isMoving($0.status) }
    }

    private static func isMoving(_ status: FamilyStatus) -> Bool {
        [.waiting, .approved, .downloading, .failed, .unknown].contains(status.stage)
    }

    public struct Step: Sendable, Equatable, Identifiable {
        public enum State: Sendable { case done, now, later }
        public let id: Int
        public let title: String
        public let state: State
        /// 0–1, while this step is downloading.
        public let progress: Double?
    }

    /// The way from asked to ready; empty when it isn't on its way.
    public var steps: [Step] {
        let status = status
        func way(_ asked: String, _ coming: String, now: Int, _ progress: Double? = nil) -> [Step] {
            [asked, coming, "Ready to watch"].enumerated().map { n, title in
                Step(id: n, title: title, state: n < now ? .done : n == now ? .now : .later, progress: n == 1 ? progress : nil)
            }
        }
        switch status.stage {
        case .waiting:
            return way("Waiting for Paul to say yes", "Downloading", now: 0)
        case .approved, .unknown:
            let notOut = detail?.why == .notOut || detail?.why == .inCinemas
            return way("Requested", notOut ? "Waiting for it to come out" : "Finding a copy", now: 1)
        case .downloading:
            return way("Requested", status.label, now: 1, status.progress)
        default: return []
        }
    }

    // MARK: Loading and asking

    public func load(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        loadRun += 1
        let run = loadRun
        do {
            let found = try await client.familyTitle(title.kind, title.tmdbId)
            guard run == loadRun else { return }
            detail = found
            error = context.report(nil)
        } catch {
            guard run == loadRun else { return }
            if let apiError = context.report(error) {
                self.error = apiError
            }
        }
    }

    /// Loads it and, while it's on its way, looks again every so often, for as
    /// long as the page is open.
    public func follow(_ context: any GatewayContext, every pause: Duration = .seconds(10)) async {
        await load(context)
        while true {
            do { try await Task.sleep(for: pause) } catch { return }
            if isMoving || detail == nil, asking == nil {
                await load(context)
            }
        }
    }

    /// Asks for it. Shows: every missing season, the newest, or one.
    @discardableResult
    public func ask(_ seasons: FamilySeasons = .all, _ context: any GatewayContext) async -> FamilyRequest? {
        guard let client = context.client, asking == nil else { return nil }
        if asked != nil {
            // Again only for more of a show.
            let left = switch seasons {
            case .all: self.seasons.contains(where: \.canAsk)
            case .latest: !self.seasons.isEmpty && canAskForNewest
            case .number(let n): self.seasons.contains { $0.number == n && $0.canAsk }
            }
            guard left else { return nil }
        }
        asking = seasons
        problem = nil
        defer { asking = nil }
        do {
            let request = try await client.familyRequest(title.kind, title.tmdbId, seasons: seasons)
            asked = request
            context.noteSuccess()
            await load(context)
            return request
        } catch {
            guard let apiError = APIError.from(error) else { return nil }
            context.note(apiError)
            if case .server(409, "already_requested", _) = apiError {
                // Someone else asked meanwhile, or it arrived: show where it's at.
                problem = "Good news: it's already here or on its way."
                await load(context)
            } else {
                problem = apiError.familyMessage
            }
            return nil
        }
    }
}

// MARK: - Search

/// "What would you like to watch?"
@MainActor
@Observable
public final class FamilySearchModel {
    public var query = ""
    public private(set) var results: [FamilyTitle] = []
    /// The search the results belong to.
    public private(set) var resultsFor = ""
    public private(set) var searching = false
    public private(set) var error: APIError?

    private var run = 0

    public init() {}

    /// The results that fit the Library's movies/shows/ready choice.
    public func results(_ filter: FamilyLibraryFilter) -> [FamilyTitle] {
        results.filter { (filter.kind == nil || $0.kind == filter.kind) && (!filter.readyOnly || $0.status.isReady) }
    }

    public var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Call it from a task restarted on every keystroke (after a short pause);
    /// stale answers are dropped.
    public func search(_ context: any GatewayContext) async {
        let text = String(trimmedQuery.prefix(100))
        guard !text.isEmpty else {
            clear()
            return
        }
        guard let client = context.client else { return }
        run += 1
        let current = run
        searching = true
        defer {
            if current == run { searching = false }
        }
        do {
            let found = try await client.familySearch(text)
            guard current == run else { return }
            results = found
            resultsFor = text
            error = context.report(nil)
        } catch {
            guard current == run, let apiError = context.report(error) else { return }
            self.error = apiError
        }
    }

    public func clear() {
        run += 1
        results = []
        resultsFor = ""
        searching = false
        error = nil
    }

    public func asked(_ request: FamilyRequest) {
        results = results.map { $0.kind == request.kind && $0.tmdbId == request.tmdbId && !$0.status.isReady ? $0.with(request.status) : $0 }
    }
}

// MARK: - Live TV: channels

/// Their own Live TV channel requests, and asking for a new one (gateway D21).
@MainActor
@Observable
public final class FamilyChannelsModel {
    public private(set) var requests: [ChannelRequest] = []
    public private(set) var error: APIError?
    public private(set) var loaded = false
    public private(set) var working = false
    /// How the last ask or withdraw went.
    public private(set) var outcome: WriteOutcome?

    public var query = ""
    public private(set) var results: [ChannelEntry] = []
    public private(set) var resultsFor = ""
    public private(set) var searching = false
    public private(set) var searchError: APIError?

    private let cache: ResponseCache
    private var restored = false
    private var refreshRun = 0
    private var searchRun = 0

    static let cacheKey = "family-channels"

    public init(cache: ResponseCache = .shared) {
        self.cache = cache
    }

    public func restore() {
        guard !restored else { return }
        restored = true
        if let list = cache.decoded(FamilyChannelList.self, Self.cacheKey) {
            requests = list.requests
        }
    }

    /// Waiting or being set up, oldest first.
    public var open: [ChannelRequest] {
        requests.filter(\.status.isOpen).sorted { $0.created < $1.created }
    }

    /// Added or declined (withdrawn ones aren't worth showing), newest first.
    public var answered: [ChannelRequest] {
        requests.filter { $0.status == .added || $0.status == .declined }.sorted { $0.updated > $1.updated }
    }

    public func refresh(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        do {
            let (list, data) = try await client.familyChannels()
            guard run == refreshRun else { return }
            cache.write(Self.cacheKey, data)
            requests = list
            error = context.report(nil)
        } catch {
            guard run == refreshRun, let apiError = context.report(error) else { return }
            self.error = apiError
        }
        loaded = true
    }

    /// Asks for a channel from the provider's list.
    @discardableResult
    public func ask(_ channel: ChannelEntry, note: String, _ context: any GatewayContext) async -> Bool {
        let id = channel.id
        return await send(note: note, done: "Asked for \(shortName(channel.name)). Paul will let you know.", context) {
            try await $0.familyAskChannel(streamId: id, note: $1)
        }
    }

    /// Asks for a channel by name.
    @discardableResult
    public func ask(name: String, note: String, _ context: any GatewayContext) async -> Bool {
        let channel = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !channel.isEmpty else { return false }
        return await send(note: note, done: "Asked for \(shortName(channel)). Paul will let you know.", context) {
            try await $0.familyAskChannel(name: channel, note: $1)
        }
    }

    private func send(
        note: String, done: String, _ context: any GatewayContext,
        _ call: @Sendable (APIClient, String?) async throws -> ChannelRequest
    ) async -> Bool {
        guard let client = context.client, !working else { return false }
        let text = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        working = true
        defer { working = false }
        do {
            let created = try await call(client, text.isEmpty ? nil : text)
            requests.insert(created, at: 0)
            context.noteSuccess()
            outcome = WriteOutcome(message: done, succeeded: true)
            return true
        } catch {
            guard let apiError = APIError.from(error) else { return false }
            context.note(apiError)
            outcome = WriteOutcome(message: apiError.familyMessage, succeeded: false)
            return false
        }
    }

    /// Takes back a request that's still waiting.
    public func withdraw(_ request: ChannelRequest, _ context: any GatewayContext) async {
        guard let client = context.client, request.status == .pending, !working else { return }
        working = true
        defer { working = false }
        do {
            try await client.familyWithdrawChannel(id: request.id)
            context.noteSuccess()
            requests.removeAll { $0.id == request.id }
            outcome = WriteOutcome(message: "Took back \(shortName(request.channel))", succeeded: true)
            await refresh(context)
        } catch {
            guard let apiError = APIError.from(error) else { return }
            context.note(apiError)
            outcome = WriteOutcome(message: apiError.familyMessage, succeeded: false)
        }
    }

    /// Searches the provider's list; restart on every keystroke after a pause.
    public func search(_ context: any GatewayContext) async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            searchRun += 1
            results = []
            resultsFor = ""
            searchError = nil
            searching = false
            return
        }
        guard let client = context.client else { return }
        searchRun += 1
        let run = searchRun
        searching = true
        defer {
            if run == searchRun { searching = false }
        }
        do {
            let found = try await client.familySearchChannels(text)
            guard run == searchRun else { return }
            results = found
            resultsFor = text
            searchError = context.report(nil)
        } catch {
            guard run == searchRun, let apiError = context.report(error) else { return }
            searchError = apiError
        }
    }

    /// Whether they've asked for this channel already (and it's still open).
    public func hasAsked(_ channel: ChannelEntry) -> Bool {
        requests.contains { $0.streamId == channel.id && $0.status.isOpen }
    }
}

extension ChannelRequest.Status {
    /// The family app's words for a channel request.
    public var familyLabel: String {
        switch self {
        case .pending: "Waiting for Paul"
        case .approved: "Paul's setting it up"
        case .added: "Added to Live TV"
        case .declined: "Paul said no this time"
        case .withdrawn: "Taken back"
        case .unknown: "Asked for"
        }
    }
}

// MARK: - Live TV: the helper

/// "Live TV acting up?": pick what's wrong, the helper checks (about a
/// minute), then a plain answer (gateway D23).
@MainActor
@Observable
public final class FamilyHelpModel {
    public var problem: LiveTVProblem?
    public var note = ""
    public private(set) var check: FamilyHelpCheck?
    public private(set) var starting = false
    /// Couldn't start a check, or lost track of it.
    public private(set) var trouble: String?

    private let pollEvery: Duration
    private let giveUpAfter: Duration
    private var followRun = 0

    public init(pollEvery: Duration = .seconds(3), giveUpAfter: Duration = .seconds(240)) {
        self.pollEvery = pollEvery
        self.giveUpAfter = giveUpAfter
    }

    public enum Phase: Equatable, Sendable {
        case choosing
        case checking
        case answered(message: String, fixed: Bool)
    }

    public var phase: Phase {
        guard let check else { return starting ? .checking : .choosing }
        if check.isChecking { return .checking }
        let fallback = check.status == "failed"
            ? "Sorry, I couldn't finish checking. Paul has the details."
            : "I've looked into it. Paul has the details."
        return .answered(message: check.message ?? fallback, fixed: check.fixed)
    }

    /// Starts a check, then follows it to the answer.
    public func start(_ context: any GatewayContext) async {
        guard let problem, let client = context.client, !starting, check?.isChecking != true else { return }
        starting = true
        trouble = nil
        let text = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        do {
            check = try await client.familyHelp(problem, note: text.isEmpty ? nil : text)
            context.noteSuccess()
        } catch {
            starting = false
            guard let apiError = APIError.from(error) else { return }
            context.note(apiError)
            trouble = apiError.familyMessage
            return
        }
        starting = false
        await follow(context)
    }

    /// Polls the check until it's answered (or it takes far too long). Safe to
    /// call again when the screen comes back.
    public func follow(_ context: any GatewayContext) async {
        guard let id = check?.id, check?.isChecking == true, let client = context.client else { return }
        followRun += 1
        let run = followRun
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: giveUpAfter)
        var misses = 0
        while run == followRun, check?.isChecking == true {
            guard clock.now < deadline else {
                trouble = "This is taking longer than usual. Paul will see what the check found."
                return
            }
            do {
                try await Task.sleep(for: pollEvery)
            } catch {
                return  // cancelled: the screen went away
            }
            guard run == followRun else { return }
            do {
                check = try await client.familyHelpCheck(id: id)
                misses = 0
            } catch {
                guard let apiError = APIError.from(error) else { return }
                misses += 1
                if apiError.isUnauthorized || misses >= 5 {
                    context.note(apiError)
                    trouble = apiError.familyMessage
                    return
                }
            }
        }
    }

    /// Back to the start (another problem, or done).
    public func reset() {
        followRun += 1
        problem = nil
        note = ""
        check = nil
        trouble = nil
        starting = false
    }
}

// MARK: - Paul's side (Treasurr)

/// Settings → Family in Treasurr: who has a Jellyfin account, who has the
/// app, and invites (gateway D22).
@MainActor
@Observable
public final class FamilyPeopleModel {
    public private(set) var people: [FamilyPersonInfo] = []
    public private(set) var error: APIError?
    public private(set) var loaded = false
    /// The gateway is older than the family app.
    public private(set) var unavailable = false
    public private(set) var inviting: String?
    /// The invite just made, for the QR code and the share sheet.
    public var invite: FamilyInviteLink?
    public private(set) var outcome: WriteOutcome?

    /// Making the preview's sign-in, for that person's row.
    public private(set) var previewing: String?

    private let cache: ResponseCache
    private let makeJoinClient: @Sendable (URL) -> APIClient
    private var restored = false
    private var refreshRun = 0

    static let cacheKey = "family-people"

    /// `makeJoinClient` builds the token-less client that joins (tests swap it).
    public init(
        cache: ResponseCache = .shared,
        makeJoinClient: @escaping @Sendable (URL) -> APIClient = { APIClient(baseURL: $0, token: nil) }
    ) {
        self.cache = cache
        self.makeJoinClient = makeJoinClient
    }

    public func restore() {
        guard !restored else { return }
        restored = true
        if let list = cache.decoded(FamilyPeople.self, Self.cacheKey) {
            people = list.people
        }
    }

    /// People who can be invited (allowed in from outside), then the others.
    public var invitable: [FamilyPersonInfo] { people.filter(\.remote) }
    public var homeOnly: [FamilyPersonInfo] { people.filter { !$0.remote } }
    /// People with the app who still can't ask for things (no Seerr account).
    public var needSeerr: [FamilyPersonInfo] { people.filter { $0.devices > 0 && !$0.seerr } }

    public func refresh(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        do {
            let (list, data) = try await client.familyPeople()
            guard run == refreshRun else { return }
            cache.write(Self.cacheKey, data)
            people = list.people
            unavailable = false
            error = context.report(nil)
        } catch {
            guard run == refreshRun else { return }
            if case .server(404, _, _) = APIError.from(error) {
                unavailable = true
                self.error = nil
            } else if let apiError = context.report(error) {
                self.error = apiError
            }
        }
        loaded = true
    }

    /// Makes a one-time invite for a person (Face ID first).
    public func invite(_ person: FamilyPersonInfo, hours: Int? = nil, _ context: any GatewayContext) async {
        guard let client = context.client, inviting == nil else { return }
        guard await context.confirmWrite("Invite \(shortName(person.name)) to Paul's TV") else { return }
        inviting = person.id
        defer { inviting = nil }
        do {
            invite = try await client.createFamilyInvite(personId: person.id, hours: hours)
            context.noteSuccess()
        } catch {
            guard let apiError = APIError.from(error) else { return }
            context.note(apiError)
            outcome = WriteOutcome(message: apiError.localizedDescription, succeeded: false)
        }
    }
}

extension FamilyPeopleModel {
    /// Signs this phone into Paul's TV as `person`, for Treasurr's preview:
    /// Face ID, a one-hour invite, then joining with it as "Treasurr preview"
    /// (a family device like any other, revoked by signing out).
    public func previewAccount(as person: FamilyPersonInfo, _ context: any GatewayContext) async -> FamilyAccount? {
        guard let client = context.client, previewing == nil else { return nil }
        guard await context.confirmWrite("Preview Paul's TV as \(shortName(person.name))") else { return nil }
        previewing = person.id
        defer { previewing = nil }
        do {
            let invite = try await client.createFamilyInvite(personId: person.id, hours: 1)
            let joined = try await makeJoinClient(client.baseURL).familyJoin(code: invite.code, deviceName: "Treasurr preview")
            context.noteSuccess()
            return FamilyAccount(baseURL: client.baseURL, joined)
        } catch {
            guard let apiError = APIError.from(error) else { return nil }
            context.note(apiError)
            outcome = WriteOutcome(message: apiError.localizedDescription, succeeded: false)
            return nil
        }
    }
}

/// Settings → Live TV helper in Treasurr: every check, newest first.
@MainActor
@Observable
public final class HelperReportsModel {
    public private(set) var reports: [HelperReport] = []
    public private(set) var error: APIError?
    public private(set) var loaded = false
    public private(set) var unavailable = false

    private let cache: ResponseCache
    private var restored = false
    private var refreshRun = 0

    static let cacheKey = "helper-reports"

    public init(cache: ResponseCache = .shared) {
        self.cache = cache
    }

    public func restore() {
        guard !restored else { return }
        restored = true
        if let list = cache.decoded(HelperReportList.self, Self.cacheKey) {
            reports = list.reports
        }
    }

    public func refresh(_ context: any GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        do {
            let (list, data) = try await client.helperReports()
            guard run == refreshRun else { return }
            cache.write(Self.cacheKey, data)
            reports = list.reports
            unavailable = false
            error = context.report(nil)
        } catch {
            guard run == refreshRun else { return }
            if case .server(404, _, _) = APIError.from(error) {
                unavailable = true
                self.error = nil
            } else if let apiError = context.report(error) {
                self.error = apiError
            }
        }
        loaded = true
    }

    public func report(id: String) -> HelperReport? {
        reports.first { $0.id == id }
    }
}
