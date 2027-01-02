import AppIntents
import CoreSpotlight
import SwiftUI
import TreasurrKit
import UniformTypeIdentifiers

/// Where Siri, Shortcuts or Spotlight asked to go. It waits here until the app
/// is unlocked and the Library tab takes it.
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()

    var request: LibraryRequest?

    private init() {}

    /// A title tapped in Spotlight.
    func open(_ activity: NSUserActivity) {
        guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
        let parts = id.split(separator: "-")
        guard parts.count == 2, let app = ArrApp(rawValue: String(parts[0])), let number = Int(parts[1]) else { return }
        request = .open(LibraryRoute(app, id: number, title: activity.title ?? ""))
    }
}

enum LibraryRequest: Equatable {
    case section(LibrarySection)
    case open(LibraryRoute)
    case add(ArrApp, query: String)
}

/// A movie's or a show's own page.
struct LibraryRoute: Hashable {
    let app: ArrApp
    let id: Int
    let title: String

    init(_ app: ArrApp, id: Int, title: String) {
        self.app = app
        self.id = id
        self.title = title
    }
}

enum LibrarySection: String, CaseIterable, Identifiable, AppEnum {
    case movies, shows, calendar

    var id: Self { self }

    var label: String {
        switch self {
        case .movies: "Movies"
        case .shows: "Shows"
        case .calendar: "Calendar"
        }
    }

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Library"
    static let caseDisplayRepresentations: [LibrarySection: DisplayRepresentation] = [
        .movies: "Movies", .shows: "Shows", .calendar: "Calendar",
    ]
}

enum TitleKind: String, AppEnum {
    case movie, show

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Kind"
    static let caseDisplayRepresentations: [TitleKind: DisplayRepresentation] = [.movie: "Movie", .show: "Show"]
}

struct OpenLibraryIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Library"
    static let description = IntentDescription("Opens movies, shows or the release calendar.")
    static let openAppWhenRun = true

    @Parameter(title: "Section", default: .movies)
    var section: LibrarySection

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.request = .section(section)
        return .result()
    }
}

struct AddTitleIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a Movie or Show"
    static let description = IntentDescription("Searches for a title to add to the library.")
    static let openAppWhenRun = true

    @Parameter(title: "Kind", default: .movie)
    var kind: TitleKind

    @Parameter(title: "Title", requestValueDialog: "What should I look for?")
    var name: String

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRouter.shared.request = .add(kind == .movie ? .radarr : .sonarr, query: name)
        return .result()
    }
}

struct TreasurrShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenLibraryIntent(),
            phrases: ["Open \(\.$section) in \(.applicationName)", "Open my \(.applicationName) library"],
            shortTitle: "Open library", systemImageName: "books.vertical")
        AppShortcut(
            intent: AddTitleIntent(),
            phrases: ["Add a \(\.$kind) in \(.applicationName)", "Add something to \(.applicationName)"],
            shortTitle: "Add a title", systemImageName: "plus")
    }
}

/// The library in the phone's own search, only when Settings says so: results
/// show even while Treasurr is locked.
enum LibrarySpotlight {
    static let key = "spotlightLibrary"
    private static let domain = "library"

    static func update<Title: LibraryTitle>(_ titles: [Title]) {
        guard UserDefaults.standard.bool(forKey: key), CSSearchableIndex.isIndexingAvailable() else { return }
        let app = Title.app.rawValue
        let items = titles.map { title in
            let about = CSSearchableItemAttributeSet(contentType: .content)
            about.title = title.title
            about.contentDescription = title.gridState?.label
            return CSSearchableItem(uniqueIdentifier: "\(app)-\(title.id)", domainIdentifier: "\(domain).\(app)", attributeSet: about)
        }
        // Everything out first, so deleted titles go too; the index does these in order.
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: ["\(domain).\(app)"], completionHandler: nil)
        index.indexSearchableItems(items, completionHandler: nil)
    }

    /// Switched on: index what the last visits left, without opening the tab.
    static func updateFromCache() {
        let cache = ResponseCache.shared
        if let movies = cache.decoded([ArrMovie].self, "radarr-library") { update(movies) }
        if let shows = cache.decoded([ArrSeries].self, "sonarr-library") { update(shows) }
    }

    static func clear() {
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domain], completionHandler: nil)
    }
}

/// Settings → Appearance.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "appearance"

    var id: Self { self }
    var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
