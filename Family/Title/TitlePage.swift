import SwiftUI
import TreasurrKit

/// A title's page: watch it if it's here, request it if not, and stay to see
/// it arrive.
struct TitlePage: View {
    let home: FamilyHomeModel
    let share: FamilyShareModel
    let suggest: FamilySuggestModel
    let onOpen: (FamilyTitle) -> Void
    let onAsked: (FamilyRequest) -> Void

    @Environment(FamilyAppModel.self) private var app
    @Environment(FamilyPlayModel.self) private var play
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @State private var model: FamilyTitleModel
    @State private var choosingSeasons = false
    @State private var sending = false
    @State private var similar = FamilySimilarModel()
    @State private var toWatch = FamilyToWatchModel()

    init(title: FamilyTitle, home: FamilyHomeModel, share: FamilyShareModel, suggest: FamilySuggestModel,
         onOpen: @escaping (FamilyTitle) -> Void, onAsked: @escaping (FamilyRequest) -> Void) {
        _model = State(initialValue: FamilyTitleModel(title))
        self.home = home
        self.share = share
        self.suggest = suggest
        self.onOpen = onOpen
        self.onAsked = onAsked
    }

    private var title: FamilyTitle { model.title }
    private var loaded: Bool { model.detail != nil }
    /// Opened from a notification, its name isn't known at first.
    private var named: Bool { loaded || !title.title.isEmpty }
    private var me: FamilyMe? { home.me }

