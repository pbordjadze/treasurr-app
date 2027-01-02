import SwiftUI
import TreasurrKit

/// The Library tab: every movie and show, with what Radarr's and Sonarr's own
/// apps do, and a calendar of what comes out when.
struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("librarySection") private var section = LibrarySection.movies
    @State private var movies = LibraryModel<ArrMovie>()
    @State private var shows = LibraryModel<ArrSeries>()
    @State private var calendar = ArrCalendarModel()
    @State private var path: [LibraryRoute] = []
    @State private var adding: Adding?
    private let router = AppRouter.shared

    private struct Adding: Identifiable {
        let app: ArrApp
        let query: String
        var id: String { "\(app.rawValue) \(query)" }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch section {
                case .movies: LibraryGrid(model: movies)
                case .shows: LibraryGrid(model: shows)
                case .calendar: LibraryCalendar(model: calendar)
                }
            }
            .navigationTitle(section.label)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: LibraryRoute.self) { route in
                LibraryPage(route: route)
            }
            .noteButton(screen: "library")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Library", selection: $section) {
                        ForEach(LibrarySection.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                if section != .calendar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            adding = Adding(app: section == .movies ? .radarr : .sonarr, query: "")
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel(section == .movies ? "Add a movie" : "Add a show")
                    }
                }
            }
        }
        .sheet(item: $adding) { adding in
            AddTitleView(app: adding.app, query: adding.query) { route in
                self.adding = nil
                path.append(route)
                Task { await refresh(route.app) }
            }
        }
        // Back from a title that was edited or deleted.
        .onChange(of: path) { old, new in
            guard let left = old.last, new.count < old.count else { return }
            Task { await refresh(left.app) }
        }
        .onChange(of: router.request, initial: true) { _, request in
            guard let request else { return }
            router.request = nil
            switch request {
            case .section(let section):
                adding = nil
                path = []
                self.section = section
            case .open(let route):
                adding = nil
                section = route.app == .radarr ? .movies : .shows
                path = [route]
            case .add(let app, let query):
                section = app == .radarr ? .movies : .shows
                adding = Adding(app: app, query: query)
            }
        }
    }

    private func refresh(_ which: ArrApp) async {
        switch which {
        case .radarr: await movies.refresh(app)
        case .sonarr: await shows.refresh(app)
        }
    }
}

struct LibraryPage: View {
    let route: LibraryRoute

    var body: some View {
        switch route.app {
        case .radarr: ArrMovieView(id: route.id, title: route.title)
        case .sonarr: ArrSeriesView(id: route.id, title: route.title)
        }
    }
}

