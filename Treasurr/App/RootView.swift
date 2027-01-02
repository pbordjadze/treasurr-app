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
    case home, library, requests, liveTV, activity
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
                HomeView()
            }
            Tab("Library", systemImage: "books.vertical.fill", value: MainTab.library) {
                LibraryView()
            }
            Tab("Requests", systemImage: "film.stack", value: MainTab.requests) {
                RequestsView(model: requests, channels: channels)
            }
            .badge(requests.pendingCount + channels.pendingCount)
            Tab("Live TV", systemImage: "antenna.radiowaves.left.and.right", value: MainTab.liveTV) {
                LineupView(model: liveTV, requests: channels, replay: replay)
            }
            // Channels that stopped working (the provider renamed them).
            .badge(liveTV.broken.count)
            Tab("Activity", systemImage: "arrow.down.circle", value: MainTab.activity) {
                ActivityView()
            }
        }
        // From Siri, Shortcuts or Spotlight; waits here while the app is locked.
        .onChange(of: router.request, initial: true) { _, request in
            if request != nil { tab = .library }
        }
        // A request's "Add to Live TV" uses the same lineup.
        .environment(liveTV)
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
        VStack(spacing: 20) {
            Spacer()
            BrandMark(size: 88)
            Text("Treasurr is locked")
                .font(.title2.bold())
            Spacer()
            Button {
                Task { await app.unlock() }
            } label: {
                Label("Unlock", systemImage: "faceid")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(32)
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
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            BrandMark(size: 72)
        }
        .ignoresSafeArea()
    }
}

/// The app's mark until there's a real icon: a gem on Paul's dark blue.
struct BrandMark: View {
    var size: CGFloat = 64

    var body: some View {
        Image(systemName: "diamond.fill")
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Brand.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
    }
}

enum Brand {
    static var gradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.024, green: 0.063, blue: 0.180),
                Color(red: 0.071, green: 0.196, blue: 0.502),
                Color(red: 0.204, green: 0.439, blue: 0.902),
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
