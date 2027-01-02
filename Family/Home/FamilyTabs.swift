import SwiftUI
import TreasurrKit

/// The app's places: Home for what's yours, Live TV for people who have it,
/// and Find for everything else. Opens on the last copy and refreshes quietly.
struct FamilyTabs: View {
    @Environment(FamilyAppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var home = FamilyHomeModel()
    @State private var library = FamilyLibraryModel()
    @State private var search = FamilySearchModel()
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

    private var pages: FamilyPages {
        FamilyPages(home: home, share: share, suggest: suggest, onAsked: asked)
    }

    var body: some View {
        TabView(selection: Binding {
            app.tab == .liveTV && !home.hasLiveTV ? .home : app.tab
        } set: { app.tab = $0 }) {
            Tab("Home", systemImage: "house.fill", value: FamilyAppModel.Tab.home) {
                FamilyHomeScreen(pages: pages, unfinished: unfinished)
            }
            if home.hasLiveTV {
                Tab("Live TV", systemImage: "play.tv.fill", value: FamilyAppModel.Tab.liveTV) {
                    LiveTVTab(watch: watch, channels: channels, help: help, replay: replay)
                }
            }
            Tab("Find", systemImage: "magnifyingglass", value: FamilyAppModel.Tab.find, role: .search) {
                FamilyFindScreen(pages: pages, library: library, search: search)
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
            // While something's on its way, its card moves by itself.
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                if home.hasMoving { await home.refresh(app) }
            }
        }
    }

    private func asked(_ request: FamilyRequest) {
        home.asked(request)
        library.asked(request)
        search.asked(request)
        suggest.asked(request)
        // Their limit has one less left.
        Task { await home.refresh(app) }
    }
}

/// Where Home's and Find's stacks can go.
enum FamilyRoute: Hashable {
    case title(FamilyTitle)
    case requests
}

/// What the pages on a stack need.
struct FamilyPages {
    let home: FamilyHomeModel
    let share: FamilyShareModel
    let suggest: FamilySuggestModel
    let onAsked: (FamilyRequest) -> Void
}

extension View {
    func familyPages(_ pages: FamilyPages, path: Binding<[FamilyRoute]>) -> some View {
        navigationDestination(for: FamilyRoute.self) { route in
            switch route {
            case .title(let title):
                TitlePage(title: title, home: pages.home, share: pages.share, suggest: pages.suggest,
                          onOpen: { path.wrappedValue.append(.title($0)) }, onAsked: pages.onAsked)
                    // Another title is another page, also in the same place.
                    .id(title.id)
            case .requests:
                AllRequestsView(home: pages.home) { path.wrappedValue.append(.title($0.asTitle)) }
            }
        }
    }
}
