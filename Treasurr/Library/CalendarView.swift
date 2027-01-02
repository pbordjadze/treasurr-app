import SwiftUI
import TreasurrKit

/// Library → Calendar: movie releases and episodes by day.
struct LibraryCalendar: View {
    let model: ArrCalendarModel
    @Binding var section: LibrarySection

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    init(model: ArrCalendarModel, section: Binding<LibrarySection>) {
        self.model = model
        _section = section
    }

    var body: some View {
        Page {
            LibrarySwitch(section: $section)
            if let error = model.error {
                LookNotice(error.localizedDescription)
            }
            if model.loaded {
                Button("Earlier") { Task { await model.earlier(app) } }
                    .buttonStyle(.quietSmall)
                    .disabled(model.loading)
                    .frame(maxWidth: .infinity)
            }
            ForEach(model.days) { day in
                LookSection(heading(day.day)) {
                    RowsCard(day.entries) { entry in
                        NavigationLink(value: route(entry)) {
                            CalendarRow(entry: entry)
                        }
                        .buttonStyle(.press)
                    }
                }
            }
            if model.loading {
                LoadingPage()
            } else if model.loaded {
                VStack(spacing: 8) {
                    Button("Later") { Task { await model.later(app) } }
                        .buttonStyle(.quietSmall)
                    Text("Up to \(model.end.formatted(date: .abbreviated, time: .omitted)).")
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                CalendarMenu(model: model)
            }
        }
        .refreshable { await model.refresh(app) }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await model.refresh(app)
        }
    }

    private func route(_ entry: CalendarEntry) -> LibraryRoute? {
        switch entry.what {
        case .movie(let movie, _): LibraryRoute(.radarr, id: movie.id, title: movie.title)
        case .episode(let episode):
            (episode.seriesId ?? episode.series?.id).map { LibraryRoute(.sonarr, id: $0, title: entry.title) }
        }
    }

    private func heading(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInTomorrow(day) { return "Tomorrow" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

private struct CalendarMenu: View {
    let model: ArrCalendarModel

    init(model: ArrCalendarModel) {
        self.model = model
    }

    var body: some View {
        @Bindable var model = model
        Menu {
            Picker("Show", selection: $model.choices.show) {
                ForEach(CalendarChoices.Show.allCases) { Text($0.label).tag($0) }
            }
            Toggle("Monitored only", isOn: $model.choices.monitoredOnly)
            Toggle("Hide specials", isOn: $model.choices.hideSpecials)
            Toggle("Premieres and finales only", isOn: $model.choices.premieresAndFinales)
        } label: {
            Image(systemName: model.choices.isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel("Filter")
    }
}

private struct CalendarRow: View {
    let entry: CalendarEntry

    var body: some View {
        HStack(spacing: 12) {
            LookPoster(entry.poster, symbol: isMovie ? "film" : "tv", width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.look(.headline))
                    .lineLimit(1)
                Text(entry.subtitle)
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                    .lineLimit(1)
                if let badge = entry.badge {
                    Text(badge)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Look.accent)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                if entry.hasTime {
                    Text(entry.date.formatted(date: .omitted, time: .shortened))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Look.quiet)
                }
                if entry.hasFile {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Look.good)
                        .accessibilityLabel("Downloaded")
                } else if !entry.isMonitored {
                    Image(systemName: "bookmark.slash")
                        .foregroundStyle(Look.quiet)
                        .accessibilityLabel("Not monitored")
                }
            }
            .font(.footnote)
        }
    }

    private var isMovie: Bool {
        if case .movie = entry.what { true } else { false }
    }
}
