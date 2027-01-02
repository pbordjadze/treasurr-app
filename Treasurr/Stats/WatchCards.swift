import Charts
import SwiftUI
import TreasurrKit

// MARK: - Watch time

struct WatchCard: View {
    let envelope: Envelope<WatchSeries>

    private var watch: WatchSeries { envelope.data }

    private var bestDay: Point? {
        guard let best = watch.days.max(by: { $0.y < $1.y }), best.y > 0 else { return nil }
        return best
    }

    var body: some View {
        Card("Watch time", stale: envelope.stale) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Format.hours(watch.totalHours))
                    .font(.look(.largeTitle))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Text("\(Format.count(watch.plays)) \(watch.plays == 1 ? "play" : "plays")")
                    .foregroundStyle(Look.quiet)
                    .lineLimit(1)
                Spacer()
                if let bestDay {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("Best day")
                            .font(.caption)
                            .foregroundStyle(Look.quiet)
                        Text(Format.hours(bestDay.y))
                            .font(.subheadline.weight(.bold))
                    }
                }
            }
            Chart(watch.days) { point in
                BarMark(
                    x: .value("Day", point.date, unit: .day),
                    y: .value("Hours", point.y)
                )
                .foregroundStyle(Look.accent)
                .cornerRadius(2)
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let hours = value.as(Double.self) {
                            Text(HoursAxis.label(hours))
                        }
                    }
                }
            }
            .frame(height: 180)
            .animation(.easeInOut, value: watch.days)
        }
    }
}

/// Hour-axis labels: "0", "30 min", "1 h", "1.5 h", never "0h 0h 1h".
enum HoursAxis {
    static func label(_ hours: Double) -> String {
        hours <= 0 ? "0" : Format.hours(hours)
    }
}

// MARK: - Streak

struct StreakCard: View {
    let streaks: Streaks
    let stale: Bool

    @State private var celebrating = false
    /// The longest streak already celebrated, so each new record gets confetti once.
    @AppStorage("celebratedStreak") private var celebrated = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(streaks: Streaks, stale: Bool) {
        self.streaks = streaks
        self.stale = stale
    }

    private var isRecord: Bool {
        streaks.current >= 2 && streaks.current >= streaks.longest
    }

    var body: some View {
        Card(stale: stale) {
            HStack(spacing: 16) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Look.accent)
                    // Only when the streak changes, not every time the card scrolls into view.
                    .symbolEffect(.bounce, value: streaks.current)
                VStack(alignment: .leading, spacing: 2) {
                    Text(streaks.current == 0 ? "No streak yet"
                         : streaks.current == 1 ? "1-day streak" : "\(streaks.current)-day streak")
                        .font(.title2.weight(.bold))
                    Text(todayLine)
                        .font(.subheadline)
                        .foregroundStyle(Look.quiet)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("\(streaks.longest)")
                        .font(.look(.title2))
                    Text("longest")
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                }
            }
            if isRecord {
                HStack(spacing: 6) {
                    Sparkle().fill(Look.gold).frame(width: 13, height: 13)
                    Text("New record!")
                }
                .font(.look(.headline))
            } else if let longestRange {
                Text("Longest streak: \(longestRange)")
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
            }
        }
        .overlay {
            if celebrating {
                ConfettiBurst()
            }
        }
        .task(id: streaks.current) {
            guard isRecord, streaks.current > celebrated, !reduceMotion else { return }
            celebrated = streaks.current
            celebrating = true
            try? await Task.sleep(for: .seconds(3.5))
            celebrating = false
        }
    }

    private var todayLine: String {
        if streaks.watchedToday { return "Watched today" }
        if streaks.current == 0 { return "Watch \(streaks.minMinutes) min today to start one" }
        return "Watch \(streaks.minMinutes) min today to keep it going"
    }

    private var longestRange: String? {
        guard let start = streaks.longestStart.flatMap(GatewayDay.parse),
              let end = streaks.longestEnd.flatMap(GatewayDay.parse)
        else { return nil }
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return "\(start.formatted(style)) – \(end.formatted(style))"
    }
}

