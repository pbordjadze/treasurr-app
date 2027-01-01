import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import TreasurrKit

/// Every request the fake gateway saw, in order.
actor Recorder {
    private(set) var requests: [URLRequest] = []

    func record(_ request: URLRequest) {
        requests.append(request)
    }

    var writes: [URLRequest] {
        requests.filter { $0.httpMethod != "GET" }
    }
}

/// A gateway that answers from fixtures. `route` maps a request (method, path
/// without the base URL, query) to a status and a fixture name or raw body.
struct FakeGateway: Sendable {
    indirect enum Reply: Sendable {
        case fixture(String)
        case body(Int, String)
        case empty(Int)
        /// The same reply, 300 ms later.
        case slow(Reply)
    }

    let recorder = Recorder()
    let route: @Sendable (_ method: String, _ path: String, _ query: [String: String]) -> Reply

    static let base = URL(string: "https://example.com/treasurr")!

    var client: APIClient { client(token: "tsr_test") }

    /// A client for the fake gateway at `base` (the same paths), e.g. one
    /// without a token for joining.
    func client(token: String?, base: URL = Self.base) -> APIClient {
        let recorder = recorder
        let route = route
        return APIClient(baseURL: base, token: token) { request in
            await recorder.record(request)
            let url = request.url!
            let path = String(url.path().dropFirst("/treasurr".count))
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
            var reply = route(request.httpMethod ?? "GET", path, query)
            if case .slow(let inner) = reply {
                try await Task.sleep(for: .milliseconds(300))
                reply = inner
            }
            let (status, data): (Int, Data) = switch reply {
            case .fixture(let name): (200, Fixtures.data(name))
            case .body(let status, let text): (status, Data(text.utf8))
            case .empty(let status): (status, Data())
            case .slow: (500, Data())  // slow(slow(…)) isn't used
            }
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (data, response)
        }
    }
}

/// Stands in for AppModel: records what screens report and answers Face ID.
@MainActor
final class FakeContext: GatewayContext {
    let client: APIClient?
    var allowWrites = true
    var prompts: [String] = []
    var errors: [any Error] = []
    var successes = 0

    init(_ gateway: FakeGateway?) {
        client = gateway?.client
    }

    func note(_ error: any Error) {
        errors.append(error)
    }

    func noteSuccess() {
        successes += 1
    }

    func confirmWrite(_ reason: String) async -> Bool {
        prompts.append(reason)
        return allowWrites
    }
}

/// Counts calls from inside a `@Sendable` route.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

extension URLRequest {
    var bodyText: String {
        httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// The path after the base URL, e.g. `/v1/qbit/api/v2/torrents/pause`.
    var gatewayPath: String {
        String((url?.path() ?? "").dropFirst("/treasurr".count))
    }
}
