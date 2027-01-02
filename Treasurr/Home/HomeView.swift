import SwiftUI
import TreasurrKit

/// Home: how the server is, what needs an answer, and what's going on now.
struct HomeView: View {
    let requests: RequestsModel
    let channels: ChannelRequestsModel
    let liveTV: LiveTVModel
    @Binding var tab: MainTab

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = HomeModel()
    @State private var showSettings = false

    init(requests: RequestsModel, channels: ChannelRequestsModel, liveTV: LiveTVModel, tab: Binding<MainTab>) {
        self.requests = requests
        self.channels = channels
        self.liveTV = liveTV
        _tab = tab
    }

    var body: some View {
        NavigationStack {
            Page {
                if let dashboard = model.dashboard {
                    content(dashboard)
                        .animation(.smooth, value: layout)
                } else {
                    needsYou
                    if let error = model.error {
                        LookNotice(error.localizedDescription)
                        Button("Try again") { Task { await model.refresh(app) } }
                            .buttonStyle(.quiet)
                    } else {
                        LoadingPage()
                    }
                }
            }
            .navigationTitle(Greeting.now())
            .noteButton(screen: "home")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
            }
            .refreshable { await model.refresh(app) }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    await model.refresh(app)
                    try? await Task.sleep(for: HomeModel.refreshInterval)
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
        }
    }

    /// What decides which cards and rows show, so they ease in and out
    /// rather than making the page jump on a refresh.
    private var layout: [String] {
        guard let d = model.dashboard else { return [] }
        return d.downServices.map(\.id) + d.streams.map { "stream \($0.id)" }
            + (d.queue?.items.map { "queue \($0.id)" } ?? [])
    }

    @ViewBuilder
    private func content(_ d: Dashboard) -> some View {
        ServicesCard(dashboard: d)
        needsYou
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .top)], spacing: 12) {
            if let disk = d.disk {
                DiskCard(disk: disk, stale: d.isStale("disk"))
            }
            NavigationLink { StatsView() } label: { StatsTile() }
                .buttonStyle(.press)
        }
        if !d.streams.isEmpty {
            StreamsSection(streams: d.streams, liveTV: d.liveTV, stale: d.isStale("streams"))
        }
        DownloadsSection(
            transfer: d.transfer, queue: d.queue, stale: d.isStale("queue") || d.isStale("transfer")
        ) { tab = .downloads }
        if !d.recentlyAdded.isEmpty {
            RecentlyAddedSection(items: d.recentlyAdded, stale: d.isStale("recent"))
        }
        if let error = model.error, model.updatedAt == nil || error.isTransient {
            LookNotice(error.localizedDescription)
        }
        // The last copy on disk says how old it is until a refresh lands.
        UpdatedFooter(updatedAt: model.updatedAt ?? d.asOf, stale: d.stale)
    }

    private struct Need: Identifiable {
        let text: String
        let symbol: String
        let tab: MainTab
        var id: String { symbol }
    }

    private var needs: [Need] {
        func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? one : "\(n) \(many)" }
        var out: [Need] = []
        if requests.pendingCount > 0 {
            out.append(Need(text: count(requests.pendingCount, "A request is waiting", "requests are waiting"),
                            symbol: "sparkles", tab: .requests))
        }
        if channels.pendingCount > 0 {
            out.append(Need(text: count(channels.pendingCount, "Someone asked for a channel", "channels were asked for"),
                            symbol: "text.bubble", tab: .requests))
        }
        if !liveTV.broken.isEmpty {
            out.append(Need(text: count(liveTV.broken.count, "A channel stopped working", "channels stopped working"),
                            symbol: "exclamationmark.triangle", tab: .liveTV))
        }
        if liveTV.pending.changed, !liveTV.applyRunning {
            out.append(Need(text: "Channel changes aren't on Jellyfin yet", symbol: "play.tv", tab: .liveTV))
        }
        return out
    }

    @ViewBuilder private var needsYou: some View {
        if !needs.isEmpty {
            LookSection("Needs you") {
                RowsCard(needs) { need in
                    Button { tab = need.tab } label: { LinkLabel(need.text, symbol: need.symbol) }
                        .buttonStyle(.press)
                }
            }
        }
    }
}