/// A short burst of confetti that falls and fades within its frame.
struct ConfettiBurst: View {
    @State private var pieces = ConfettiPiece.burst(70)
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSince(start)
                for piece in pieces {
                    let x = size.width * piece.x + piece.vx * t
                    let y = size.height * 0.45 + piece.vy * t + 450 * t * t
                    guard y < size.height + 20 else { continue }
                    var paper = context
                    paper.opacity = max(0, 1 - t / 3)
                    paper.translateBy(x: x, y: y)
                    paper.rotate(by: .degrees(piece.spin * t))
                    let rect = CGRect(x: -piece.size / 2, y: -piece.size / 4, width: piece.size, height: piece.size / 2)
                    paper.fill(Path(rect), with: .color(piece.color))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct ConfettiPiece {
    let x: Double
    let vx: Double
    let vy: Double
    let spin: Double
    let size: Double
    let color: Color

    static func burst(_ count: Int) -> [ConfettiPiece] {
        let colors: [Color] = [Look.gold, Look.accent, Look.plum, Look.soft]
        return (0..<count).map { _ in
            ConfettiPiece(
                x: Double.random(in: 0.15...0.85),
                vx: Double.random(in: -140...140),
                vy: Double.random(in: -480 ... -200),
                spin: Double.random(in: -540...540),
                size: Double.random(in: 6...11),
                color: colors.randomElement() ?? Look.accent)
        }
    }
}

// MARK: - Heatmap

/// Weekday × hour, like a contribution graph.
struct HeatmapCard: View {
    let heatmap: Heatmap
    let stale: Bool

    /// Room for "Wed", growing with the text size.
    @ScaledMetric(relativeTo: .caption2) private var labelWidth: CGFloat = 30

    init(heatmap: Heatmap, stale: Bool) {
        self.heatmap = heatmap
        self.stale = stale
    }

    var body: some View {
        Card("When we watch", stale: stale) {
            if let peak {
                Text("Busiest: \(peak)")
                    .font(.subheadline)
                    .foregroundStyle(Look.quiet)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(heatmap.hours.indices, id: \.self) { row in
                    HStack(spacing: 2) {
                        Text(rowLabel(row))
                            .font(.caption)
                            .foregroundStyle(Look.quiet)
                            .lineLimit(1)
                            .frame(width: labelWidth, alignment: .leading)
                        ForEach(heatmap.hours[row].indices, id: \.self) { hour in
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(Look.accent.opacity(opacity(heatmap.hours[row][hour])))
                                .aspectRatio(1, contentMode: .fit)
                        }
                    }
                }
                HStack(spacing: 2) {
                    Color.clear.frame(width: labelWidth, height: 1)
                    ForEach(0..<24, id: \.self) { hour in
                        Color.clear
                            .frame(maxWidth: .infinity)
                            .frame(height: 12)
                            .overlay(alignment: .leading) {
                                if hour % 6 == 0 {
                                    Text(Self.hourLabel(hour))
                                        .font(.caption)
                                        .foregroundStyle(Look.quiet)
                                        .fixedSize()
                                }
                            }
                    }
                }
            }
            // The grid as one sentence for VoiceOver, not 168 squares.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(peak.map { "Busiest: \($0)" } ?? "No watching in this range")
        }
    }

    private func rowLabel(_ row: Int) -> String {
        heatmap.rows.indices.contains(row) ? heatmap.rows[row] : ""
    }

    private func opacity(_ value: Double) -> Double {
        let top = heatmap.maxValue
        guard top > 0, value > 0 else { return 0.07 }
        return 0.18 + 0.82 * min(value / top, 1)
    }

    static func hourLabel(_ hour: Int) -> String {
        switch hour {
        case 0: "12a"
        case 12: "12p"
        case 1..<12: "\(hour)a"
        default: "\(hour - 12)p"
        }
    }

    private var peak: String? {
        var best: (row: Int, hour: Int, value: Double)?
        for row in heatmap.hours.indices {
            for hour in heatmap.hours[row].indices where heatmap.hours[row][hour] > (best?.value ?? 0) {
                best = (row, hour, heatmap.hours[row][hour])
            }
        }
        guard let best else { return nil }
        return "\(rowLabel(best.row)) around \(Self.hourLabel(best.hour))"
    }
}

// MARK: - Top lists

struct TopListCard: View {
    let title: String
    let systemImage: String
    let items: [Ranked]
    let stale: Bool

    var body: some View {
        Card(title, stale: stale) {
            if items.isEmpty {
                Text("Nothing watched in this range.")
                    .font(.subheadline)
                    .foregroundStyle(Look.quiet)
            } else {
                let top = Array(items.prefix(5))
                let maxHours = items.map(\.hours).max() ?? 1
                ForEach(top.indices, id: \.self) { index in
                    TitleLink(TitleDestination(media: top[index].media, title: top[index].title)) {
                        RankedRow(rank: index + 1, item: top[index], maxHours: maxHours, symbol: systemImage)
                    }
                    .buttonStyle(.press)
                }
                if items.count > top.count {
                    NavigationLink {
                        RankedList(title: title, items: items, symbol: systemImage)
                    } label: {
                        Text("All \(items.count)")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
    }
}

struct RankedRow: View {
    let rank: Int
    let item: Ranked
    let maxHours: Double
    var symbol = "film"

    @ScaledMetric(relativeTo: .headline) private var rankWidth: CGFloat = 22

    init(rank: Int, item: Ranked, maxHours: Double, symbol: String = "film") {
        self.rank = rank
        self.item = item
        self.maxHours = maxHours
        self.symbol = symbol
    }

    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)")
                .font(.look(.headline))
                .foregroundStyle(rank == 1 ? Look.accent : Look.quiet)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: rankWidth)
            LookPoster(item.poster, symbol: symbol, width: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                ProgressLine(value: maxHours > 0 ? item.hours / maxHours : 0)
                Text("\(Format.hours(item.hours)) · \(Format.count(item.plays)) \(item.plays == 1 ? "play" : "plays")")
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
            }
        }
    }
}

struct RankedList: View {
    let title: String
    let items: [Ranked]
    let symbol: String

    var body: some View {
        let maxHours = items.map(\.hours).max() ?? 1
        LookList {
            ForEach(items.indices, id: \.self) { index in
                TitleLink(TitleDestination(media: items[index].media, title: items[index].title)) {
                    RankedRow(rank: index + 1, item: items[index], maxHours: maxHours, symbol: symbol)
                }
            }
        }
        .navigationTitle(title)
    }
}

// MARK: - Users

struct UsersCard: View {
    let users: [Ranked]
    let stale: Bool

    var body: some View {
        Card("Who watches", stale: stale) {
            Chart(users) { user in
                BarMark(
                    x: .value("Hours", user.hours),
                    y: .value("User", user.title)
                )
                .foregroundStyle(Look.accent)
                .cornerRadius(4)
                .annotation(position: .trailing) {
                    Text(Format.hours(user.hours))
                        .font(.caption)
                        .foregroundStyle(Look.quiet)
                }
            }
            .chartLegend(.hidden)
            .chartXAxis(.hidden)
            // Room past the longest bar for its label.
            .chartXScale(domain: 0...max((users.map(\.hours).max() ?? 0) * 1.3, 1))
            .frame(height: CGFloat(users.count) * 34 + 8)
        }
    }
}
