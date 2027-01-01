import Foundation
import Testing
@testable import TreasurrKit

/// A cached answer counts as loaded, so an empty list shows "Nothing…"
/// at launch instead of a spinner until the Arrs answer.
@Suite("Activity restore")
@MainActor
struct ActivityRestoreTests {
    private static func cache() -> (ResponseCache, URL) {
        let directory = FileManager.default.temporaryDirectory.appending(path: "treasurr-tests-\(UUID().uuidString)")
        return (ResponseCache(directory: directory), directory)
    }

    private static let emptyPage = Data(#"{"page": 1, "totalRecords": 0, "records": []}"#.utf8)

    @Test func downloadsFromDiskAreLoaded() {
        let (cache, directory) = Self.cache()
        defer { try? FileManager.default.removeItem(at: directory) }

        let none = DownloadsModel(cache: cache)
        none.restore()
        #expect(!none.loaded)

        // One queue on disk isn't the whole answer.
        cache.write(DownloadsModel.cacheKey(.radarr), Self.emptyPage)
        let half = DownloadsModel(cache: cache)
        half.restore()
        #expect(!half.loaded)

        cache.write(DownloadsModel.cacheKey(.sonarr), Self.emptyPage)
        let both = DownloadsModel(cache: cache)
        both.restore()
        #expect(both.loaded && both.items.isEmpty)
    }

    @Test func missingFromDiskIsLoaded() {
        let (cache, directory) = Self.cache()
        defer { try? FileManager.default.removeItem(at: directory) }

        cache.write(MissingModel.episodesKey, Self.emptyPage)
        let half = MissingModel(cache: cache)
        half.restore()
        #expect(!half.loaded)

        cache.write(MissingModel.moviesKey, Self.emptyPage)
        let both = MissingModel(cache: cache)
        both.restore()
        #expect(both.loaded && both.movies.isEmpty && both.episodes.isEmpty)
    }
}
