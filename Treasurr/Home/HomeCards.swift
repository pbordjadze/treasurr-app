import SwiftUI
import TreasurrKit

// MARK: - Services

/// The night sky says how the server is. Tap it for every service.
struct ServicesCard: View {
    let dashboard: Dashboard

    private var down: [ServiceStatus] { dashboard.downServices }

    private var title: String {
        // No monitors reported yet: neither good nor bad news.
        if dashboard.servicesTotal == 0 { return "No word yet" }
        // The count can know of one the list doesn't name.
        let count = max(down.count, dashboard.servicesTotal - dashboard.servicesUp)
        switch count {
        case 0: return "All is well"
        case 1: return "\(down.first?.name ?? "One service") is down"
        default: return "\(count) services are down"
        }
    }

    var body: some View {
        NavigationLink {
            ServicesList(services: dashboard.services)
        } label: {
            NightCard {
                Text(title)
                    .font(.look(.title))
                    .padding(.trailing, 72)
                Text(dashboard.servicesTotal == 0
                    ? "Uptime Kuma hasn't reported" : "\(dashboard.servicesUp) of \(dashboard.servicesTotal) services up")
                    .font(.callout)
                    .padding(.trailing, 72)
                ForEach(down) { service in
                    HStack {
                        Text(service.name).fontWeight(.semibold)
                        Spacer()
                        if let since = service.since {
                            Text(since, format: .relative(presentation: .named))
                        }
                    }
                    .font(.footnote)
                    .lineLimit(1)
                    .padding(.top, 4)
                }
                if dashboard.isStale("services") {
                    Text("This may be out of date.").font(.footnote)
                }
            }
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(.press)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows every service")
    }
}

struct StatusDot: View {
    let service: ServiceStatus
    var size: CGFloat = 8

    var color: Color {
        switch service.status {
        case "up": Look.good
        case "down": Look.bad
        case "maintenance": Look.accent
        default: Look.warn
        }
    }

    var body: some View {
        Circle()
            .fill(color)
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
        LookList { ForEach(sorted) { service in
            HStack(spacing: 12) {
                StatusDot(service: service, size: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(service.name)
                    Text(service.since.map { "\(service.status.capitalized) · \($0.formatted(.relative(presentation: .named)))" }
                         ?? service.status.capitalized)
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if let uptime = service.uptime7d {
                        Text(Format.percent(uptime))
                            .font(.subheadline.monospacedDigit())
                        Text("7 days")
                            .font(.caption)
                            .foregroundStyle(Look.quiet)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        } }
        .navigationTitle("Services")
    }
}

// MARK: - Disk and stats

struct DiskCard: View {
    let disk: Disk
    let stale: Bool

    private var tint: Color {
        switch disk.ratio {
        case ..<0.75: Look.accent
        case ..<0.9: Look.warn
        default: Look.bad
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            LookRing(disk.ratio, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Format.bytes(disk.freeBytes)) free")
                    .font(.look(.headline))
                Text(stale ? "Out of date" : "of \(Format.bytes(disk.limitBytes))")
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
            }
            .lineLimit(2)
            .minimumScaleFactor(0.8)
        }
        .frame(minHeight: 48, maxHeight: .infinity)
        .lookCard(14)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Disk")
        .accessibilityValue("\(Format.bytes(disk.freeBytes)) free of \(Format.bytes(disk.limitBytes))")
    }
}

struct StatsTile: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "chart.bar.fill")
                .font(.title2)
                .foregroundStyle(Look.accent)
                .frame(width: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Stats").font(.look(.headline))
                Text("Who watches what")
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
            }
            .multilineTextAlignment(.leading)
        }
        .frame(minHeight: 48, maxHeight: .infinity)
        .lookCard(14)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Streams

struct StreamsSection: View {
    let streams: [NowPlaying]
    let liveTV: LiveTVNow?
    let stale: Bool

    var body: some View {
        LookSection("Watching now") {
            RowsCard(streams) { row($0) }
            if let liveTV, let line = Self.liveLine(liveTV) {
                Text(line)
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
            }
        } trailing: {
            if stale { StaleBadge() }
        }
    }

