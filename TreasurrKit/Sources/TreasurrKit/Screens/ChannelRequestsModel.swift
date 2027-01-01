import Foundation
import Observation

/// Requests → Live TV: family members' channel requests (gateway D21). Paul
/// approves, declines or marks one added, with an optional reply the requester
/// sees; the channel goes in on the Live TV tab, and Apply marks a request
/// picked from the provider's list added (D24). The last list shows first.
@MainActor
@Observable
public final class ChannelRequestsModel {
    public private(set) var requests: [ChannelRequest] = []
    /// For the tab badge.
    public private(set) var pendingCount = 0
    public private(set) var error: APIError?
    public private(set) var loaded = false
    /// The gateway is older than channel requests; the section stays hidden.
    public private(set) var unavailable = false
    public private(set) var outcome: WriteOutcome?
    /// Requests being answered.
    public private(set) var working: Set<String> = []

    /// Looking up a hand-typed channel in the provider's list.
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

    static let cacheKey = "channel-requests"

    /// Cheap; the cache is read in `restore()`.
    public init(cache: ResponseCache = .shared) {
        self.cache = cache
    }

    /// Shows the last list from disk, once.
    public func restore() {
        guard !restored else { return }
        restored = true
        if let list = cache.decoded(ChannelRequestList.self, Self.cacheKey) {
            show(list)
        }
    }

    /// Still to do: waiting for an answer first, longest-waiting first, then
    /// the ones being set up.
    public var open: [ChannelRequest] {
        requests.filter(\.status.isOpen).sorted { a, b in
            if (a.status == .pending) != (b.status == .pending) { return a.status == .pending }
            return a.created < b.created
        }
    }

    /// Added, declined and withdrawn, most recently changed first.
    public var closed: [ChannelRequest] {
        requests.filter { !$0.status.isOpen }.sorted { $0.updated > $1.updated }
    }

    public func request(id: String) -> ChannelRequest? {
        requests.first { $0.id == id }
    }

    public func refresh(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        restore()
        refreshRun += 1
        let run = refreshRun
        do {
            let (list, data) = try await client.channelRequests()
            guard run == refreshRun else { return }
            cache.write(Self.cacheKey, data)
            show(list)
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

    /// Approves, declines or marks a request added, with an optional reply
    /// (trimmed, at most `ChannelRequest.maxReply`). Face ID first.
    public func decide(
        _ request: ChannelRequest, _ status: ChannelRequest.Status, reply: String, _ context: GatewayContext
    ) async {
        guard let wording = Self.wording(status, shortName(request.channel)) else { return }
        let id = request.id
        let text = String(reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(ChannelRequest.maxReply))
        working.insert(id)
        defer { working.remove(id) }
        let result = await context.write(wording.reason, done: wording.done) { client in
            try await client.decideChannelRequest(id: id, status, reply: text.isEmpty ? nil : text)
        }
        guard let result else { return }
        outcome = result
        if result.succeeded {
            await refresh(context)
        }
    }

    static func wording(_ status: ChannelRequest.Status, _ name: String) -> (reason: String, done: String)? {
        switch status {
        case .approved: ("Approve \(name)", "Approved \(name)")
        case .added: ("Mark \(name) as added", "Marked \(name) as added")
        case .declined: ("Decline \(name)", "Declined \(name)")
        case .pending, .withdrawn, .unknown: nil
        }
    }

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

    private func show(_ list: ChannelRequestList) {
        requests = list.requests
        pendingCount = list.pending
    }
}

extension ChannelRequest.Status {
    /// For the same badge request rows use: "Waiting for an answer", "Being set up".
    public var state: MediaState {
        switch self {
        case .pending: MediaState("Waiting for an answer", .waiting)
        case .approved: MediaState("Being set up", .working)
        case .added: MediaState("Added", .ready)
        case .declined: MediaState("Declined", .problem)
        case .withdrawn: MediaState("Withdrawn", .quiet)
        case .unknown: MediaState("Unknown", .quiet)
        }
    }
}
