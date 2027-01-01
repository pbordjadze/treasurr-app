import Foundation
import Observation
import TreasurrKit

/// The home screen's data: the last dashboard on disk first, then fresh from the
/// gateway every 30 seconds while the screen is open.
@MainActor
@Observable
final class HomeModel {
    private(set) var dashboard: Dashboard?
    private(set) var error: APIError?
    private(set) var updatedAt: Date?

    static let refreshInterval: Duration = .seconds(30)
    private static let cacheKey = "dashboard"

    init() {
        if let data = ResponseCache.shared.read(Self.cacheKey) {
            dashboard = try? APIClient.decode(Dashboard.self, from: data)
        }
    }

    func refresh(_ app: AppModel) async {
        guard let client = app.client else { return }
        do {
            let (fresh, data) = try await client.dashboard()
            dashboard = fresh
            error = nil
            updatedAt = .now
            ResponseCache.shared.write(Self.cacheKey, data)
            app.noteSuccess()
        } catch is CancellationError {
            return
        } catch let apiError as APIError {
            error = apiError
            app.note(apiError)
        } catch {
            self.error = .transport(error.localizedDescription)
        }
    }
}
