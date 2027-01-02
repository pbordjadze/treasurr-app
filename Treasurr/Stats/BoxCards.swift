import Charts
import SwiftUI
import TreasurrKit

// MARK: - Library

struct LibraryCard: View {
    let library: LibraryStats
    let growth: Growth?
    let stale: Bool

    var body: some View {
        Card("Library", systemImage: "books.vertical.fill", stale: stale) {
            HStack(spacing: 18) {
                Chart {
                    SectorMark(angle: .value("Size", Double(library.movieBytes)), innerRadius: .ratio(0.64), angularInset: 2)
                        .foregroundStyle(Color.orange.gradient)
                        .cornerRadius(4)
                    SectorMark(angle: .value("Size", Double(library.seriesBytes)), innerRadius: .ratio(0.64), angularInset: 2)
                        .foregroundStyle(Color.blue.gradient)
                        .cornerRadius(4)
                }
                .frame(width: 112, height: 112)
                .overlay {
                    VStack(spacing: 0) {
                        Text(Format.bytes(library.bytes))
                            .font(.system(.subheadline, design: .rounded).weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        Text("total")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: 64)
                }
                VStack(alignment: .leading, spacing: 10) {
                    LegendRow(color: .orange, label: "Movies", value: Format.bytes(library.movieBytes))
                    LegendRow(color: .blue, label: "Shows", value: Format.bytes(library.seriesBytes))
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    StatTile(value: Format.count(library.movies), label: "movies", systemImage: "film", tint: .orange)
                    StatTile(value: Format.count(library.series), label: "shows", systemImage: "tv", tint: .blue)
                    StatTile(value: Format.count(library.episodes), label: "episodes", systemImage: "square.stack", tint: .blue)
                }
                GridRow {
                    StatTile(value: Self.days(library.daysOfContent), label: "to watch it all", systemImage: "hourglass", tint: .purple)
                    StatTile(value: Format.hours(library.runtimeHours), label: "of runtime", systemImage: "clock", tint: .purple)
                    StatTile(value: Format.count(library.moviesWanted), label: "movies wanted", systemImage: "star", tint: .yellow)
                }
            }
            if let growth, growth.bytes.count >= 2 {
                HistoryChart(points: growth.bytes, tint: .orange, format: { Format.bytes($0) })
            } else {
                CollectingNote(what: "Library growth")
            }
        }
    }

    static func days(_ value: Double) -> String {
        let days = Int(value.rounded())
        return "\(Format.count(days)) \(days == 1 ? "day" : "days")"
    }
}

private struct LegendRow: View {
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color.gradient).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.subheadline.weight(.semibold))
            }
        }
    }
}

/// A line over daily snapshots. Those started on 2026-10-04, so early on there's
/// only a point or two.
struct HistoryChart: View {
    let points: [Point]
    let tint: Color
    let format: (Double) -> String

    var body: some View {
        Chart(points) { point in
            AreaMark(x: .value("Day", point.date, unit: .day), y: .value("Value", point.y))
                .foregroundStyle(tint.opacity(0.15))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Day", point.date, unit: .day), y: .value("Value", point.y))
                .foregroundStyle(tint)
                .interpolationMethod(.monotone)
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(format(number))
                    }
                }
            }
        }
        .frame(height: 140)
    }
}

struct CollectingNote: View {
    let what: String

    var body: some View {
        Label("\(what) fills in day by day; the gateway started keeping history on Oct 4, 2026.", systemImage: "chart.line.uptrend.xyaxis")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Torrents

struct TorrentsCard: View {
    let torrents: TorrentStats
    let stale: Bool

    private var summary: TorrentSummary { torrents.summary }

    var body: some View {
        Card("Seeding", systemImage: "arrow.up.arrow.down.circle.fill", stale: stale) {
            HStack(alignment: .top) {
                StatTile(value: Format.bytes(summary.alltimeUploadBytes), label: "uploaded", systemImage: "arrow.up", tint: .green)
                StatTile(value: summary.ratio.formatted(.number.precision(.fractionLength(2))), label: "ratio", systemImage: "scalemass", tint: .teal)
                StatTile(value: Format.count(summary.count), label: "torrents", systemImage: "shippingbox", tint: .indigo)
            }
            if summary.uploadTodayBytes > 0 {
                Text("\(Format.bytes(summary.uploadTodayBytes)) uploaded today")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(summary.byState.sorted { $0.value > $1.value }, id: \.key) { entry in
                        Text("\(entry.value) \(entry.key)")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Self.color(for: entry.key).opacity(0.15), in: Capsule())
                            .foregroundStyle(Self.color(for: entry.key))
                    }
                }
            }
            // To the card's edges, in line with the title, like Recently added.
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .padding(.horizontal, -16)
            if torrents.uploadPerDay.count >= 2 {
                Chart(torrents.uploadPerDay) { point in
                    BarMark(x: .value("Day", point.date, unit: .day), y: .value("Uploaded", point.y))
                        .foregroundStyle(Color.green.gradient)
                        .cornerRadius(2)
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let bytes = value.as(Double.self) {
                                Text(Format.bytes(bytes))
                            }
                        }
                    }
                }
                .frame(height: 140)
            } else {
                CollectingNote(what: "Upload per day")
            }
        }
    }

    static func color(for state: String) -> Color {
        switch state {
        case "seeding": .green
        case "downloading": .blue
        case "paused": .gray
        case "error": .red
        default: .orange
        }
    }
}