    // In small parts: as one expression the compiler gives up on it.
    var body: some View {
        page
            .ignoresSafeArea(edges: .top)
            .background(Paper())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                await model.follow(app)
            }
            .task(id: loaded) {
                // Once the page itself is there.
                if loaded { await similar.load(title, app) }
            }
            // Once it's here, and again when they've watched some of it.
            .task(id: WatchKey(here: model.status.isReady, stopped: play.stopped)) {
                if model.status.isReady { await toWatch.load(title, app) }
            }
            .sensoryFeedback(.success, trigger: model.asked?.id) { _, new in new != nil }
            .sensoryFeedback(.success, trigger: model.status.stage) { old, new in old == .downloading && new == .ready }
            .confirmationDialog("How much of \(model.detail?.title ?? title.title)?", isPresented: $choosingSeasons, titleVisibility: .visible) {
                howMuch
            } message: {
                Text(howMuchNote)
            }
            .sheet(isPresented: $sending) {
                SendSheet(title: model.detail?.asTitle ?? title, friends: share.friends)
            }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                TitleHero(title: model.detail?.title ?? title.title, facts: model.detail?.facts ?? fallbackFacts)
                // Up here, where it's seen, not under the overview.
                if let error = model.error, model.detail == nil {
                    LookNotice(error.familyMessage, symbol: error.familySymbol)
                }
                watch
                action
                status
                leaving
                smallButtons
                notes
                about
                seasons
                moreLikeThis
            }
            .animation(.spring(duration: 0.4), value: model.status.stage)
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableWidth(720)
            .background(alignment: .top) {
                TitlePicture(wide: model.detail?.backdropURL, poster: model.detail?.posterURL ?? title.posterURL)
            }
        }
    }

    private struct WatchKey: Hashable {
        let here: Bool
        let stopped: Int
    }

    /// The big button, for what's here.
    @ViewBuilder private var watch: some View {
        if model.status.isReady, let video = toWatch.video {
            VStack(spacing: 6) {
                Button {
                    Task { await play.play(video, app) }
                } label: {
                    Label(video.watchLabel, systemImage: "play.fill")
                }
                .buttonStyle(.main)
                if video.started {
                    HStack(spacing: 14) {
                        if let progress = video.progress {
                            ProgressLine(value: progress)
                                .frame(maxWidth: 110)
                                .accessibilityHidden(true)
                        }
                        Text(video.length ?? "")
                            .foregroundStyle(Look.quiet)
                        Spacer(minLength: 0)
                        Button("Start over") {
                            Task { await play.play(video, fromStart: true, app) }
                        }
                        .fontWeight(.semibold)
                        .frame(minHeight: 44)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    /// It goes soon: keep it, right here.
    @ViewBuilder private var leaving: some View {
        if let item = share.leaving(title) {
            VStack(alignment: .leading, spacing: 10) {
                // The button goes under the words when they don't fit beside it.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        LeavingWords(item: item, share: share).fixedSize()
                        Spacer(minLength: 0)
                        KeepButton(item: item, share: share)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        LeavingWords(item: item, share: share)
                        KeepButton(item: item, share: share)
                    }
                }
                if let problem = share.problem, problem.id == item.id {
                    Text(problem.text)
                        .font(.callout)
                        .foregroundStyle(Look.quiet)
                }
            }
            .lookCard(14)
        }
    }

    /// The small things: send it on, or never suggest it again.
    @ViewBuilder private var smallButtons: some View {
        let send = named && !share.friends.isEmpty
        let not = named && suggest.has(title) && [.none, .ready, .partial].contains(model.status.stage)
        if send || not {
            HStack(alignment: .top, spacing: 8) {
                if send {
                    RoundButton("Send to someone", symbol: "paperplane") { sending = true }
                }
                if not {
                    RoundButton("Not for me", symbol: "hand.thumbsdown") {
                        Task { await suggest.notForMe(model.detail?.asTitle ?? title, app) }
                        dismiss()
                    }
                }
            }
        }
    }

    @ViewBuilder private var moreLikeThis: some View {
        if !similar.titles.isEmpty {
            PosterShelf(title: "More like this", titles: similar.titles, onOpen: onOpen)
                .padding(.top, 8)
        }
    }

    @ViewBuilder private var notes: some View {
        if let problem = model.problem {
            LookNotice(problem, symbol: "info.circle")
        }
        if let reason = model.detail?.reason {
            LookNotice(reason, symbol: "clock")
        }
    }

    @ViewBuilder private var about: some View {
        if let overview = model.detail?.overview ?? title.overview, !overview.isEmpty {
            Text(overview).lineSpacing(3)
        }
        if let genres = model.detail?.genres, !genres.isEmpty {
            Text(genres.joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(Look.quiet)
        }
    }

    @ViewBuilder private var howMuch: some View {
        if model.canAskForAll(me) {
            Button(model.status.stage == .partial ? "Everything that's missing" : "The whole show") { ask(.all) }
        }
        if model.canAskForNewest {
            Button("Just the newest season") { ask(.latest) }
        }
        Button("Cancel", role: .cancel) {}
    }

    private var howMuchNote: String {
        model.canAskForAll(me)
            ? "The whole show can take a while to arrive. You can also pick one season further down."
            : "All of it is more than you can request right now. You can also pick one season further down."
    }

    /// Under the steps.
    private var stepsNote: String {
        if model.status.stage == .waiting { return "Paul gets to say yes first. This page follows along by itself." }
        if let why = model.detail?.why, why == .notOut || why == .inCinemas {
            return "It arrives by itself once it's out. Home says when it's ready."
        }
        return "Stay here and you'll see it arrive. Or go, and Home says when it's ready."
    }

    private var fallbackFacts: String {
        [title.year, title.kind.label].compactMap { $0 }.joined(separator: " · ")
    }

    /// On its way: how far along it is. Here: how to watch it on the TV.
    @ViewBuilder private var status: some View {
        let current = model.status
        if !model.steps.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    if current.stage == .downloading, let progress = current.progress {
                        LookRing(progress)
                    }
                    Text(model.steps.first { $0.state == .now }?.title ?? current.label)
                        .font(.look(.title3))
                        .fixedSize(horizontal: false, vertical: true)
                }
                StepsLine(steps: model.steps)
                Text(stepsNote)
                    .font(.callout)
                    .foregroundStyle(Look.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .lookCard()
        } else if current.stage != .none {
            VStack(alignment: .leading, spacing: 6) {
                Label(current.label, systemImage: current.isReady ? "checkmark.circle.fill" : current.symbol)
                    .font(.headline)
                    .foregroundStyle(current.isReady ? Look.good : current.color)
                Text(current.isReady && toWatch.video != nil ? "Watch it here, or in Jellyfin on your TV." : current.explanation)
                    .fixedSize(horizontal: false, vertical: true)
                if title.kind == .tv, current.isReady {
                    // The box's next-season job (next_season.py).
                    Text("New seasons of shows you've watched come by themselves.")
                        .foregroundStyle(Look.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)
            .lookCard()
        }
    }

    @ViewBuilder private var action: some View {
        switch model.action(me) {
        case .ask(let label):
            VStack(spacing: 8) {
                Button {
                    if title.kind == .tv, model.seasons.count != 1 {
                        choosingSeasons = true
                    } else {
                        ask(.all)
                    }
                } label: {
                    // A spinner while it's being asked for, or while the
                    // details load (the button waits for them).
                    if model.asking != nil || waiting {
                        ProgressView()
                    } else {
                        Label(label, systemImage: "plus")
                    }
                }
                // One purple button: Watch, when there's something to watch.
                .buttonStyle(model.status.isReady && toWatch.video != nil ? LookButtonStyle.quiet : .main)
                .disabled(model.asking != nil || model.detail == nil)
                if let left = me?.limits?.sentence(for: title.kind) {
                    Text(left)
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                        .frame(maxWidth: .infinity)
                }
            }
        case .limit(let sentence):
            LookNotice(sentence, symbol: "hourglass")
        case .notSetUp:
            LookNotice("Paul still needs to finish setting you up before you can ask for things. Let him know!",
                       symbol: "person.badge.clock")
        case .pickSeason:
            LookNotice("Some seasons are missing. Pick one below.", symbol: "arrow.down.circle")
        case .none:
            EmptyView()
        }
    }

    private var waiting: Bool { model.detail == nil && model.error == nil }

    @ViewBuilder private var seasons: some View {
        if !model.seasons.isEmpty {
            LookSection("Seasons") {
                RowsCard(model.seasons) { seasonRow($0) }
            }
            .padding(.top, 8)
        }
    }

    private func seasonRow(_ season: FamilySeason) -> some View {
        let opens = season.ready > 0 && toWatch.video != nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if opens {
                    Button {
                        Task { await toWatch.toggle(season: season.number, title, app) }
                    } label: {
                        HStack {
                            seasonWords(season)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.down")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Look.quiet)
                                .rotationEffect(.degrees(toWatch.open == season.number ? 180 : 0))
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.press)
                    .accessibilityHint(toWatch.open == season.number ? "Hides its episodes" : "Shows its episodes")
                } else {
                    seasonWords(season)
                    Spacer(minLength: 0)
                }
                if model.canAsk(for: season, me) {
                    seasonButton(season)
                }
            }
            .frame(minHeight: 44)
            if opens, toWatch.open == season.number { episodes(season.number) }
        }
        .accessibilityElement(children: .contain)
    }

    private func seasonWords(_ season: FamilySeason) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(season.name)
                .font(.look(.headline))
            Text(season.facts)
                .font(.footnote)
                .foregroundStyle(season.canAsk ? Look.quiet : season.status.color)
        }
        .multilineTextAlignment(.leading)
    }

    @ViewBuilder private func episodes(_ season: Int) -> some View {
        if let list = toWatch.episodes[season] {
            ForEach(list) { video in
                Divider()
                FamilyEpisodeRow(video: video) { Task { await play.play(video, app) } }
            }
        } else if let problem = toWatch.problem {
            Text(problem)
                .font(.callout)
                .foregroundStyle(Look.quiet)
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 60)
        }
    }

    private func seasonButton(_ season: FamilySeason) -> some View {
        Button {
            ask(.number(season.number))
        } label: {
            if model.asking == .number(season.number) {
                ProgressView()
            } else {
                Text("Request")
            }
        }
        .buttonStyle(.quietSmall)
        .fixedSize()
        .disabled(model.asking != nil)
        .accessibilityLabel("Request \(season.name)")
    }

    private func ask(_ seasons: FamilySeasons) {
        Task {
            if let request = await model.ask(seasons, app) {
                onAsked(request)
            } else if model.problem != nil {
                // What they may still ask for could be out of date.
                await home.refresh(app)
            }
        }
    }
}

/// Asked, arriving, ready: three dots on a line, filled as it goes.
private struct StepsLine: View {
    let steps: [FamilyTitleModel.Step]

    init(steps: [FamilyTitleModel.Step]) {
        self.steps = steps
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(steps) { step in
                if step.id != steps.first?.id {
                    Capsule()
                        .fill(step.state == .later ? Look.fill : Look.accent)
                        .frame(height: 3)
                }
                Image(systemName: look(step).symbol)
                    .font(.title3)
                    .foregroundStyle(step.state == .later ? Color.primary.opacity(0.3) : Look.accent)
                    .symbolEffect(.pulse, isActive: step.state == .now)
                    .accessibilityLabel(step.title)
                    .accessibilityValue(look(step).word)
            }
        }
    }

    private func look(_ step: FamilyTitleModel.Step) -> (symbol: String, word: String) {
        switch step.state {
        case .done: ("checkmark.circle.fill", "Done")
        case .now: ("circle.inset.filled", "Now")
        case .later: ("circle", "Later")
        }
    }
}
