import Foundation
import Observation

/// The Live TV tab (gateway D24): Paul's channel lineup. What Jellyfin has,
/// the rules in `selection.txt` that make it, rules that pick nothing since
/// the provider renamed a channel, adding and removing channels, Apply, and
/// a short preview of any channel. Edits go behind Face ID; nothing reaches
/// Jellyfin until Apply. The last lineup shows first.
@MainActor
@Observable
public final class LiveTVModel {
    public private(set) var lineup: Lineup?
    public private(set) var error: APIError?
    public private(set) var loaded = false
    /// The gateway is older than the lineup editor.
    public private(set) var unavailable = false
    public private(set) var outcome: WriteOutcome?
    /// Rules being changed, by id, and "apply".
    public private(set) var working: Set<String> = []
    /// The newest apply state: from the lineup, or from following one.
    public private(set) var applyState: ApplyState?

    /// Finding a channel to add or to replace a rule with.
    public var query = ""
    public private(set) var results: [ChannelEntry] = []
    /// The search the results belong to.
    public private(set) var resultsFor = ""
    public private(set) var searching = false
    public private(set) var searchError: APIError?

    private let cache: ResponseCache
    private var restored = false
    private var refreshRun = 0
    private var searchRun = 0
    /// One loop follows a running apply, whoever started it.
    private var following = false
    /// Seconds between apply checks (tests make it short).
    private let pollEvery: Duration

    static let cacheKey = "livetv-lineup"

    /// Cheap; the cache is read in `restore()`.
    public init(cache: ResponseCache = .shared, pollEvery: Duration = .seconds(2)) {
        self.cache = cache
        self.pollEvery = pollEvery
    }

    /// Shows the last lineup from disk, once.
    public func restore() {
        guard !restored else { return }
        restored = true
        if let saved = cache.decoded(Lineup.self, Self.cacheKey) {
            show(saved)
        }
    }

    // MARK: What's shown

    /// A section of `selection.txt`, with its rules in file order.
    public struct RuleSection: Identifiable, Sendable, Hashable {
        /// "" for rules above the first header.
        public let name: String
        public let rules: [LineupRule]
        public var id: String { name }
    }

    /// Rules that pick nothing: shown first, to fix.
    public var broken: [LineupRule] {
        lineup?.rules.filter(\.isBroken) ?? []
    }

    /// The working rules by section, in file order.
    public var sections: [RuleSection] {
        guard let lineup else { return [] }
        var order: [String] = []
        var bySection: [String: [LineupRule]] = [:]
        for rule in lineup.rules where !rule.isBroken {
            let name = rule.section ?? ""
            if bySection[name] == nil { order.append(name) }
            bySection[name, default: []].append(rule)
        }
        return order.map { RuleSection(name: $0, rules: bySection[$0] ?? []) }
    }

    public var pending: LineupPending { lineup?.pending ?? .none }

    /// Sections a new channel can go in: the file's, plus the app's own.
    public var sectionNames: [String] {
        let names = lineup?.sections ?? []
        return names.contains(addedInTreasurrSection) ? names : names + [addedInTreasurrSection]
    }

    /// What Jellyfin has now.
    public func onJellyfin(_ streamId: String) -> Bool {
        lineup?.channels.contains { $0.streamId == streamId } ?? false
    }

    /// A rule picks it (it's on Jellyfin, or will be after Apply).
    public func inLineup(_ streamId: String) -> Bool {
        guard let lineup else { return false }
        return lineup.rules.contains { rule in rule.matches.contains { $0.streamId == streamId } }
    }

    public func rule(id: String) -> LineupRule? {
        lineup?.rules.first { $0.id == id }
    }

    public var canApply: Bool { applyState?.enabled != false }
    public var canPreview: Bool { lineup?.preview.enabled == true }
    public var applyRunning: Bool { applyState?.isRunning == true }

    // MARK: Loading