// MARK: - Disk history

struct DiskHistoryCard: View {
    let disk: DiskStats
    let stale: Bool

    var body: some View {
        Card("Disk over time", systemImage: "internaldrive", stale: stale) {
            if let current = disk.current {
                Text("\(Format.bytes(current.usedBytes)) of \(Format.bytes(current.limitBytes)) used (\(Format.percent(current.ratio)))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if disk.days.count >= 2 {
                HistoryChart(points: disk.days, tint: .blue, format: { Format.bytes($0) })
            } else {
                CollectingNote(what: "Disk history")
            }
        }
    }
}

// MARK: - Uptime

struct UptimeCard: View {
    let uptime: UptimeStats
    let stale: Bool

    /// Fits "99.93%", growing with the text size.
    @ScaledMetric(relativeTo: .subheadline) private var column: CGFloat = 58

    init(uptime: UptimeStats, stale: Bool) {
        self.uptime = uptime
        self.stale = stale
    }

    private var services: [ServiceStatus] {
        uptime.services.sorted { a, b in
            if a.up != b.up { return !a.up }
            return a.name < b.name
        }
    }

    var body: some View {
        Card("Uptime", systemImage: "waveform.path.ecg", stale: stale) {
            HStack {
                Spacer()
                Text("24 h").frame(width: column, alignment: .trailing)
                Text("7 days").frame(width: column, alignment: .trailing)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            ForEach(services) { service in
                HStack(spacing: 8) {
                    StatusDot(service: service)
                    Text(service.name)
                        .font(.subheadline)
                        .lineLimit(1)
                    Spacer()
                    Text(service.uptime24h.map(Format.percent) ?? "–")
                        .frame(width: column, alignment: .trailing)
                    Text(service.uptime7d.map(Format.percent) ?? "–")
                        .frame(width: column, alignment: .trailing)
                }
                .font(.subheadline.monospacedDigit())
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
            if !uptime.incidents.isEmpty {
                Divider()
                Text("Recent incidents")
                    .font(.subheadline.weight(.semibold))
                ForEach(uptime.incidents.prefix(5)) { incident in
                    HStack {
                        Circle()
                            .fill(incident.end == nil ? Color.red : Color.secondary)
                            .frame(width: 6, height: 6)
                        Text(incident.monitor)
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer()
                        Text(Self.describe(incident))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
            }
        }
    }

    static func describe(_ incident: Incident) -> String {
        let end = incident.end ?? .now
        let minutes = max(Int(end.timeIntervalSince(incident.start) / 60), 0)
        let length = minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
        let when = incident.start.formatted(.relative(presentation: .named))
        return incident.end == nil ? "down \(length), ongoing" : "\(length), \(when)"
    }
}

// MARK: - Upcoming

struct UpcomingCard: View {
    let items: [UpcomingItem]
    let stale: Bool

    private static let shown = 8

    var body: some View {
        Card("Coming up", systemImage: "calendar", stale: stale) {
            ForEach(items.prefix(Self.shown)) { item in
                TitleLink(TitleDestination(app: item.app, arrId: item.arrId, media: item.media, title: item.title)) {
                    UpcomingRow(item: item)
                }
                .buttonStyle(.plain)
            }
            if items.count > Self.shown {
                NavigationLink {
                    List(items) { item in
                        TitleLink(TitleDestination(app: item.app, arrId: item.arrId, media: item.media, title: item.title)) {
                            UpcomingRow(item: item)
                        }
                    }
                    .navigationTitle("Coming up")
                } label: {
                    Text("All \(items.count)")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    static func kindLabel(_ kind: String) -> String {
        switch kind {
        case "digital": "Digital"
        case "physical": "Blu-ray"
        case "cinema": "In cinemas"
        default: "Episode"
        }
    }
}

/// An episode or release: the day (or month, past the next week), poster,
/// title, and whether the file is in.
private struct UpcomingRow: View {
    let item: UpcomingItem

    @ScaledMetric(relativeTo: .title3) private var dayWidth: CGFloat = 40

    init(item: UpcomingItem) {
        self.item = item
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text(item.date.formatted(Self.soon(item.date)
                    ? Date.FormatStyle.dateTime.weekday(.abbreviated) : Date.FormatStyle.dateTime.month(.abbreviated)))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(item.date.formatted(.dateTime.day()))
                    .font(.system(.title3, design: .rounded).weight(.bold))
            }
            .lineLimit(1)
            .frame(width: dayWidth)
            PosterImage(path: item.poster, symbol: item.app == "radarr" ? "film" : "tv")
                .frame(width: 34, height: 51)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(item.subtitle ?? UpcomingCard.kindLabel(item.kind))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if item.hasFile {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Downloaded")
            } else if item.kind != "episode" {
                Text(UpcomingCard.kindLabel(item.kind))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Within the next week the weekday says it; later, the month does.
    private static func soon(_ date: Date) -> Bool {
        date.timeIntervalSinceNow < 6 * 86_400
    }
}
