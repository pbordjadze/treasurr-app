import Foundation
import Testing
@testable import TreasurrKit

@Suite("Suggestions")
@MainActor
struct SuggestionsTests {
    /// Seerr as in the screen model tests, plus the gateway's suggestions.
    static func gateway(suggestions: FakeGateway.Reply, pending: String? = nil) -> FakeGateway {
        let seerr = ScreenModelTests.seerr()
        return FakeGateway { method, path, query in
            if path == "/v1/stats/suggestions" { return suggestions }
            if let pending, path == "/v1/seerr/api/v1/request", query["filter"] == "pending" {
                return .body(200, pending)
            }
            return seerr.route(method, path, query)
        }
    }

    @Test func suggestionsReplaceTrending() async {
        let fake = Self.gateway(suggestions: .fixture("stat-suggestions"))
        let context = FakeContext(fake)
        let model = RequestsModel(cache: .disabled)
        await model.refresh(context)
        #expect(model.loaded && model.error == nil && context.successes == 1)
        let groups = model.suggestionGroups
        #expect(groups.map(\.seed) == ["Heat", "Bleak House"])
        #expect(groups[0].results.map(\.displayTitle) == ["Margin Call", "Ronin"])
        #expect(groups[1].results.map(\.displayTitle) == ["Succession"])
        // Trending is only the fallback.
        #expect(model.trending.isEmpty)
        let paths = await fake.recorder.requests.map(\.gatewayPath)
        #expect(!paths.contains("/v1/seerr/api/v1/discover/trending"))
    }

    @Test func trendingWhenThereAreNoSuggestions() async {
        let context = FakeContext(Self.gateway(
            suggestions: .body(503, #"{"error": {"code": "upstream_down", "message": "Not collected yet."}}"#)))
        let model = RequestsModel(cache: .disabled)
        await model.refresh(context)
        #expect(model.suggestionGroups.isEmpty)
        #expect(model.trending.count == 3)
        #expect(model.error == nil && context.errors.isEmpty && context.successes == 1)
    }

    @Test func requestedTitlesDropOut() async {
        // Succession was just requested; the gateway's hourly list doesn't know yet.
        let pending = #"{"pageInfo": {"results": 1}, "results": [{"id": 61, "status": 1, "type": "tv", "media": {"tmdbId": 76331, "status": 2}}]}"#
        let context = FakeContext(Self.gateway(suggestions: .fixture("stat-suggestions"), pending: pending))
        let model = RequestsModel(cache: .disabled)
        await model.refresh(context)
        #expect(model.suggestionGroups.map(\.seed) == ["Heat"])
        #expect(model.suggestionGroups.flatMap(\.results).map(\.displayTitle) == ["Margin Call", "Ronin"])
    }

    @Test func extraReasonsShareTheLastRow() {
        let suggestions = Fixtures.load(Envelope<Suggestions>.self, "stat-suggestions").data.results
        let groups = SuggestionGroup.group(suggestions, rows: 1)
        #expect(groups.map(\.seed) == ["Heat", nil])
        #expect(groups[1].results.map(\.displayTitle) == ["Succession"])
        #expect(SuggestionGroup.group([]).isEmpty)
    }
}