    public func refresh(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        do {
            let (lineup, data) = try await client.liveTVLineup()
            guard run == refreshRun else { return }
            cache.write(Self.cacheKey, data)
            show(lineup)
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

    private func show(_ lineup: Lineup) {
        self.lineup = lineup
        // While following an apply, its own checks are newer.
        if !(applyState?.isRunning == true && working.contains(Self.applyKey)) {
            applyState = lineup.apply
        }
    }

    // MARK: Edits

    /// Adds a provider channel (its exact name) to a section. The new rule
    /// when it worked, so the sheet can close.
    @discardableResult
    public func add(
        streamId: String, name: String, guide: String, section: String?, _ context: GatewayContext
    ) async -> LineupRule? {
        guard let epg = checkedGuide(guide) else { return nil }
        let label = shortName(name)
        return await perform(
            "Add \(label) to Live TV", done: "Added \(label). Apply to put it on Jellyfin.", key: streamId, context
        ) { client in
            try await client.addLineupRule(streamId: streamId, epg: epg, section: section)
        }
    }

    /// Points a rule at another provider channel, keeping its place and guide
    /// id. The rule as it is now (with a new id), when it worked.
    @discardableResult
    public func replace(_ rule: LineupRule, with entry: ChannelEntry, _ context: GatewayContext) async -> LineupRule? {
        let id = rule.id
        let label = shortName(entry.name)
        return await perform(
            "Change \(shortName(rule.title)) to \(label)", done: "Now \(label). Apply to put it on Jellyfin.", key: id, context
        ) { client in
            try await client.updateLineupRule(id: id, streamId: entry.id)
        }
    }

    /// Sets a rule's guide id (an empty one removes it). The rule as it is
    /// now (with a new id), when it worked.
    @discardableResult
    public func setGuide(_ rule: LineupRule, _ guide: String, _ context: GatewayContext) async -> LineupRule? {
        guard let epg = checkedGuide(guide) else { return nil }
        guard epg != (rule.epg ?? "") else { return rule }
        let id = rule.id
        let label = shortName(rule.title)
        return await perform(
            "Change the guide for \(label)", done: "Guide changed. Apply to put it on Jellyfin.", key: id, context
        ) { client in
            try await client.updateLineupRule(id: id, epg: epg)
        }
    }

    /// Removes a rule's line from `selection.txt`. True when it's gone.
    @discardableResult
    public func remove(_ rule: LineupRule, _ context: GatewayContext) async -> Bool {
        let id = rule.id
        let label = shortName(rule.title)
        return await perform(
            "Remove \(label) from Live TV", done: "Removed \(label). Apply to take it off Jellyfin.", key: id, context
        ) { client in
            try await client.removeLineupRule(id: id)
        } != nil
    }

    // MARK: Backups

    /// The most backups a channel can have (the gateway's limit).
    public static let maxBackups = 5

    /// Replaces a channel's backups, in order. The rule as it is now.
    @discardableResult
    public func setBackups(_ rule: LineupRule, _ backups: [BackupInput], _ context: GatewayContext) async -> LineupRule? {
        let id = rule.id
        let label = shortName(rule.title)
        let done = rule.isBroken || rule.backup != nil
            ? "Backups saved. Apply to put the change on Jellyfin."
            : "Backups saved. They stand in if the provider drops \(label)."
        return await perform("Change the backups for \(label)", done: done, key: id, context) { client in
            try await client.setLineupBackups(id: id, backups)
        }
    }

    /// Adds a provider channel as the last backup.
    @discardableResult
    public func addBackup(_ rule: LineupRule, _ entry: ChannelEntry, _ context: GatewayContext) async -> LineupRule? {
        await setBackups(rule, rule.backupInputs + [.channel(streamId: entry.id, epg: nil)], context)
    }

    @discardableResult
    public func removeBackups(_ rule: LineupRule, at offsets: IndexSet, _ context: GatewayContext) async -> LineupRule? {
        let inputs = rule.backupInputs.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        return await setBackups(rule, inputs, context)
    }

    @discardableResult
    public func moveBackups(_ rule: LineupRule, from offsets: IndexSet, to destination: Int, _ context: GatewayContext) async -> LineupRule? {
        let inputs = Self.moved(rule.backupInputs, from: offsets, to: destination)
        guard inputs != rule.backupInputs else { return rule }
        return await setBackups(rule, inputs, context)
    }

    /// SwiftUI's `move(fromOffsets:toOffset:)`, which TreasurrKit can't import.
    static func moved<T>(_ items: [T], from offsets: IndexSet, to destination: Int) -> [T] {
        let moving = offsets.filter { items.indices.contains($0) }.map { items[$0] }
        var rest = items.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        let at = destination - offsets.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: min(max(at, 0), rest.count))
        return rest
    }

    private func checkedGuide(_ text: String) -> String? {
        guard let epg = GuideID.normalized(text) else {
            outcome = WriteOutcome(message: "A guide id is a number like 465073, or gb:9265 with a feed.", succeeded: false)
            return nil
        }
        return epg
    }

    /// Face ID, the write, then a fresh lineup. Like `GatewayContext.write`,
    /// but the gateway's own words when something's refused: its Live TV
    /// messages say what to do.
    private func perform<T: Sendable>(
        _ reason: String, done: String, key: String, _ context: GatewayContext,
        _ call: @Sendable (APIClient) async throws -> T
    ) async -> T? {
        guard let client = context.client else { return nil }
        guard await context.confirmWrite(reason) else { return nil }
        working.insert(key)
        defer { working.remove(key) }
        let result: T
        do {
            result = try await call(client)
            context.noteSuccess()
            outcome = WriteOutcome(message: done, succeeded: true)
        } catch {
            guard let apiError = APIError.from(error) else { return nil }
            context.note(apiError)
            outcome = WriteOutcome(message: Self.message(apiError), succeeded: false)
            // A rule edited on the server meanwhile has a new id: show the file as it is.
            if case .server(404, _, _) = apiError { await refresh(context) }
            return nil
        }
        await refresh(context)
        return result
    }

    /// The gateway's message as a sentence, when it sent one.
    static func message(_ error: APIError) -> String {
        if case .server(_, let code, let message) = error, code != "unauthorized", let first = message.first {
            let sentence = first.uppercased() + message.dropFirst()
            return sentence.hasSuffix(".") ? sentence : sentence + "."
        }
        return error.localizedDescription
    }

    // MARK: Apply

    static let applyKey = "apply"

    /// Rebuilds the playlist and has Jellyfin read it, then follows it.
    public func apply(_ context: GatewayContext) async {
        guard let client = context.client, !applyRunning else { return }
        guard await context.confirmWrite("Apply Live TV changes") else { return }
        working.insert(Self.applyKey)
        do {
            applyState = try await client.applyLineup()
            context.noteSuccess()
        } catch {
            working.remove(Self.applyKey)
            guard let apiError = APIError.from(error) else { return }
            context.note(apiError)
            outcome = WriteOutcome(message: Self.message(apiError), succeeded: false)
            return
        }
        await follow(context)
    }

    /// Checks on a running apply until it's over, then says how it went.
    /// Call it again when the screen comes back while one runs.
    public func follow(_ context: GatewayContext) async {
        guard !following else { return }
        guard let client = context.client, applyRunning else {
            working.remove(Self.applyKey)
            return
        }
        following = true
        defer { following = false }
        working.insert(Self.applyKey)
        while applyState?.isRunning == true {
            do {
                try await Task.sleep(for: pollEvery)
                applyState = try await client.applyState()
            } catch is CancellationError {
                return  // the screen went away; it stays "working" until followed again
            } catch {
                continue
            }
        }
        working.remove(Self.applyKey)
        if let state = applyState {
            outcome = WriteOutcome(message: state.stepText, succeeded: state.state == .done)
        }
        await refresh(context)
    }

    // MARK: Preview

    public enum PreviewOutcome: Sendable, Equatable {
        case playing(PreviewStart)
        /// Someone is watching Live TV: a preview would cut them off.
        case inUse
        case failed(String)
    }

    /// Starts a preview. Forcing it past someone watching asks Face ID first,
    /// since it cuts them off. Nil when there's nothing to say.
    public func startPreview(streamId: String, name: String, force: Bool, _ context: GatewayContext) async -> PreviewOutcome? {
        guard let client = context.client else { return nil }
        if force, !(await context.confirmWrite("Preview \(shortName(name)) and stop Live TV for whoever's watching")) {
            return nil
        }
        do {
            let start = try await client.startPreview(streamId: streamId, force: force)
            context.noteSuccess()
            return .playing(start)
        } catch {
            guard let apiError = APIError.from(error) else { return nil }
            if case .server(409, "in_use", _) = apiError { return .inUse }
            context.note(apiError)
            return .failed(Self.message(apiError))
        }
    }

    /// Stops the preview, best effort: it stops by itself when nobody fetches it.
    public func stopPreview(_ context: GatewayContext) async {
        try? await context.client?.stopPreview()
    }

    // MARK: Finding channels

    /// Searches the provider's list for `query`. Call it from a task that's
    /// restarted on every keystroke (after a short pause); stale answers are dropped.
    public func search(_ context: GatewayContext) async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            results = []
            resultsFor = ""
            searchError = nil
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
            let found = try await client.searchChannels(text)
            guard run == searchRun else { return }
            results = found
            resultsFor = text
            searchError = context.report(nil)
        } catch {
            guard run == searchRun, let apiError = context.report(error) else { return }
            searchError = apiError
        }
    }
}