    private func row(_ stream: NowPlaying) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if stream.live == nil {
                LookPoster(stream.poster, symbol: "tv", width: 46)
            } else {
                LogoTile(stream.poster, width: 46)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(stream.title)
                    .font(.look(.headline))
                    .lineLimit(2)
                if let subtitle = stream.subtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    if stream.paused { Image(systemName: "pause.fill").accessibilityLabel("Paused") }
                    Text("\(stream.user) · \(stream.device)")
                        .lineLimit(1)
                    if let end = stream.live?.end {
                        Spacer()
                        Text("until \(end, format: .dateTime.hour().minute())")
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
                .font(.footnote)
                .foregroundStyle(Look.quiet)
                PlayMethodBadge(method: stream.playMethod, reasons: stream.transcodeReasons)
                if stream.live == nil || stream.live?.end != nil {
                    ProgressLine(value: stream.progress, tint: stream.paused ? .gray : Look.accent)
                }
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

// MARK: - Downloads

struct DownloadsSection: View {
    let transfer: Transfer?
    let queue: Queue?
    let stale: Bool
    let onOpen: () -> Void

    private var items: [QueueItem] { queue?.items ?? [] }

    var body: some View {
        LookSection("Downloads") {
            VStack(alignment: .leading, spacing: 4) {
                if let transfer {
                    HStack(spacing: 20) {
                        speed("arrow.down", transfer.downBps, "Downloading at")
                        speed("arrow.up", transfer.upBps, "Uploading at")
                    }
                } else {
                    // Not "0 B/s", which would look like a quiet box.
                    Text("No speeds from qBittorrent yet.")
                }
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
            }
            .lookCard()
            if !items.isEmpty {
                RowsCard(items) { item in
                    TitleLink(TitleDestination(app: item.app, arrId: item.arrId, media: item.media, title: item.title)) {
                        row(item)
                    }
                    .buttonStyle(.press)
                }
            }
        } trailing: {
            HStack(spacing: 12) {
                if stale { StaleBadge() }
                Button("See all", action: onOpen)
                    .frame(minHeight: 44)
                    .accessibilityLabel("See all downloads")
            }
        }
    }

    private func speed(_ symbol: String, _ bytes: Int64, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(.footnote.weight(.bold))
                .foregroundStyle(Look.accent)
            Text(Format.speed(bytes))
                .font(.look(.title3))
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.default, value: bytes)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(Format.speed(bytes))")
    }

    private func row(_ item: QueueItem) -> some View {
        HStack(spacing: 12) {
            LookRing(item.progress)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.look(.headline))
                    .lineLimit(1)
                Text([item.subtitle, status(item)].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var summary: String {
        var parts: [String] = []
        if let queue, queue.total > 0 {
            parts.append("\(queue.downloading) downloading")
            if queue.importing > 0 { parts.append("\(queue.importing) importing") }
            let other = queue.total - queue.downloading - queue.importing
            if other > 0 { parts.append("\(other) waiting") }
        } else {
            parts.append("Nothing on its way")
        }
        if let transfer {
            parts.append("\(Format.count(transfer.active)) active \(transfer.active == 1 ? "torrent" : "torrents")")
        }
        return parts.joined(separator: " · ")
    }

    private func status(_ item: QueueItem) -> String? {
        if item.state == "importing" || item.state == "importPending" { return "Importing" }
        return Format.timeLeft(item.timeLeft).map { "\($0) left" }
    }
}

// MARK: - Just arrived

struct RecentlyAddedSection: View {
    let items: [RecentItem]
    let stale: Bool

    @ScaledMetric(relativeTo: .footnote) private var scaled: CGFloat = 108
    private var width: CGFloat { min(scaled, 160) }

    init(items: [RecentItem], stale: Bool) {
        self.items = items
        self.stale = stale
    }

    var body: some View {
        LookSection("Just arrived") {
            Shelf {
                ForEach(items) { item in
                    TitleLink(TitleDestination(media: item.media, title: item.title)) {
                        VStack(alignment: .leading, spacing: 3) {
                            LookPoster(item.poster, symbol: item.kind == "movie" ? "film" : "tv", width: width)
                                .padding(.bottom, 3)
                            Text(item.title)
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1)
                            Text(item.subtitle ?? item.added.formatted(.relative(presentation: .named)))
                                .font(.footnote)
                                .foregroundStyle(Look.quiet)
                                .lineLimit(1)
                        }
                        .frame(width: width, alignment: .leading)
                    }
                    .buttonStyle(.press)
                }
            }
        } trailing: {
            if stale { StaleBadge() }
        }
    }
}
