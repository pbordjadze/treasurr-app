import SwiftUI
import TreasurrKit

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    /// Settings → "Show Paul's TV": the family app instead of the tabs.
    @AppStorage(RootView.previewKey) private var previewFamily = false
    /// Here, not in the tabs, which go away while the app is locked: unlocking
    /// comes back to the tab that was open.
    @State private var tab = MainTab.home

    nonisolated static let previewKey = "previewPaulsTV"

    var body: some View {
        @Bindable var app = app
        Group {
            if app.session == nil {
                PairingView()
            } else if app.isLocked {
                LockView()
                    .transition(.opacity)
            } else if previewFamily {
                FamilyPreview { previewFamily = false }
                    .transition(.opacity)
            } else {
                MainTabs(tab: $tab)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: previewFamily)
        .overlay {
            // Hides content in the app switcher (not under Face ID): there at
            // once, and fading when the app is back.
            ZStack {
                if covered {
                    PrivacyCover()
                        .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: covered)
        }
        .onChange(of: scenePhase) { _, phase in
            app.scenePhaseChanged(phase)
        }
        .sheet(item: $app.pendingLink) { link in
            ConfirmPairingView(link: link)
        }
    }

    private var covered: Bool {
        scenePhase != .active && app.session != nil && !app.isLocked && !app.authenticating
    }
}

enum MainTab: Hashable {
    case home, library, requests, downloads, liveTV
}

struct MainTabs: View {
    @Binding var tab: MainTab

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    /// Owned here so the Requests tab can show how many requests are waiting.
    @State private var requests = RequestsModel()
    private let router = AppRouter.shared
    @State private var channels = ChannelRequestsModel()
    @State private var liveTV = LiveTVModel()
    /// Recordings in progress, for Live TV's remote (A26).
    @State private var replay = ReplayModel()

    init(tab: Binding<MainTab>) {
        _tab = tab
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: MainTab.home) {
                HomeView(requests: requests, channels: channels, liveTV: liveTV, tab: $tab)
            }
            Tab("Library", systemImage: "books.vertical.fill", value: MainTab.library) {
                LibraryView()
            }
            Tab("Requests", systemImage: "sparkles", value: MainTab.requests) {
                RequestsView(model: requests, channels: channels)
            }
            .badge(requests.pendingCount + channels.pendingCount)
            Tab("Downloads", systemImage: "arrow.down.circle.fill", value: MainTab.downloads) {
                DownloadsScreen()
            }
            Tab("Live TV", systemImage: "play.tv.fill", value: MainTab.liveTV) {
                LineupView(model: liveTV, requests: channels, replay: replay)
            }
            // Channels that stopped working (the provider renamed them).
            .badge(liveTV.broken.count)
        }
        .onAppear {
            switch Screenshots.screen {
            case "movie": router.request = .open(LibraryRoute(.radarr, id: 1, title: "The Long Harbor"))
            case "library": tab = .library
            case "requests": tab = .requests
            case "downloads": tab = .downloads
            case "livetv": tab = .liveTV
            default: break
            }
        }
        // From Siri, Shortcuts or Spotlight; waits here while the app is locked.
        .onChange(of: router.request, initial: true) { _, request in
            if request != nil { tab = .library }
        }
        // A request's "Add to Live TV" uses the same lineup.
        .environment(liveTV)
        .tint(Look.accent)
        .task(id: scenePhase) {
            requests.restore()
            channels.restore()
            liveTV.restore()
            replay.restore()
            guard scenePhase == .active else { return }
            await requests.refreshBadge(app)
            // A small file on the gateway, so the whole list is the badge call.
            await channels.refresh(app)
            await liveTV.refresh(app)
            await replay.refresh(app)
        }
    }
}

struct LockView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            Text("Treasurr")
                .font(.look(.largeTitle))
            Capsule().fill(Look.gold).frame(width: 64, height: 3)
                .accessibilityHidden(true)
            Text("Locked")
            Spacer()
            Button {
                Task { await app.unlock() }
            } label: {
                Label("Unlock", systemImage: "faceid")
            }
            .buttonStyle(.cream)
            .frame(maxWidth: 420)
        }
        .foregroundStyle(Look.cream)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { NightSky(moon: 88, rise: 0.14).ignoresSafeArea() }
        .statusBarHidden()  // by day its dark clock is lost on the night sky
        .task(id: scenePhase) {
            // Ask once by itself; after a cancel, wait for the button.
            guard scenePhase == .active, app.autoUnlockPending else { return }
            app.autoUnlockPending = false
            await app.unlock()
        }
    }
}

struct PrivacyCover: View {
    var body: some View {
        NightSky(moon: 88, rise: 0.14)
            .overlay {
                Text("Treasurr")
                    .font(.look(.largeTitle))
                    .foregroundStyle(Look.cream)
            }
            .ignoresSafeArea()
    }
}
