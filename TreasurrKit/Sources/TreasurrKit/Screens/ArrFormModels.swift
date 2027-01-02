import Foundation
import Observation

/// Adding a movie or a show: search TMDB or TVDB through the Arr, choose, add.
@MainActor
@Observable
public final class AddTitleModel {
    public enum Order: String, CaseIterable, Identifiable, Sendable {
        case relevance, year, rating, popularity

        public var id: Self { self }
        public var label: String {
            switch self {
            case .relevance: "Best match"
            case .year: "Newest"
            case .rating: "Rating"
            case .popularity: "Popularity"
            }
        }
    }

    public let app: ArrApp
    public var order = Order.relevance
    public private(set) var results: [ArrLookup] = []
    /// What `results` are for; nil before the first search.
    public private(set) var searched: String?
    public private(set) var searching = false
    public private(set) var error: APIError?
    /// Why the choices for the form didn't load.
    public private(set) var optionsError: APIError?
    public private(set) var outcome: WriteOutcome?
    public private(set) var adding = false
    public private(set) var options: ArrOptions?
    public var choices: ArrAdd

    private let settings: UserDefaults?
    private var run = 0

    public init(_ app: ArrApp, settings: UserDefaults? = .standard) {
        self.app = app
        self.settings = settings
        choices = settings?.data(forKey: Self.key(app)).flatMap { try? JSONDecoder().decode(ArrAdd.self, from: $0) }
            ?? ArrAdd(app)
    }

    static func key(_ app: ArrApp) -> String { "add-\(app.rawValue)" }

    public var sorted: [ArrLookup] {
        let app = app
        func score(_ item: ArrLookup) -> Double {
            switch order {
            case .relevance: 0
            case .year: Double(item.year ?? 0)
            case .rating: (app == .radarr ? item.ratings?.movieScore : item.ratings?.showScore) ?? 0
            case .popularity: item.popularity ?? Double(item.ratings?.votes ?? item.ratings?.tmdb?.votes ?? 0)
            }
        }
        guard order != .relevance else { return results }
        return results.sorted { score($0) > score($1) }
    }

    public func search(_ text: String, _ context: GatewayContext) async {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        run += 1
        let run = run
        guard term.count > 1 else {
            results = []
            searched = nil
            searching = false
            error = nil
            return
        }
        guard let client = context.client else { return }
        searching = true
        defer { if run == self.run { searching = false } }
        do {
            let found = try await client.arrLookup(app, term)
            guard run == self.run else { return }
            var seen: Set<String> = []
            results = found.filter { $0.addId(app) != nil && seen.insert($0.id).inserted }
            searched = term
            error = context.report(nil)
        } catch {
            guard run == self.run else { return }
            if let apiError = context.report(error) { self.error = apiError }
        }
    }

    public func loadOptions(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        do {
            let fresh = try await client.arrOptions(app)
            choices.settle(fresh)
            options = fresh
            optionsError = context.report(nil)
        } catch {
            if let apiError = context.report(error) { optionsError = apiError }
        }
    }

    /// Adds it with the current choices. Returns its id in the Arr.
    public func add(_ item: ArrLookup, _ context: GatewayContext) async -> Int? {
        guard let id = item.addId(app), !adding else { return nil }
        adding = true
        defer { adding = false }
        var filled = choices
        filled.id = id
        let body = filled
        let app = app
        let added = Box()
        let result = await context.write("Add \(shortName(item.title))", done: "Added \(shortName(item.title))") { client in
            let id = try await client.arrAdd(app, body)
            await added.set(id)
        }
        guard let result else { return nil }
        outcome = result
        guard result.succeeded else { return nil }
        settings?.set(try? JSONEncoder().encode(choices), forKey: Self.key(app))
        return await added.value
    }

    private actor Box {
        var value: Int?
        func set(_ id: Int) { value = id }
    }
}

/// Editing a movie or a show that's already there. Only what changed is sent.
@MainActor
@Observable
public final class EditTitleModel {
    public let app: ArrApp
    public let id: Int
    public let title: String
    public private(set) var options: ArrOptions?
    public private(set) var error: APIError?
    public private(set) var outcome: WriteOutcome?
    public private(set) var saving = false

    public var monitored: Bool
    public var profileId: Int
    /// 0 until the folders are known, or when the title is in none of them.
    public var folderId = 0
    public var tags: Set<Int>
    public var availability: ArrAvailability
    public var seriesType: ArrSeriesType
    public var seasonFolder: Bool
    public var monitorNew: Bool

    private let before: Values
    private let path: String?
    private var folderBefore = 0

    private struct Values: Equatable {
        var monitored: Bool
        var profileId: Int
        var tags: Set<Int>
        var availability: ArrAvailability
        var seriesType: ArrSeriesType
        var seasonFolder: Bool
        var monitorNew: Bool
    }

