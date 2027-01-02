import SwiftUI
import TreasurrKit

/// Stats → Recently watched: who finished what, newest first, by day. A play shows up
/// a few minutes after it stops; what's playing right now is on Home.
struct WatchedList: View {
    @State private var model = PlaysModel()

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    init() {}

    var body: some View {
        Page {
            if let error = model.error {
                LookNotice(error.localizedDescription)
            }
            if model.days.isEmpty, model.error == nil {
                if model.unavailable {
                    LookEmpty("Not on the gateway yet", "Recently watched needs the latest gateway on the server.")
                } else if model.loaded {
                    LookEmpty("Nothing watched lately", "Plays show up here a few minutes after they finish.")
                } else {
                    LoadingPage()
                }
            }
            ForEach(model.days) { day in
                LookSection(Self.dayTitle(day.day)) {
                    RowsCard(day.plays) { play in
                        TitleLink(TitleDestination(media: play.media, title: play.title)) {
                            PlayRow(play: play)
                        }
                        .buttonStyle(.press)
                    }
                } trailing: {
                    if model.stale, day == model.days.first { StaleBadge() }
                }
            }
        }
        .navigationTitle("Recently watched")
        .refreshable { await model.refresh(app) }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await model.refresh(app)
                // Served from the gateway's cache, and plays only land every
                // few minutes, so once a minute is plenty.
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// "Today", "Yesterday", a weekday for the last week, then a date.
    static func dayTitle(_ day: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(day, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let daysAgo = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: now)).day ?? .max
        if daysAgo < 7 {
            return day.formatted(.dateTime.weekday(.wide))
        }
        return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

struct PlayRow: View {
    let play: RecentPlay

    private var symbol: String {
        switch play.kind {
        case "movie": "film"
        case "episode": "tv"
        default: "play.rectangle"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            LookPoster(play.poster, symbol: symbol, width: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(play.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let subtitle = play.subtitle.nonEmpty {
                    Text(subtitle)
                        .font(.footnote)
                        .lineLimit(1)
                }
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "viewer1 · 7:00 PM · 45 min"
    private var detail: String {
        let time = play.start.formatted(date: .omitted, time: .shortened)
        return "\(play.user) · \(time) · \(Format.hours(Double(play.minutes) / 60))"
    }
}
