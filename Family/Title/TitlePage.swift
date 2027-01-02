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
            .background(NavyBackground())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .familyBar()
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
            VStack(alignment: .leading, spacing: 0) {
                artwork
                VStack(alignment: .leading, spacing: 18) {
                    heading
                    watch
                    status
                    action
                    leaving
                    send
                    notForMe
                    notes
                    about
                    seasons
                    moreLikeThis
                }
                .animation(.spring(duration: 0.4), value: model.status.stage)
                .padding(20)
                .readableWidth(680)
            }
        }
    }

    @ViewBuilder private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.detail?.title ?? title.title)
                .font(.largeTitle.bold())
                .fixedSize(horizontal: false, vertical: true)
            Text(model.detail?.facts ?? fallbackFacts)
                .font(.title3)
                .foregroundStyle(.white.opacity(0.7))
        }
        // Up here, where it's seen, not under the overview.
        if let error = model.error, model.detail == nil {
            NoticeBanner(text: error.familyMessage, symbol: error.familySymbol)
        }
    }

    private struct WatchKey: Hashable {
        let here: Bool
        let stopped: Int
    }

    /// The big button, for what's here.
    @ViewBuilder private var watch: some View {
        if model.status.isReady, let video = toWatch.video {
            VStack(spacing: 10) {
                Button {
                    Task { await play.play(video, app) }
                } label: {
                    Label(video.watchLabel, systemImage: "play.fill")
                }
                .buttonStyle(.big)
                if video.started {
                    if let progress = video.progress {
                        ProgressLine(value: progress, tint: Theme.bright)
                            .accessibilityHidden(true)
                    }
                    HStack {
                        Text(video.length ?? "")
                            .foregroundStyle(.white.opacity(0.7))
                        Spacer()
                        Button("Start over") {
                            Task { await play.play(video, fromStart: true, app) }
                        }
                        .font(.body.weight(.semibold))
                        .frame(minHeight: 44)
                    }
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
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            .familyCard(padding: 14)
        }
    }

    @ViewBuilder private var send: some View {
        if named, !share.friends.isEmpty {
            Button {
                sending = true
            } label: {
                Label("Send to someone", systemImage: "paperplane")
            }
            .buttonStyle(.bigQuiet)
        }
    }

    /// On something suggested: never again, and back to the rest.
    @ViewBuilder private var notForMe: some View {
        if named, suggest.has(title), [.none, .ready, .partial].contains(model.status.stage) {
            Button {
                Task { await suggest.notForMe(model.detail?.asTitle ?? title, app) }
                dismiss()
            } label: {
                Label("Not for me", systemImage: "hand.thumbsdown")
            }
            .buttonStyle(.bigQuiet)
        }
    }

    @ViewBuilder private var moreLikeThis: some View {
        if !similar.titles.isEmpty {
            PosterShelf(title: "More like this", symbol: "sparkles", titles: similar.titles, onOpen: onOpen)
                // The shelf has the page's margins itself.
                .padding(.horizontal, -20)
                .padding(.top, 6)
        }
    }

    @ViewBuilder private var notes: some View {
        if let problem = model.problem {
            NoticeBanner(text: problem, symbol: "info.circle")
        }
        if let reason = model.detail?.reason {
            NoticeBanner(text: reason, symbol: "clock")
        }
    }

    @ViewBuilder private var about: some View {
        if let overview = model.detail?.overview ?? title.overview, !overview.isEmpty {
            Text(overview)
                .font(.body)
                .foregroundStyle(.white.opacity(0.85))
                .lineSpacing(3)
        }
        if let genres = model.detail?.genres, !genres.isEmpty {
            Text(genres.joined(separator: " · "))
                .font(.callout)
                .foregroundStyle(.white.opacity(0.6))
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
            return "It arrives by itself once it's out. Your Library says when it's ready."
        }
        return "Stay here and you'll see it arrive. Or go, and your Library says when it's ready."
    }

    private var fallbackFacts: String {
        [title.year, title.kind.label].compactMap { $0 }.joined(separator: " · ")
    }

    /// The wide picture with the poster over its corner. Until the wide one
    /// loads (or when there isn't one), the poster stands in, softened, so
    /// nothing moves when it arrives.
    private var artwork: some View {
        let poster = model.detail?.posterURL ?? title.posterURL
        return ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(height: 280)
                .frame(maxWidth: .infinity)
                .overlay {
                    if let backdrop = model.detail?.backdropURL {
                        PosterImage(path: backdrop, symbol: "photo")
                            .transition(.opacity)
                    } else {
                        PosterImage(path: poster, symbol: "photo")
                            .blur(radius: 28, opaque: true)
                            .opacity(0.6)
                    }
                }
                .clipped()
                .overlay {
                    LinearGradient(colors: [.clear, Theme.navy.opacity(0.6), Theme.navy], startPoint: .top, endPoint: .bottom)
                }
                .animation(.easeOut(duration: 0.3), value: model.detail?.backdropURL)
            FamilyPoster(path: poster, kind: title.kind, width: 96)
                .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
                .padding(.leading, 20)
                .offset(y: 28)
        }
        .padding(.bottom, 28)
        .accessibilityHidden(true)
    }

    /// Here: how to watch it. On its way: how far along it is.
    @ViewBuilder private var status: some View {
        let current = model.status
        if !model.steps.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(model.steps) { StepRow(step: $0) }
                Text(stepsNote)
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .familyCard()
        } else if current.stage != .none {
            VStack(alignment: .leading, spacing: 10) {
                StatusPill(status: current, large: true)
                Text(current.isReady && toWatch.video != nil ? "Watch it here, or in Jellyfin on your TV." : current.explanation)
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                if title.kind == .tv, current.isReady {
                    // The box's next-season job (next_season.py).
                    Label("New seasons of shows you've watched come by themselves when they come out. No need to ask.",
                          systemImage: "sparkles")
                        .font(.callout)
                        .foregroundStyle(Theme.sky)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .familyCard()
        }
    }

    @ViewBuilder private var action: some View {
        switch model.action(me) {
        case .ask(let label):
            VStack(spacing: 10) {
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
                        ProgressView().tint(Theme.navy)
                    } else {
                        Label(label, systemImage: "plus")
                    }
                }
                .buttonStyle(.big)
                .disabled(model.asking != nil || model.detail == nil)
                if let left = me?.limits?.sentence(for: title.kind) {
                    Text(left)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(maxWidth: .infinity)
                }
            }
        case .limit(let sentence):
            NoticeBanner(text: sentence, symbol: "hourglass")
        case .notSetUp:
            NoticeBanner(text: "Paul still needs to finish setting you up before you can ask for things. Let him know!",
                         symbol: "person.badge.clock")
        case .pickSeason:
            NoticeBanner(text: "Some seasons are missing. Pick one below.", symbol: "arrow.down.circle")
        case .none:
            EmptyView()
        }
    }

    private var waiting: Bool { model.detail == nil && model.error == nil }

    @ViewBuilder private var seasons: some View {
        if !model.seasons.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                FamilySectionTitle(text: "Seasons", symbol: "rectangle.stack.fill")
                ForEach(model.seasons) { seasonCard($0) }
            }
            .padding(.top, 6)
        }
    }

    private func seasonCard(_ season: FamilySeason) -> some View {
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
                            Image(systemName: toWatch.open == season.number ? "chevron.up" : "chevron.down")
                                .foregroundStyle(.white.opacity(0.7))
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(toWatch.open == season.number ? "Hides its episodes" : "Shows its episodes")
                } else {
                    seasonWords(season)
                    Spacer(minLength: 0)
                }
                if model.canAsk(for: season, me) {
                    seasonButton(season)
                }
            }
            if opens, toWatch.open == season.number { episodes(season.number) }
        }
        .familyCard(padding: 14)
        .accessibilityElement(children: .contain)
    }

    private func seasonWords(_ season: FamilySeason) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(season.name)
                .font(.headline)
            Text(season.facts)
                .font(.callout)
                .foregroundStyle(season.canAsk ? .white.opacity(0.65) : season.status.wordColor)
        }
    }

    @ViewBuilder private func episodes(_ season: Int) -> some View {
        if let list = toWatch.episodes[season] {
            ForEach(list) { video in
                Divider().overlay(.white.opacity(0.15))
                FamilyEpisodeRow(video: video) { Task { await play.play(video, app) } }
            }
        } else if let problem = toWatch.problem {
            Text(problem)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.8))
        } else {
            ProgressView()
                .tint(.white)
                .frame(maxWidth: .infinity, minHeight: 60)
        }
    }

    private func seasonButton(_ season: FamilySeason) -> some View {
        Button {
            ask(.number(season.number))
        } label: {
            Group {
                if model.asking == .number(season.number) {
                    ProgressView().tint(Theme.navy)
                } else {
                    Text("Request")
                }
            }
            .font(.headline)
            .foregroundStyle(Theme.navy)
            .padding(.horizontal, 16)
            .frame(minWidth: 96, minHeight: 46)
            .background(.white, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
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

/// One step on the way: a check when it's done, a ring while it isn't.
private struct StepRow: View {
    let step: FamilyTitleModel.Step

    init(step: FamilyTitleModel.Step) {
        self.step = step
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: look.symbol)
                .font(.title2)
                .foregroundStyle(look.color)
                .symbolEffect(.pulse, isActive: step.state == .now)
            VStack(alignment: .leading, spacing: 8) {
                Text(step.title)
                    .font(.headline)
                    .foregroundStyle(step.state == .later ? .white.opacity(0.5) : .white)
                if let progress = step.progress {
                    ProgressLine(value: progress, tint: Theme.bright)
                }
            }
            .padding(.top, 3)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(look.word)
    }

    private var look: (symbol: String, color: Color, word: String) {
        switch step.state {
        case .done: ("checkmark.circle.fill", Theme.mint, "Done")
        case .now: ("circle.dotted", Theme.sky, "Now")
        case .later: ("circle", Color.white.opacity(0.35), "Later")
        }
    }
}
