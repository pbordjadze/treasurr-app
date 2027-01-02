import SwiftUI
import TreasurrKit

// MARK: - Speeds

struct TransferCard: View {
    let transfer: Transfer?
    let stale: Bool

    var body: some View {
        Card(stale: stale) {
            HStack(spacing: 0) {
                SpeedView(title: "Download", systemImage: "arrow.down.circle.fill", bytesPerSecond: transfer?.downBps, tint: .blue)
                Divider()
                SpeedView(title: "Upload", systemImage: "arrow.up.circle.fill", bytesPerSecond: transfer?.upBps, tint: .green)
                    .padding(.leading, 16)
            }
            .fixedSize(horizontal: false, vertical: true)
            if let transfer {
                Text("\(Format.count(transfer.active)) active \(transfer.active == 1 ? "torrent" : "torrents") · \(Format.count(transfer.downloading)) downloading")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                // Not "0 B/s", which would look like a quiet box.
                Text("No speeds from qBittorrent yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct SpeedView: View {
    let title: String
    let systemImage: String
    let bytesPerSecond: Int64?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(bytesPerSecond.map(Format.speed) ?? "–")
                .font(.system(.title2, design: .rounded).weight(.bold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.default, value: bytesPerSecond)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Services

struct ServicesCard: View {
    let dashboard: Dashboard

    private var down: [ServiceStatus] { dashboard.downServices }
    private var allUp: Bool { down.isEmpty && dashboard.servicesTotal > 0 }
    /// No monitors reported yet: neither good nor bad news.
    private var unknown: Bool { dashboard.servicesTotal == 0 }

    var body: some View {
        NavigationLink {
            ServicesList(services: dashboard.services)
        } label: {
            Card(stale: dashboard.isStale("services")) {
                HStack(spacing: 14) {
                    Image(systemName: unknown ? "questionmark.circle.fill"
                          : allUp ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.title)
                        .foregroundStyle(unknown ? Color.secondary : allUp ? Color.green : Color.orange)
                        .symbolEffect(.bounce, value: down.count)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(unknown ? "No status yet" : allUp ? "All systems go" : "\(down.count) down")
                            .font(.title3.weight(.bold))
                        Text(unknown ? "Uptime Kuma hasn't reported" : "\(dashboard.servicesUp) of \(dashboard.servicesTotal) services up")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                if !dashboard.services.isEmpty {
                    ServiceDots(services: dashboard.services)
                }
                ForEach(down) { service in
                    HStack {
                        StatusDot(service: service)
                        Text(service.name)
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer()
                        if let since = service.since {
                            Text(since, format: .relative(presentation: .named))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }
}

/// One dot per monitor: a glanceable "is everything green?". As many rows as
/// they need: in one row, enough monitors made the card wider than the screen.
private struct ServiceDots: View {
    let services: [ServiceStatus]

    private let columns = [GridItem(.adaptive(minimum: 10, maximum: 10), spacing: 5)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 5) {
            ForEach(services) { service in
                StatusDot(service: service, size: 10)
            }
        }
        .accessibilityHidden(true)
    }
}

struct StatusDot: View {
    let service: ServiceStatus
    var size: CGFloat = 8

    var color: Color {
        switch service.status {
        case "up": .green
        case "down": .red
        case "maintenance": .blue
        default: .orange
        }
    }

    var body: some View {
        Circle()
            .fill(color.gradient)
            .frame(width: size, height: size)
            .accessibilityLabel(service.status.capitalized)
    }
}

struct ServicesList: View {
    let services: [ServiceStatus]

    private var sorted: [ServiceStatus] {
        services.sorted { a, b in
            if a.up != b.up { return !a.up }
            return a.name < b.name
        }
    }

    var body: some View {
        List(sorted) { service in
            HStack(spacing: 12) {
                StatusDot(service: service, size: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(service.name)
                    Text(service.since.map { "\(service.status.capitalized) · \($0.formatted(.relative(presentation: .named)))" }
                         ?? service.status.capitalized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if let uptime = service.uptime7d {
                        Text(Format.percent(uptime))
                            .font(.subheadline.monospacedDigit())
                        Text("7 days")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
        .navigationTitle("Services")
    }
}

// MARK: - Streams

struct StreamsCard: View {
    let streams: [NowPlaying]
    var liveTV: LiveTVNow? = nil
    let stale: Bool

    var body: some View {
        Card("Now watching", systemImage: "play.tv.fill", stale: stale) {
            ForEach(streams) { stream in
                HStack(spacing: 12) {
                    PosterImage(path: stream.poster, symbol: stream.live == nil ? "tv" : "antenna.radiowaves.left.and.right", fit: stream.live != nil)
                        .frame(width: 48, height: stream.live == nil ? 72 : 48)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if stream.live != nil {
                                LiveBadge()
                            }
                            Text(stream.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                        }
                        if let subtitle = stream.subtitle {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        HStack(spacing: 4) {
                            Image(systemName: stream.paused ? "pause.fill" : "play.fill")
                            Text("\(stream.user) · \(stream.device)")
                                .lineLimit(1)
                            if let end = stream.live?.end {
                                Spacer()
                                Text("until \(end, format: .dateTime.hour().minute())")
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .layoutPriority(1)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        PlayMethodBadge(method: stream.playMethod, reasons: stream.transcodeReasons)
                        if stream.live == nil || stream.live?.end != nil {
                            ProgressLine(value: stream.progress, tint: stream.paused ? .gray : (stream.live == nil ? .accentColor : .red))
                        }
                    }
                }
            }
            if let liveTV, let line = Self.liveLine(liveTV) {
                Label(line, systemImage: "antenna.radiowaves.left.and.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Whether someone else can watch Live TV now: join an open channel, or
    /// start another one only while the provider has a stream free.
    static func liveLine(_ live: LiveTVNow) -> String? {
        guard !live.channels.isEmpty else { return nil }
        let open = live.channels.count == 1 ? live.channels[0] : "\(live.channels.count) channels"
        switch live.canStartAnother {
        case false?:
            return live.streams == 1
                ? "Live TV's one stream is in use. Others can join \(open); other channels won't start."
                : "All \(live.streams) Live TV streams are in use. Others can join \(open) only."
        case true?:
            let free = live.streams - live.channels.count
            return "Live TV: \(free) of \(live.streams) streams free, so another channel can start."
        case nil:
            return nil
        }
    }
}

struct LiveBadge: View {
    var body: some View {
        Text("LIVE")
            .font(.caption2.weight(.heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(.red, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

// MARK: - Queue

struct QueueCard: View {
    let queue: Queue
    let stale: Bool

    var body: some View {
        Card("Downloads", systemImage: "arrow.down.circle.fill", stale: stale) {
            Text(summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ForEach(queue.items) { item in
                TitleLink(TitleDestination(app: item.app, arrId: item.arrId, media: item.media, title: item.title)) {
                    HStack(spacing: 12) {
                        PosterImage(path: item.poster)
                            .frame(width: 40, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            HStack {
                                if let subtitle = item.subtitle {
                                    Text(subtitle).lineLimit(1)
                                }
                                Spacer()
                                Text(status(item))
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .layoutPriority(1)
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            ProgressLine(value: item.progress, tint: item.app == "radarr" ? .orange : .blue)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var summary: String {
        var parts = ["\(queue.downloading) downloading"]
        if queue.importing > 0 { parts.append("\(queue.importing) importing") }
        let other = queue.total - queue.downloading - queue.importing
        if other > 0 { parts.append("\(other) waiting") }
        return parts.joined(separator: " · ")
    }

    private func status(_ item: QueueItem) -> String {
        if item.state == "importing" || item.state == "importPending" { return "Importing" }
        // As Activity says it.
        let percent = Format.wholePercent(item.progress)
        if let left = Format.timeLeft(item.timeLeft) { return "\(percent)% · \(left) left" }
        return "\(percent)%"
    }
}

// MARK: - Disk

struct DiskCard: View {
    let disk: Disk
    let stale: Bool

    private var tint: Color {
        switch disk.ratio {
        case ..<0.75: .green
        case ..<0.9: .orange
        default: .red
        }
    }

    var body: some View {
        Card("Disk", systemImage: "internaldrive.fill", stale: stale) {
            HStack(spacing: 20) {
                Ring(value: disk.ratio, tint: tint, lineWidth: 12) {
                    Text(Format.percent(disk.ratio))
                        .font(.system(.headline, design: .rounded).weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(20)
                }
                .frame(width: 96, height: 96)
                VStack(alignment: .leading, spacing: 6) {
                    StatTile(value: Format.bytes(disk.freeBytes), label: "free")
                    Text("\(Format.bytes(disk.usedBytes)) of \(Format.bytes(disk.limitBytes)) used")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// A circular gauge that animates to its value.
struct Ring<Label: View>: View {
    let value: Double
    let tint: Color
    let lineWidth: CGFloat
    let label: Label

    @State private var shown = 0.0

    init(value: Double, tint: Color = .accentColor, lineWidth: CGFloat = 10, @ViewBuilder label: () -> Label) {
        self.value = value
        self.tint = tint
        self.lineWidth = lineWidth
        self.label = label()
    }

    var body: some View {
        ZStack {
            // A stroke is drawn half outside its circle: keep it in the frame.
            Group {
                Circle()
                    .stroke(.quaternary, lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: shown)
                    .stroke(tint.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(lineWidth / 2)
            label
        }
        .onAppear {
            withAnimation(.spring(duration: 1.0)) { shown = min(max(value, 0), 1) }
        }
        .onChange(of: value) { _, new in
            withAnimation(.spring(duration: 0.6)) { shown = min(max(new, 0), 1) }
        }
    }
}

// MARK: - Recently added

struct RecentlyAddedCard: View {
    let items: [RecentItem]
    let stale: Bool

    var body: some View {
        Card("Recently added", systemImage: "sparkles", stale: stale) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        TitleLink(TitleDestination(media: item.media, title: item.title)) {
                            VStack(alignment: .leading, spacing: 4) {
                                PosterImage(path: item.poster, symbol: item.kind == "movie" ? "film" : "tv")
                                    .frame(width: 104, height: 156)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                Text(item.title)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text(item.subtitle ?? item.added.formatted(.relative(presentation: .named)))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 104)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            // Scroll edge to edge inside the card, starting in line with the title,
            // and clip at the card's sides rather than drawing past them.
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .padding(.horizontal, -16)
        }
    }
}
