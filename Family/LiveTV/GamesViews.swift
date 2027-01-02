import SwiftUI
import TreasurrKit

/// Games: what's on now as cards to watch, then what comes later to reserve.
struct LiveGames: View {
    let model: FamilyWatchModel
    let reservations: ReservationsModel

    @Environment(FamilyAppModel.self) private var app
    /// "" for every sport.
    @State private var sport = ""
    @State private var all = false
    @State private var picked: LiveGame?

    private static let short = 8

    init(model: FamilyWatchModel, reservations: ReservationsModel) {
        self.model = model
        self.reservations = reservations
    }

    /// Every sport again once the picked one has no games left.
    private var wanted: String? { model.sports.contains(sport) ? sport : nil }

    var body: some View {
        let games = model.leagues(wanted).flatMap(\.games)
        let live = games.filter(model.isLive)
        let later = games.filter { !model.isLive($0) }.sorted { $0.start < $1.start }
        VStack(alignment: .leading, spacing: 28) {
            if live.isEmpty {
                LookHeading("No games right now") { sports }
            } else {
                LookSection("On now") {
                    ForEach(live) { game in
                        LiveGameCard(game: game, model: model)
                    }
                } trailing: { sports }
            }
            if !later.isEmpty {
                LookSection("Later") {
                    RowsCard(all ? later : Array(later.prefix(Self.short))) { game in
                        LaterGameRow(game: game, channel: model.channel(of: game)?.name, reservations: reservations) {
                            picked = game
                        }
                    }
                    if !all, later.count > Self.short {
                        Button("Show all \(later.count)") {
                            withAnimation(.smooth(duration: 0.25)) { all = true }
                        }
                        .buttonStyle(.quiet)
                    }
                }
            }
        }
        .confirmationDialog(
            "Reserve Live TV for \(picked?.name ?? "this")?",
            isPresented: Binding { picked != nil } set: { if !$0 { picked = nil } },
            titleVisibility: .visible, presenting: picked
        ) { game in
            Button("Reserve") {
                Task {
                    guard let channel = model.channel(of: game) else { return }
                    // The tab says how it went.
                    _ = await reservations.reserve(game.programme, on: channel, app)
                }
            }
        } message: { _ in
            Text("Others can still watch this channel then, but no other one. Start watching within 15 minutes, or it opens up for everyone.")
        }
    }

    @ViewBuilder private var sports: some View {
        if model.sports.count > 1 {
            Menu {
                Picker("Sport", selection: $sport) {
                    Text("All sports").tag("")
                    ForEach(model.sports, id: \.self) { name in
                        Label(name.capitalized, systemImage: Self.symbol(name)).tag(name)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(wanted?.capitalized ?? "All sports")
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
                .frame(minHeight: 44)
            }
        }
    }

    static func symbol(_ sport: String) -> String {
        switch sport {
        case "basketball": "basketball.fill"
        case "football": "football.fill"
        case "hockey": "hockey.puck.fill"
        case "baseball": "baseball.fill"
        case "soccer": "soccerball"
        case "tennis": "tennisball.fill"
        case "golf": "figure.golf"
        case "racing": "flag.checkered"
        case "fighting": "figure.boxing"
        case "darts": "target"
        case "cricket": "cricket.ball.fill"
        case "rugby": "figure.rugby"
        default: "sportscourt.fill"
        }
    }
}

/// A game that's on. The whole card plays it.
private struct LiveGameCard: View {
    let game: LiveGame
    let model: FamilyWatchModel

    @Environment(FamilyAppModel.self) private var app

    init(game: LiveGame, model: FamilyWatchModel) {
        self.game = game
        self.model = model
    }

    var body: some View {
        let channel = model.channel(of: game)
        let can = channel.map(model.canWatch) ?? false
        Button {
            guard let channel else { return }
            Task { await model.watch(channel, app) }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: LiveGames.symbol(game.sport))
                    Text("\(game.league) · until \(game.end.formatted(date: .omitted, time: .shortened))")
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(Look.quiet)
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let teams = game.teams, teams.count == 2 {
                            Text(teams[0])
                            Text(teams[1])
                        } else {
                            Text(game.title)
                            if let venue = game.venue {
                                Text(venue)
                                    .font(.callout)
                                    .foregroundStyle(Look.quiet)
                            }
                        }
                    }
                    .font(.look(.title2))
                    Spacer(minLength: 0)
                    Label("Watch", systemImage: can ? "play.fill" : "lock.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(can ? Color.white : Look.quiet)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 40)
                        .background(can ? Look.plum : Look.fill, in: Capsule())
                        .fixedSize()
                }
                HStack(spacing: 6) {
                    Text(channel?.name ?? "")
                        .foregroundStyle(Look.quiet)
                    if let channel, model.isOn(channel) {
                        Text("On now, you can join")
                            .foregroundStyle(Look.good)
                    }
                }
                .font(.footnote.weight(.medium))
            }
            .multilineTextAlignment(.leading)
            .lookCard()
        }
        .buttonStyle(.press)
        .disabled(!can)
        .accessibilityElement(children: .combine)
        .accessibilityHint(can ? "Plays this game" : "Can't play while someone else is watching")
    }
}

private struct LaterGameRow: View {
    let game: LiveGame
    let channel: String?
    let reservations: ReservationsModel
    let onReserve: () -> Void

    init(game: LiveGame, channel: String?, reservations: ReservationsModel, onReserve: @escaping () -> Void) {
        self.game = game
        self.channel = channel
        self.reservations = reservations
        self.onReserve = onReserve
    }

    var body: some View {
        let refusal = reservations.refusal(game.programme)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(game.name)
                    .font(.look(.headline))
                Text([when, game.league, channel].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                if let refusal {
                    Text(refusal)
                        .font(.footnote)
                        .foregroundStyle(Look.warn)
                }
            }
            Spacer(minLength: 0)
            if refusal == nil {
                Button("Reserve", action: onReserve)
                    .buttonStyle(.quietSmall)
                    .fixedSize()
                    .disabled(reservations.working)
                    .accessibilityLabel("Reserve Live TV for \(game.name)")
            }
        }
    }

    private var when: String {
        let time = game.start.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(game.start)
            ? time : "\(game.start.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }
}