struct LibraryGrid<Title: LibraryTitle>: View {
    let model: LibraryModel<Title>

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .top)]

    init(model: LibraryModel<Title>) {
        self.model = model
    }

    private var noun: String { Title.app == .radarr ? "movies" : "shows" }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(spacing: 14) {
                if app.needsRepair {
                    RepairBanner()
                }
                if let error = model.error {
                    ErrorRow(error: error)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !model.visible.isEmpty {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(model.visible) { title in
                            NavigationLink(value: LibraryRoute(Title.app, id: title.id, title: title.title)) {
                                LibraryPoster(title: title)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                TitleLinks(links: title.links)
                            }
                        }
                    }
                    Text(model.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !model.loaded, model.error == nil {
                    ProgressView()
                        .padding(.top, 100)
                } else if model.loaded {
                    empty
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .searchable(text: $model.search, prompt: "Find in your \(noun)")
        .autocorrectionDisabled()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                LibraryMenu(model: model)
            }
        }
        .refreshable { await refresh() }
        .task(id: scenePhase) {
            model.restore()
            guard scenePhase == .active else { return }
            await refresh()
        }
    }

    private func refresh() async {
        await model.refresh(app)
        if model.error == nil { LibrarySpotlight.update(model.titles) }
    }

    @ViewBuilder
    private var empty: some View {
        if !model.search.isEmpty {
            ContentUnavailableView.search(text: model.search)
                .padding(.top, 40)
        } else if model.choices.isFiltered {
            ContentUnavailableView {
                Label("Nothing matches", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("No \(noun) match these filters.")
            } actions: {
                Button("Clear filters") { model.choices.clearFilters() }
            }
            .padding(.top, 40)
        } else {
            ContentUnavailableView("No \(noun) yet", systemImage: "books.vertical", description: Text("Add one with the plus."))
                .padding(.top, 40)
        }
    }
}

/// Order and filters.
private struct LibraryMenu<Title: LibraryTitle>: View {
    let model: LibraryModel<Title>

    init(model: LibraryModel<Title>) {
        self.model = model
    }

    var body: some View {
        @Bindable var model = model
        Menu {
            Picker(selection: $model.choices.filter) {
                ForEach(Title.Filter.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
            } label: {
                Label("Show", systemImage: "line.3.horizontal.decrease")
            }
            .pickerStyle(.menu)
            Picker(selection: $model.choices.order) {
                ForEach(Title.Order.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
            } label: {
                Label("Sort by", systemImage: "arrow.up.arrow.down")
            }
            .pickerStyle(.menu)
            Picker("Direction", selection: $model.choices.ascending) {
                Label("Ascending", systemImage: "arrow.up").tag(true)
                Label("Descending", systemImage: "arrow.down").tag(false)
            }
            if model.folders.count > 1 {
                Picker(selection: $model.choices.folder) {
                    Text("All folders").tag(String?.none)
                    ForEach(model.folders, id: \.self) { path in
                        Text(path.split(separator: "/").last.map(String.init) ?? path).tag(Optional(path))
                    }
                } label: {
                    Label("Folder", systemImage: "folder")
                }
                .pickerStyle(.menu)
            }
            if let options = model.options {
                if options.profiles.count > 1 {
                    Picker(selection: $model.choices.profile) {
                        Text("Any quality").tag(Int?.none)
                        ForEach(options.profiles) { Text($0.name).tag(Optional($0.id)) }
                    } label: {
                        Label("Quality profile", systemImage: "slider.horizontal.3")
                    }
                    .pickerStyle(.menu)
                }
                if !options.tags.isEmpty {
                    Picker(selection: $model.choices.tag) {
                        Text("Any tag").tag(Int?.none)
                        ForEach(options.tags) { Text($0.label).tag(Optional($0.id)) }
                    } label: {
                        Label("Tag", systemImage: "tag")
                    }
                    .pickerStyle(.menu)
                }
            }
            if model.choices.isFiltered {
                Button(role: .destructive) {
                    model.choices.clearFilters()
                } label: {
                    Label("Clear filters", systemImage: "xmark")
                }
            }
        } label: {
            Image(systemName: model.choices.isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel("Sort and filter")
    }
}

private struct LibraryPoster<Title: LibraryTitle>: View {
    let title: Title

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PosterImage(path: title.poster, symbol: Title.app == .radarr ? "film" : "tv")
                .aspectRatio(2 / 3, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if let state = title.gridState {
                        Image(systemName: StateBadge.symbol(state.tone))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StateBadge.color(state.tone))
                            .padding(5)
                            .background(.ultraThinMaterial, in: Circle())
                            .padding(5)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if !title.isMonitored {
                        Image(systemName: "bookmark.slash")
                            .font(.caption2.weight(.bold))
                            .padding(5)
                            .background(.ultraThinMaterial, in: Circle())
                            .padding(5)
                    }
                }
            Text(title.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [title.title, title.gridState?.label, title.isMonitored ? nil : "Not monitored"].compactMap { $0 }.joined(separator: ", "))
    }
}

/// "Open in IMDb" and the rest, for menus.
struct TitleLinks: View {
    let links: [TitleSite]

    var body: some View {
        ForEach(links) { link in
            Link(destination: link.url) {
                Label(
                    link.name == "Trailer" ? "Watch the trailer" : "Open in \(link.name)",
                    systemImage: link.name == "Trailer" ? "play.rectangle" : "arrow.up.right.square")
            }
        }
    }
}
