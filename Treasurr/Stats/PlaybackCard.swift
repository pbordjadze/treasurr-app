import Charts
import SwiftUI
import TreasurrKit

/// How things were played: direct play costs the box nothing, transcoding costs
/// CPU on a shared host. Sampled by the gateway from live sessions.
struct PlaybackCard: View {
    let playback: PlaybackStats
    let stale: Bool

    private var totals: PlaybackTotals { playback.totals }

    var body: some View {
        Card("How it played", systemImage: "bolt.fill", stale: stale) {
            if totals.totalHours <= 0 {
                Label("Counting starts with the next thing anyone plays. The gateway began sampling on Oct 5, 2026.",
                      systemImage: "chart.bar.doc.horizontal")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                summary
                chart
                details
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Format.percent(1 - totals.transcodeShare))
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .contentTransition(.numericText())
                Text("played without transcoding")
                    .foregroundStyle(.secondary)
            }
            if totals.transcodeHours > 0 {
                Text("\(Format.hours(totals.transcodeHours)) transcoded, \(Format.hours(totals.videoTranscodeHours)) of it re-encoding video")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(playback.days) { day in
                BarMark(x: .value("Day", day.date, unit: .day), y: .value("Hours", day.directPlay))
                    .foregroundStyle(by: .value("Method", "Direct play"))
                BarMark(x: .value("Day", day.date, unit: .day), y: .value("Hours", day.directStream))
                    .foregroundStyle(by: .value("Method", "Direct stream"))
                BarMark(x: .value("Day", day.date, unit: .day), y: .value("Hours", day.transcode))
                    .foregroundStyle(by: .value("Method", "Transcode"))
            }
        }
        .chartForegroundStyleScale([
            "Direct play": Color.green,
            "Direct stream": Color.teal,
            "Transcode": Color.orange,
        ])
        .chartLegend(position: .bottom)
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
        .frame(height: 170)
    }

    @ViewBuilder
    private var details: some View {
        if !playback.reasons.isEmpty {
            SectionTitle("Why it transcoded")
            ForEach(playback.reasons) { reason in
                ValueRow(label: reason.label, value: Format.hours(reason.hours))
            }
        }
        if playback.clients.contains(where: { $0.transcodeHours > 0 }) {
            SectionTitle("By app")
            ForEach(playback.clients) { client in
                ValueRow(
                    label: client.client,
                    value: client.transcodeHours > 0
                        ? "\(Format.hours(client.hours)), \(Format.hours(client.transcodeHours)) transcoded"
                        : Format.hours(client.hours))
            }
        }
        if !playback.titles.isEmpty {
            SectionTitle("Transcoded most")
            ForEach(playback.titles.prefix(5)) { title in
                ValueRow(label: title.title, value: Format.hours(title.hours))
            }
        }
    }
}

private struct SectionTitle: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .padding(.top, 4)
    }
}

private struct ValueRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .lineLimit(1)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .font(.subheadline)
    }
}

/// "Direct play" / "Transcoding · subtitles burned in" on a Now Watching row.
struct PlayMethodBadge: View {
    let method: String?
    let reasons: [String]

    var body: some View {
        if let style = Self.style(for: method) {
            HStack(spacing: 4) {
                Image(systemName: style.symbol)
                Text(reasons.isEmpty ? style.text : "\(style.text) · \(reasons.joined(separator: ", "))")
                    .lineLimit(1)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(style.color)
        }
    }

    static func style(for method: String?) -> (text: String, symbol: String, color: Color)? {
        switch method ?? "" {
        case "directPlay":
            return (text: "Direct play", symbol: "bolt.fill", color: Color.green)
        case "directStream":
            return (text: "Direct stream", symbol: "arrow.triangle.2.circlepath", color: Color.teal)
        case "transcode":
            return (text: "Transcoding", symbol: "flame.fill", color: Color.orange)
        default:
            return nil
        }
    }
}
