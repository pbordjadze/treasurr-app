import SwiftUI
import TreasurrKit

/// The app's tabs: the Library, and Live TV for people who have it in
/// Jellyfin. Opens on the last copy and refreshes quietly.
struct FamilyTabs: View {
    @Environment(FamilyAppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var home = FamilyHomeModel()
    @State private var library = FamilyLibraryModel()
    @State private var share = FamilyShareModel()
    @State private var suggest = FamilySuggestModel()
    @State private var channels = FamilyChannelsModel()
    @State private var help = FamilyHelpModel()
    @State private var watch = FamilyWatchModel()
    /// Recordings to watch from the start, on Live TV (A26).
    @State private var replay = ReplayModel(route: .family)
    @State private var play = FamilyPlayModel()
    @State private var unfinished = FamilyContinueModel()

    init() {}

    var body: some View {
        // Always a TabView, so the Library isn't rebuilt (losing its place)
        // when Live TV turns up; without Live TV the tab bar is hidden.
        TabView(selection: Binding {
            home.hasLiveTV ? app.tab : .library
        } set: { tab in
            // A notification can ask for Live TV before its tab is there.
            if home.hasLiveTV { app.tab = tab }
        }) {
            Tab("Library", systemImage: "square.grid.2x2.fill", value: FamilyAppModel.Tab.library) {
                FamilyLibraryView(home: home, library: library, share: share, suggest: suggest, unfinished: unfinished)
            }
            if home.hasLiveTV {
                Tab("Live TV", systemImage: "antenna.radiowaves.left.and.right", value: FamilyAppModel.Tab.liveTV) {
                    LiveTVTab(watch: watch, channels: channels, help: help, replay: replay)
                }
            }
        }
        .overlay(alignment: .top) {
            Celebration(ready: home.newlyReady) { ids in
                home.celebrated(ids)
            }
        }
        .modifier(PlaysVideos(play: play, unfinished: unfinished))
        .task(id: scenePhase) {
            // On its own: it can take a while, and nothing waits for it.
            suggest.restore()
            guard scenePhase == .active else { return }
            await suggest.refresh(app)
        }
        .task(id: scenePhase) {
            home.restore()
            library.restore()
            share.restore()
            channels.restore()
            replay.restore()
            watch.restore()
            guard scenePhase == .active else { return }
            async let titles: Void = library.refresh(app)
            async let shared: Void = share.refresh(app)
            await home.refresh(app)
            await titles
            await shared
            if home.hasLiveTV {
                await channels.refresh(app)
                await replay.refresh(app)
            }
            // While something's on its way, the row moves by itself.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                if home.hasMoving { await home.refresh(app) }
            }
        }
    }
}

/// Where the Library's stack can go.
private enum FamilyLibraryRoute: Hashable {
    case title(FamilyTitle)
    case requests
}

/// Everything in one list: what's here says Watch, the rest Request. Search
/// and the choices on top narrow it.
struct FamilyLibraryView: View {
    let home: FamilyHomeModel
    let library: FamilyLibraryModel
    let share: FamilyShareModel
    let suggest: FamilySuggestModel
    let unfinished: FamilyContinueModel

    @Environment(FamilyAppModel.self) private var app
    @Environment(FamilyPlayModel.self) private var play
    @State private var path: [FamilyLibraryRoute] = []
    @State private var filter = FamilyLibraryFilter()
    @State private var search = FamilySearchModel()
    @State private var settings = false
    @FocusState private var typing: Bool