    public convenience init(_ movie: ArrMovie) {
        self.init(
            .radarr, movie.id, movie.title, path: movie.rootFolderPath,
            Values(
                monitored: movie.isMonitored, profileId: movie.qualityProfileId ?? 0, tags: Set(movie.tags),
                availability: movie.minimumAvailability.flatMap(ArrAvailability.init) ?? .released,
                seriesType: .standard, seasonFolder: true, monitorNew: true))
    }

    public convenience init(_ show: ArrSeries) {
        self.init(
            .sonarr, show.id, show.title, path: show.rootFolderPath,
            Values(
                monitored: show.isMonitored, profileId: show.qualityProfileId ?? 0, tags: Set(show.tags),
                availability: .released, seriesType: show.seriesType.flatMap(ArrSeriesType.init) ?? .standard,
                seasonFolder: show.seasonFolder ?? true, monitorNew: show.monitorNewItems != "none"))
    }

    private init(_ app: ArrApp, _ id: Int, _ title: String, path: String?, _ values: Values) {
        self.app = app
        self.id = id
        self.title = title
        self.path = path
        before = values
        monitored = values.monitored
        profileId = values.profileId
        tags = values.tags
        availability = values.availability
        seriesType = values.seriesType
        seasonFolder = values.seasonFolder
        monitorNew = values.monitorNew
    }

    public func load(_ context: GatewayContext) async {
        guard let client = context.client else { return }
        do {
            let fresh = try await client.arrOptions(app)
            if options == nil {
                folderBefore = fresh.folder(at: path)?.id ?? 0
                folderId = folderBefore
            }
            options = fresh
            error = context.report(nil)
        } catch {
            if let apiError = context.report(error) { self.error = apiError }
        }
    }

    public var change: ArrEdit {
        var edit = ArrEdit(id: id)
        if monitored != before.monitored { edit.monitored = monitored }
        if profileId != before.profileId { edit.profileId = profileId }
        if folderId != folderBefore, folderId != 0 { edit.folderId = folderId }
        if tags != before.tags { edit.tags = tags.sorted() }
        switch app {
        case .radarr:
            if availability != before.availability { edit.availability = availability }
        case .sonarr:
            if seriesType != before.seriesType { edit.seriesType = seriesType }
            if seasonFolder != before.seasonFolder { edit.seasonFolder = seasonFolder }
            if monitorNew != before.monitorNew { edit.monitorNewItems = monitorNew ? "all" : "none" }
        }
        return edit
    }

    public var hasChanges: Bool { !change.isEmpty }
    public var movesFiles: Bool { change.folderId != nil }

    /// True when it was saved.
    public func save(_ context: GatewayContext) async -> Bool {
        let edit = change
        guard !edit.isEmpty, !saving else { return false }
        saving = true
        defer { saving = false }
        let app = app
        let name = shortName(title)
        let result = await context.write(
            movesFiles ? "Change \(name) and move its files" : "Change \(name)", done: "Saved \(name)"
        ) { client in
            try await client.arrEdit(app, edit)
        }
        guard let result else { return false }
        outcome = result
        return result.succeeded
    }
}

/// Putting a download in its place by hand, when the Arr couldn't tell.
@MainActor
@Observable
public final class ImportModel {
    public let item: DownloadItem
    public private(set) var files: [ArrImportFile] = []
    public var chosen: Set<Int> = []
    public private(set) var loaded = false
    public private(set) var working = false
    public private(set) var error: APIError?
    public private(set) var outcome: WriteOutcome?

    public init(_ item: DownloadItem) {
        self.item = item
    }

    public func load(_ context: GatewayContext) async {
        guard let client = context.client, let downloadId = item.record.downloadId else { return }
        do {
            files = try await client.arrImportFiles(item.app, downloadId: downloadId)
            // Ready and harmless ones come ticked; replacing a file is a choice.
            chosen = Set(files.filter { $0.ready && !$0.replaces && $0.rejections.isEmpty }.map(\.id))
            loaded = true
            error = context.report(nil)
        } catch {
            if let apiError = context.report(error) { self.error = apiError }
        }
    }

    public var replacing: Int { files.filter { chosen.contains($0.id) && $0.replaces }.count }

    /// True when it was handed to the Arr.
    public func importChosen(_ context: GatewayContext) async -> Bool {
        guard let downloadId = item.record.downloadId, !chosen.isEmpty, !working else { return false }
        working = true
        defer { working = false }
        let ids = files.map(\.id).filter(chosen.contains)
        let app = item.app
        let replace = replacing > 0
        let name = shortName(item.title)
        let result = await context.write(
            replace ? "Import \(name), replacing a file" : "Import \(name)", done: "Importing \(name)"
        ) { client in
            try await client.arrImport(app, downloadId: downloadId, files: ids, replace: replace)
        }
        guard let result else { return false }
        outcome = result
        return result.succeeded
    }
}
