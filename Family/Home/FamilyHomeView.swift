import SwiftUI
import TreasurrKit

/// Home: a big search, their latest requests (the rest behind "See all"),
/// what's new and picks. People with Live TV in Jellyfin get a second tab for it. Opens on
/// the last copy and refreshes quietly.
struct FamilyHomeView: View {
    @Environment(FamilyAppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var home = FamilyHomeModel()
    @State private var channels = FamilyChannelsModel()
    @State private var help = FamilyHelpModel()
    @State private var watch = FamilyWatchModel()
    /// Recordings to watch from the start, on Live TV (A26).
    @State private var replay = ReplayModel(route: .family)
    @State private var selected: FamilyTitle?
    @State private var searching = false
    @State private var settings = false

    init() {}

    var body: some View {
        // Always a TabView, so Home isn't rebuilt (losing its place) when
        // Live TV turns up; without Live TV the tab bar is hidden.
        TabView(selection: Binding {
            home.hasLiveTV ? app.tab : .home
        } set: { tab in
            // A notification can ask for Live TV before its tab is there.
            if home.hasLiveTV { app.tab = tab }
        }) {
            Tab("Home", systemImage: "house.fill", value: FamilyAppModel.Tab.home) {
                homeTab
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
        .sheet(item: $selected) { title in
            TitleSheet(title: title, canRequest: home.canRequest) { request in
                home.asked(request)
            }
        }
        .sheet(isPresented: $searching) {
            SearchView(canRequest: home.canRequest) { request in
                home.asked(request)
            }
        }
        .sheet(isPresented: $settings) {
            FamilySettingsView(home: home)
        }
        .task(id: scenePhase) {
            home.restore()
            channels.restore()
            replay.restore()
            watch.restore()
            guard scenePhase == .active else { return }
            await refresh()
        }
    }

    private var homeTab: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    header
                        .padding(.horizontal, 20)
                    if let error = home.error {
                        NoticeBanner(text: error.familyMessage, symbol: error.familySymbol)
                            .padding(.horizontal, 20)
                    }
                    RequestsSection(requests: home.recent(), total: home.requests.count,
                                    loaded: home.loaded || !home.requests.isEmpty, canRequest: home.canRequest) { request in
                        selected = request.asTitle
                    } onSearch: {
                        searching = true
                    } allRequests: {
                        AllRequestsView(home: home) { selected = $0.asTitle }
                    }
                    if !home.new.isEmpty {
                        PosterShelf(title: "New on Paul's TV", symbol: "sparkles", titles: home.new) { selected = $0 }
                    }
                    if !home.picks.isEmpty {
                        PosterShelf(title: "You might like", symbol: "heart.fill", titles: home.picks) { selected = $0 }
                    }
                    Text("Pull down to check for news.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 24)
                }
                .padding(.top, 8)
                .readableWidth(760)
            }
            .background(NavyBackground())
            .toolbar(home.hasLiveTV ? .visible : .hidden, for: .tabBar)
            .toolbarBackground(Theme.bar, for: .tabBar)
            .toolbarBackgroundVisibility(.visible, for: .tabBar)
            .refreshable { await refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        settings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .familyBar()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button {
                searching = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.title3.weight(.semibold))
                    Text("What would you like to watch?")
                        .font(.title3)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 18)
                .frame(minHeight: 60)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.cardStroke))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search for a movie or show")
        }
    }

    private func refresh() async {
        await home.refresh(app)
        if home.hasLiveTV {
            await channels.refresh(app)
            await replay.refresh(app)
        }
    }
}