    @ScaledMetric(relativeTo: .callout) private var scaledPoster: CGFloat = 102
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: min(scaledPoster, 160)), spacing: 12, alignment: .top)]
    }

    init(home: FamilyHomeModel, library: FamilyLibraryModel, share: FamilyShareModel, suggest: FamilySuggestModel,
         unfinished: FamilyContinueModel) {
        self.home = home
        self.library = library
        self.share = share
        self.suggest = suggest
        self.unfinished = unfinished
    }

    private var searching: Bool { !search.trimmedQuery.isEmpty }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let error = problem {
                        NoticeBanner(text: error.familyMessage, symbol: error.familySymbol)
                            .padding(.horizontal, 20)
                    }
                    if searching {
                        found
                    } else {
                        if filter.isAll { front }
                        everything
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 32)
                .readableWidth(900)
            }
            .scrollDismissesKeyboard(.immediately)
            .safeAreaInset(edge: .top, spacing: 0) { top }
            .background(NavyBackground())
            .toolbar(.hidden, for: .navigationBar)
            .modifier(LibraryTabBar(shown: home.hasLiveTV))
            .refreshable {
                async let titles: Void = library.refresh(app, startOver: true)
                async let shared: Void = share.refresh(app)
                async let places: Void = unfinished.refresh(app)
                Task { await suggest.refresh(app, now: true) } // not waited for
                await home.refresh(app)
                await titles
                await shared
                await places
            }
            .navigationDestination(for: FamilyLibraryRoute.self) { route in
                Group {
                    switch route {
                    case .title(let title):
                        TitlePage(title: title, home: home, share: share, suggest: suggest, onOpen: open, onAsked: asked)
                            // Another title is another page, also in the same place.
                            .id(title.id)
                    case .requests:
                        AllRequestsView(home: home) { path.append(.title($0.asTitle)) }
                    }
                }
                .modifier(LibraryTabBar(shown: home.hasLiveTV))
            }
        }
        .sheet(isPresented: $settings) {
            FamilySettingsView(home: home)
        }
        .overlay(alignment: .bottom) { NotForMeNote(suggest: suggest) }
        .task(id: search.query) {
            // Wait for a pause in typing.
            if searching { try? await Task.sleep(for: .milliseconds(450)) }
            guard !Task.isCancelled else { return }
            await search.search(app)
        }
        .onChange(of: app.titleToOpen, initial: true) { openTitle() }
        .onChange(of: filter) { _, new in
            Task { await library.show(new, app) }
        }
    }

    /// What to say on top. An empty list says what's wrong in its own place.
    private var problem: APIError? {
        if searching, let error = search.error { return error }
        return home.error ?? (library.titles.isEmpty ? nil : library.error)
    }

    /// A tapped notification is about a title: its page, at once. The page
    /// finds out the rest by itself, and keeps trying.
    private func openTitle() {
        guard let wanted = app.titleToOpen else { return }
        app.titleToOpen = nil
        settings = false
        path = [.title(FamilyTitle(wanted))]
    }

    private func open(_ title: FamilyTitle) {
        path.append(.title(title))
    }

    private func asked(_ request: FamilyRequest) {
        home.asked(request)
        library.asked(request)
        search.asked(request)
        suggest.asked(request)
        // Their limit has one less left.
        Task { await home.refresh(app) }
    }

    // MARK: The top: search, settings, choices

    private var top: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                field
                Button {
                    settings = true
                } label: {
                    Text(initial)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(Theme.blue, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("You and your settings")
            }
            .padding(.horizontal, 20)
            choices
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
        .readableWidth(900)
        .background(Theme.navy.opacity(0.94))
    }

    private var initial: String {
        app.account?.person.firstName.first.map { String($0).uppercased() } ?? "?"
    }

    private var field: some View {
        HStack(spacing: 10) {
            // The spinner takes the magnifying glass's place, so the clear
            // button stays put while it searches.
            Group {
                if search.searching {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "magnifyingglass")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: 24)
            TextField("Find a movie or show", text: $search.query, prompt: Text.familyPrompt("Find a movie or show"))
                .font(.body)
                .focused($typing)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !search.query.isEmpty {
                Button {
                    search.query = ""
                    typing = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 50)
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
    }

    private var choices: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", on: filter.isAll) { filter = FamilyLibraryFilter() }
                chip("Ready now", on: filter.readyOnly) { filter.readyOnly.toggle() }
                chip("Movies", on: filter.kind == .movie) { filter.kind = filter.kind == .movie ? nil : .movie }
                chip("Shows", on: filter.kind == .tv) { filter.kind = filter.kind == .tv ? nil : .tv }
                // Search doesn't know genres.
                if !searching {
                    ForEach(FamilyGenre.allCases) { genre in
                        chip(genre.label, on: filter.genre == genre) { filter.genre = filter.genre == genre ? nil : genre }
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func chip(_ label: String, on: Bool, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            Text(label)
                .font(.callout.weight(.semibold))
                .foregroundStyle(on ? Theme.navy : .white)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(on ? Color.white : Theme.field, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: The lists

    /// Above "Everything": what they're watching, their requests, and picks.
    @ViewBuilder private var front: some View {
        if !unfinished.videos.isEmpty {
            ContinueRow(videos: unfinished.videos) { video in
                Task { await play.play(video, app) }
            } onOpen: { path.append(.title($0.asTitle)) }
        }
        if !home.canRequest {
            NoticeBanner(text: "Paul still needs to finish setting you up before you can ask for things. You can look around already.",
                         symbol: "person.badge.clock")
                .padding(.horizontal, 20)
        }
        if !home.recent().isEmpty {
            RequestsRow(home: home) { path.append(.title($0.asTitle)) } onAll: { path.append(.requests) }
        } else if !home.requests.isEmpty {
            Button {
                path.append(.requests)
            } label: {
                Label("See all your requests", systemImage: "film.stack")
            }
            .buttonStyle(.bigQuiet)
            .padding(.horizontal, 20)
        }
        if !share.sent.isEmpty {
            SentSection(share: share) { path.append(.title($0)) }
        }
        if !share.leaving.isEmpty {
            LeavingSection(share: share) { path.append(.title($0)) }
        }
        if let problem = suggest.problem {
            NoticeBanner(text: problem, symbol: "info.circle")
                .padding(.horizontal, 20)
        }
        if suggest.rows.isEmpty, !home.picks.isEmpty {
            PosterShelf(title: "You might like", symbol: "heart.fill", titles: home.picks, onOpen: open)
        }
        ForEach(suggest.rows) { row in
            PosterShelf(title: row.heading, symbol: row.symbol, titles: row.titles, onOpen: open) { title in
                Task { await suggest.notForMe(title, app) }
            }
        }
    }

    private var everything: some View {
        VStack(alignment: .leading, spacing: 14) {
            FamilySectionTitle(text: filter.heading, symbol: "square.grid.2x2.fill")
            if library.titles.isEmpty {
                if let error = library.error {
                    NoticeBanner(text: error.familyMessage, symbol: error.familySymbol)
                    Button("Try again") { Task { await library.refresh(app) } }
                        .buttonStyle(.bigQuiet)
                } else if library.loaded, library.next == nil {
                    hint(filter.readyOnly ? "Nothing like that is here yet. Turn off Ready now to see what you can request."
                         : "Nothing like that turned up.")
                }
            }
            grid(library.titles) {
                if library.next != nil || (library.titles.isEmpty && library.error == nil && !library.loaded) {
                    more
                }
            }
        }
        .padding(.horizontal, 20)
    }

    /// The end of the list: the next page comes when this shows.
    @ViewBuilder private var more: some View {
        if library.error != nil, !library.loading {
            Button("Show more") { Task { await library.more(app) } }
                .buttonStyle(.bigQuiet)
                .padding(.top, 12)
        } else {
            ProgressView()
                .tint(.white)
                .frame(maxWidth: .infinity, minHeight: 80)
                .task(id: library.next) {
                    // Again if a refresh came in between and took its place.
                    let wanted = library.next
                    while library.next == wanted, library.error == nil {
                        if !library.loading { await library.more(app) }
                        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                    }
                }
        }
    }

    @ViewBuilder private var found: some View {
        let results = search.results(filter)
        VStack(alignment: .leading, spacing: 14) {
            if results.isEmpty {
                if !search.searching, search.resultsFor == search.trimmedQuery {
                    hint(search.results.isEmpty
                         ? "Nothing found for “\(search.resultsFor)”. Check the spelling, or try fewer words."
                         : "Nothing like that with these choices. Tap All to see the rest.")
                }
            } else {
                grid(results) { EmptyView() }
            }
        }
        .padding(.horizontal, 20)
    }

    private func grid(_ titles: [FamilyTitle], @ViewBuilder end: () -> some View) -> some View {
        // The end is a section's footer, so it's only made once it's near.
        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
            Section {
                ForEach(titles) { title in
                    Button {
                        typing = false
                        path.append(.title(title))
                    } label: {
                        FamilyLibraryPoster(title: title, status: home.status(of: title))
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                end()
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.title3)
            .foregroundStyle(.white.opacity(0.75))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
    }
}

/// A poster, and the one word that says what it can do for you.
private struct FamilyLibraryPoster: View {
    let title: FamilyTitle
    let status: FamilyStatus

    init(title: FamilyTitle, status: FamilyStatus) {
        self.title = title
        self.status = status
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay { PosterImage(path: title.posterURL, symbol: title.kind == .tv ? "tv" : "film") }
                .overlay(alignment: .top) {
                    if title.posterURL == nil {
                        Text(title.title)
                            .font(.callout.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(4)
                            .padding(8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08)))
            HStack(spacing: 5) {
                Image(systemName: symbol)
                Text(status.short)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(status.wordColor)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title.title, title.year, status.label].compactMap { $0 }.joined(separator: ", "))
    }

    private var symbol: String {
        status.isReady ? "play.fill" : status.stage == .none ? "plus" : status.symbol
    }
}

/// The tab bar, only while there's more than one tab. Each page in the stack
/// says so for itself.
private struct LibraryTabBar: ViewModifier {
    let shown: Bool

    init(shown: Bool) {
        self.shown = shown
    }

    func body(content: Content) -> some View {
        content
            .toolbar(shown ? .visible : .hidden, for: .tabBar)
            .toolbarBackground(Theme.bar, for: .tabBar)
            .toolbarBackgroundVisibility(.visible, for: .tabBar)
    }
}
