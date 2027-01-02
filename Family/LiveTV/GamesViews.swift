import SwiftUI
import TreasurrKit

/// What the Live TV tab lists.
enum LiveFilter: Hashable {
    case all
    case sport(String)
    case channels

    /// The sport whose games show: "" for every one, nil for no games.
    func sport(of sports: [String]) -> String? {
        switch self {
        case .all: ""
        case .sport(let sport): sports.contains(sport) ? sport : ""
        case .channels: nil
        }
    }
}

/// Square buttons: everything, each sport that has games, the channels.
struct LiveFilterPicker: View {
    let sports: [String]
    @Binding var shows: LiveFilter

    init(sports: [String], shows: Binding<LiveFilter>) {
        self.sports = sports
        self._shows = shows
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
            button(.all, "All", "square.grid.2x2.fill")
            ForEach(sports, id: \.self) { sport in
                button(.sport(sport), sport.capitalized, Self.symbol(sport))
            }
            button(.channels, "Channels", "tv")
        }
    }

    private func button(_ filter: LiveFilter, _ name: String, _ symbol: String) -> some View {
        let on = shows == filter
        return Button {
            withAnimation(.smooth(duration: 0.25)) { shows = filter }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.title3)
                    .accessibilityHidden(true)
                Text(name)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 72)
            .padding(.horizontal, 4)
            .background(on ? LiveTheme.steel : LiveTheme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? LiveTheme.accent : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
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

/// A league and its games. Tap one that's on to watch it, a later one to
/// reserve Live TV for it.
struct LeagueCard: View {
    let league: LiveLeague
    let model: FamilyWatchModel
    let reservations: ReservationsModel

    @Environment(FamilyAppModel.self) private var app
    @State private var all = false
    @State private var picked: LiveGame?
    /// Room for "10:30 PM" on one line, growing with the text size.
    @ScaledMetric(relativeTo: .callout) private var timeWidth: CGFloat = 76

    private static let short = 4

    init(league: LiveLeague, model: FamilyWatchModel, reservations: ReservationsModel) {
        self.league = league
        self.model = model
        self.reservations = reservations
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(league.name)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(LiveTheme.steel)
                .accessibilityAddTraits(.isHeader)
            ForEach(all ? league.games : Array(league.games.prefix(Self.short))) { game in
                row(game)
                Divider()
                    .overlay(LiveTheme.background)
            }
            if !all, league.games.count > Self.short {
                Button("Show all \(league.games.count)") {
                    withAnimation(.smooth(duration: 0.25)) { all = true }
                }
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
        }
        .background(LiveTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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

    @ViewBuilder private func row(_ game: LiveGame) -> some View {
        let channel = model.channel(of: game)
        let live = model.isLive(game)
        let refusal = live ? nil : reservations.refusal(game.programme)
        let can = live ? channel.map(model.canWatch) ?? false : refusal == nil && !reservations.working
        Button {
            if !live {
                picked = game
            } else if let channel {
                Task { await model.watch(channel, app) }
            }
        } label: {
            HStack(spacing: 12) {
                when(game, live)
                    .frame(width: timeWidth, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    if let teams = game.teams, teams.count == 2 {
                        Text(teams[0])
                        Text(teams[1])
                    } else {
                        Text(game.title)
                        if let venue = game.venue {
                            Text(venue)
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    Text(channel?.name ?? "")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.7))
                    if let refusal {
                        Text(refusal)
                            .font(.callout)
                            .foregroundStyle(Theme.gold)
                    } else if live, let channel, model.isOn(channel) {
                        Text("On now, you can join")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(Theme.mint)
                    }
                }
                .font(.headline)
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: !can ? "lock.fill" : live ? "play.circle.fill" : "calendar.badge.plus")
                    .font(.title2)
                    .foregroundStyle(can ? LiveTheme.accent : .white.opacity(0.7))
                    .accessibilityHidden(true)
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!can)
        .opacity(can ? 1 : 0.55)
        .accessibilityElement(children: .combine)
        .accessibilityHint(!can ? "" : live ? "Plays this game" : "Reserves Live TV for this game")
    }

    @ViewBuilder private func when(_ game: LiveGame, _ live: Bool) -> some View {
        if live {
            Text("LIVE")
                .font(.footnote.weight(.heavy))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(LiveTheme.live, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            VStack(alignment: .leading, spacing: 1) {
                if !Calendar.current.isDateInToday(game.start) {
                    Text(game.start.formatted(.dateTime.weekday(.abbreviated)))
                }
                Text(game.start.formatted(date: .omitted, time: .shortened))
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(LiveTheme.accent)
        }
    }
}
