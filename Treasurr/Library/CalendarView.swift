import SwiftUI
import TreasurrKit

/// Library → Calendar: movie releases and episodes by day.
struct LibraryCalendar: View {
    let model: ArrCalendarModel

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    init(model: ArrCalendarModel) {
        self.model = model
    }

    var body: some View {
        List {
            if app.needsRepair {
                ListRepairBanner()
            }
            if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            }
            if model.loaded {
                Section {
                    Button("Earlier") { Task { await model.earlier(app) } }
                        .disabled(model.loading)
                }
            }
            ForEach(model.days) { day in
                Section {
                    ForEach(day.entries) { entry in
                        NavigationLink(value: route(entry)) {
                            CalendarRow(entry: entry)
                        }
                    }
                } header: {
                    Text(heading(day.day))
                        .foregroundStyle(Calendar.current.isDateInToday(day.day) ? Color.accentColor : Color.secondary)
                }
            }
            Section {
                if model.loading {
                    LoadingRow()
                } else if model.loaded {
                    Button("Later") { Task { await model.later(app) } }
                }
            } footer: {
                if model.loaded {
                    Text("Up to \(model.end.formatted(date: .abbreviated, time: .omitted)).")
                }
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
            PosterImage(path: entry.poster, symbol: isMovie ? "film" : "tv")
                .frame(width: 36, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(entry.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let badge = entry.badge {
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.purple)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                if entry.hasTime {
                    Text(entry.date.formatted(date: .omitted, time: .shortened))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if entry.hasFile {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel("Downloaded")
                } else if !entry.isMonitored {
                    Image(systemName: "bookmark.slash")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Not monitored")
                }
            }
            .font(.caption)
        }
    }

    private var isMovie: Bool {
        if case .movie = entry.what { true } else { false }
    }
}
