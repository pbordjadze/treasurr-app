import SwiftUI
import TreasurrKit

struct StatsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = StatsModel()
    @State private var pulling = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 16) {
                    if app.needsRepair {
                        RepairBanner()
                    }
                    Picker("Range", selection: $model.range) {
                        ForEach(StatRange.allCases) { range in
                            Text(range.shortLabel).tag(range)
                        }
                    }
                    .pickerStyle(.segmented)

                    if model.isEmpty, !model.loading, let error = model.error {
                        ContentUnavailableView {
                            Label("Can't load stats", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(error.localizedDescription)
                        } actions: {
                            Button("Try again") { Task { await model.refresh(app) } }
                        }
                        .padding(.top, 40)
                    } else if model.isEmpty, model.loading {
                        ProgressView()
                            .padding(.top, 80)
                    }
                    if let watch = model.watch {
                        WatchCard(envelope: watch)
                            .rangeBound(model)
                    }
                    if let streaks = model.streaks {
                        StreakCard(streaks: streaks.data, stale: streaks.stale)
                    }
                    if let heatmap = model.heatmap {
                        HeatmapCard(heatmap: heatmap.data, stale: heatmap.stale)
                            .rangeBound(model)
                    }
                    if let shows = model.topShows {
                        TopListCard(title: "Top shows", systemImage: "tv.fill", items: shows.data, stale: shows.stale)
                            .rangeBound(model)
                    }
                    if let movies = model.topMovies {
                        TopListCard(title: "Top movies", systemImage: "film.fill", items: movies.data, stale: movies.stale)
                            .rangeBound(model)
                    }
                    if let users = model.users, !users.data.isEmpty {
                        UsersCard(users: users.data, stale: users.stale)
                            .rangeBound(model)
                    }
                    StatsLowerCards(model: model)
                    if let error = model.error, !model.isEmpty {
                        Label(error.localizedDescription, systemImage: "wifi.exclamationmark")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Stats")
            .noteButton(screen: "stats")
            .toolbar {
                // A quiet sign that a new range is loading; pull to refresh
                // has its own spinner.
                ToolbarItem(placement: .topBarTrailing) {
                    if model.loading, !pulling, !model.isEmpty {
                        ProgressView()
                    }
                }
            }
            .refreshable {
                pulling = true
                await model.refresh(app)
                pulling = false
            }
            .task(id: "\(model.range.rawValue) \(scenePhase == .active)") {
                model.showCached()
                // Fresh numbers each time the app comes back, like Home.
                guard scenePhase == .active else { return }
                await model.refresh(app)
            }
        }
    }
}

extension View {
    /// Dims a card that still shows another range's numbers.
    func rangeBound(_ model: StatsModel) -> some View {
        opacity(model.shownRange == nil || model.shownRange == model.range ? 1 : 0.4)
            .animation(.easeInOut(duration: 0.2), value: model.shownRange == model.range)
    }
}

/// The lower cards, split out to keep the view builder small.
private struct StatsLowerCards: View {
    let model: StatsModel

    var body: some View {
        if let playback = model.playback {
            PlaybackCard(playback: playback.data, stale: playback.stale)
                .rangeBound(model)
        }
        if let library = model.library {
            LibraryCard(library: library.data, growth: model.growth?.data, stale: library.stale)
        }
        if let torrents = model.torrents {
            TorrentsCard(torrents: torrents.data, stale: torrents.stale)
        }
        if let disk = model.disk {
            DiskHistoryCard(disk: disk.data, stale: disk.stale)
        }
        if let uptime = model.uptime {
            UptimeCard(uptime: uptime.data, stale: uptime.stale)
        }
        if let upcoming = model.upcoming, !upcoming.data.isEmpty {
            UpcomingCard(items: upcoming.data, stale: upcoming.stale)
        }
    }
}
