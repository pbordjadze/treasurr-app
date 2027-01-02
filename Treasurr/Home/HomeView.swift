import SwiftUI
import TreasurrKit

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = HomeModel()
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 16) {
                    if app.needsRepair {
                        RepairBanner()
                    }
                    if let dashboard = model.dashboard {
                        content(dashboard)
                    } else if let error = model.error {
                        ContentUnavailableView {
                            Label("Can't load the dashboard", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(error.localizedDescription)
                        } actions: {
                            Button("Try again") { Task { await model.refresh(app) } }
                        }
                        .padding(.top, 60)
                    } else {
                        ProgressView()
                            .padding(.top, 120)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
                .animation(.smooth, value: layout)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(Greeting.now())
            .noteButton(screen: "home")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        StatsView()
                    } label: {
                        Image(systemName: "chart.bar.xaxis")
                    }
                    .accessibilityLabel("Stats")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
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
        TransferCard(transfer: d.transfer, stale: d.isStale("transfer"))
        ServicesCard(dashboard: d)
        if !d.streams.isEmpty {
            StreamsCard(streams: d.streams, liveTV: d.liveTV, stale: d.isStale("streams"))
        }
        if let queue = d.queue, queue.total > 0 {
            QueueCard(queue: queue, stale: d.isStale("queue"))
        }
        if let disk = d.disk {
            DiskCard(disk: disk, stale: d.isStale("disk"))
        }
        if !d.recentlyAdded.isEmpty {
            RecentlyAddedCard(items: d.recentlyAdded, stale: d.isStale("recent"))
        }
        // The last copy on disk says how old it is until a refresh lands.
        UpdatedFooter(updatedAt: model.updatedAt ?? d.asOf, stale: d.stale)
        if let error = model.error, model.updatedAt == nil || error.isTransient {
            Label(error.localizedDescription, systemImage: "wifi.exclamationmark")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

enum Greeting {
    static func now(_ date: Date = .now) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        case 17..<22: "Good evening"
        default: "Up late?"
        }
    }
}
