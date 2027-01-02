import SwiftUI
import TreasurrKit

/// The Live TV tab, for people with Live TV in Jellyfin. On top, who has it
/// right now (when it's somebody else); then games or channels to watch right
/// here; then the evening reserved ahead. Help is always one tap away.
struct LiveTVTab: View {
    let watch: FamilyWatchModel
    let channels: FamilyChannelsModel
    let help: FamilyHelpModel
    let replay: ReplayModel

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var asking = false
    @State private var helping = false
    @State private var reserving = false
    @State private var turning = false
    @State private var shows = Shows.games
    @State private var reservations = ReservationsModel()

    private enum Shows: Hashable { case games, channels }

    init(watch: FamilyWatchModel, channels: FamilyChannelsModel, help: FamilyHelpModel, replay: ReplayModel) {
        self.watch = watch
        self.channels = channels
        self.help = help
        self.replay = replay
    }

    // In small parts: as one expression the compiler gives up on it.
    var body: some View {
        NavigationStack {
            page
                .scrollDismissesKeyboard(.interactively)
                .background(Paper())
                .navigationTitle("Live TV")
                .refreshable {
                    await channels.refresh(app)
                    await replay.refresh(app)
                    await watch.refresh(app)
                    await reservations.refresh(app)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Live TV acting up?", systemImage: "questionmark") { helping = true }
                    }
                }
        }
        .outcomeToast(replay.outcome)
        .outcomeToast(reservations.outcome)
        .outcomeToast(watch.outcome)
        .task(id: scenePhase) {
            // Who's watching, so a channel opens up when they stop.
            guard scenePhase == .active else { return }
            await watch.poll(app)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await reservations.poll(app)
        }
        .task(id: scenePhase) {
            // Where their TV is, every few seconds while this shows.
            guard scenePhase == .active else { return }
            await replay.poll(app)
        }
        .modifier(sheets)
    }

    private var sheets: LiveTVSheets {
        LiveTVSheets(watch: watch, channels: channels, help: help, reservations: reservations,
                     asking: $asking, helping: $helping, reserving: $reserving, turning: $turning)
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                // Only while something records: it's the thing to do now.
                if !replay.unavailable, !replay.recordings.isEmpty {
                    FamilyReplaySection(model: replay)
                }
                if !watch.unavailable { watching }
                more
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
            .readableWidth(720)
        }
    }

    @ViewBuilder private var watching: some View {
        LiveStatusCard(model: watch) { turning = true }
        if let error = watch.error {
            LookNotice(error.familyMessage, symbol: error.familySymbol)
        }
        if watch.channels.isEmpty {
            if !watch.loaded {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            } else if watch.error == nil {
                LookEmpty("No channels yet", "Ask Paul for one below.")
            }
        } else {
            if watch.sports.isEmpty {
                LiveChannelList(model: watch)
            } else {
                Picker("Show", selection: $shows) {
                    Text("Games").tag(Shows.games)
                    Text("Channels").tag(Shows.channels)
                }
                .pickerStyle(.segmented)
                if shows == .games {
                    LiveGames(model: watch, reservations: reservations)
                } else {
                    LiveChannelList(model: watch)
                }
            }
            ReservationsSection(model: reservations, channels: watch.channels) { reserving = true }
        }
    }

    /// Channels they asked for, and the way to ask.
    private var more: some View {
        LookSection("Missing a channel?") {
            if let error = channels.error {
                LookNotice(error.familyMessage, symbol: error.familySymbol)
            }
            if !channels.requests.isEmpty {
                RowsCard(channels.open + channels.answered) { FamilyChannelRow(request: $0) }
            }
            Button("Ask Paul for a channel") { asking = true }
                .buttonStyle(.quiet)
        }
    }
}

/// Everything that opens over the tab.
private struct LiveTVSheets: ViewModifier {
    let watch: FamilyWatchModel
    let channels: FamilyChannelsModel
    let help: FamilyHelpModel
    let reservations: ReservationsModel
    @Binding var asking: Bool
    @Binding var helping: Bool
    @Binding var reserving: Bool
    @Binding var turning: Bool

    @Environment(FamilyAppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $reserving) {
                ReserveView(model: reservations, channels: watch.channels)
            }
            .sheet(isPresented: $turning) {
                AskForLiveTV(model: watch)
            }
            .sheet(isPresented: $asking) {
                ChannelsView(channels: channels)
            }
            .sheet(isPresented: $helping, onDismiss: {
                // An answer is for that time: next time starts fresh. A check
                // still running keeps going, and shows when this opens again.
                if case .answered = help.phase { help.reset() }
            }) {
                HelpView(help: help)
            }
            .fullScreenCover(isPresented: Binding {
                watch.watching != nil
            } set: { shown in
                if !shown { watch.stop(app) }
            }) {
                WatchView(model: watch, help: help)
            }
            .onChange(of: app.titlesOpened) {
                // The title's page is on Home. What they're watching stays.
                reserving = false
                turning = false
                asking = false
                helping = false
            }
    }
}

struct FamilyChannelRow: View {
    let request: ChannelRequest
    /// "Take it back", while Paul hasn't answered.
    let onWithdraw: (() -> Void)?

    init(request: ChannelRequest, onWithdraw: (() -> Void)? = nil) {
        self.request = request
        self.onWithdraw = onWithdraw
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(request.channel)
                    .font(.look(.headline))
                Text(request.status.familyLabel)
                    .font(.subheadline)
                    .foregroundStyle(color)
                if let reply = request.reply, !reply.isEmpty {
                    Text("Paul: \(reply)")
                        .font(.callout)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            if request.status == .pending, let onWithdraw {
                Button("Take it back", action: onWithdraw)
                    .buttonStyle(.quietSmall)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var color: Color {
        switch request.status {
        case .pending, .approved: Look.accent
        case .added: Look.good
        case .declined, .withdrawn, .unknown: Look.quiet
        }
    }
}

/// "Ask for a channel": search the provider's list, or ask by name.
struct ChannelsView: View {
    let channels: FamilyChannelsModel

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var byName = ""
    @State private var note = ""
    @State private var picked: ChannelEntry?
    @FocusState private var typing: Field?

    private enum Field: Hashable {
        case search, name, note
    }

    init(channels: FamilyChannelsModel) {
        self.channels = channels
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    searchPart
                    namePart
                    if !channels.requests.isEmpty {
                        LookSection("You asked for") {
                            RowsCard(channels.open + channels.answered) { request in
                                FamilyChannelRow(request: request) {
                                    Task { await channels.withdraw(request, app) }
                                }
                            }
                        }
                    }
                }
                .padding(20)
                .readableWidth(640)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Paper())
            .navigationTitle("Ask for a channel")
            .navigationBarTitleDisplayMode(.inline)
            .closeButton(dismiss)
            .toolbar {
                // Return adds a line in the note, so the keyboard needs its own way out.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { typing = nil }
                        .font(.headline)
                }
            }
        }
        .outcomeToast(channels.outcome)
        .task { await channels.refresh(app) }
        .task(id: channels.query) {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            await channels.search(app)
        }
        .sheet(item: $picked) { entry in
            AskChannelSheet(entry: entry, channels: channels)
                .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder private var searchPart: some View {
        @Bindable var channels = channels
        LookSection("Which channel?") {
            LookSearchField("Channel name", text: $channels.query, searching: channels.searching)
                .focused($typing, equals: .search)
            if let error = channels.searchError {
                LookNotice(error.familyMessage, symbol: error.familySymbol)
            }
            if !channels.results.isEmpty {
                RowsCard(channels.results) { entry in
                    ChannelResultRow(entry: entry, asked: channels.hasAsked(entry)) {
                        picked = entry
                    }
                }
            } else if !channels.resultsFor.isEmpty, !channels.searching {
                Text("That isn't in the list. You can still ask for it by name below.")
                    .font(.callout)
                    .foregroundStyle(Look.quiet)
            }
        }
    }

    private var namePart: some View {
        LookSection("Can't find it?") {
            TextField("Channel name", text: $byName, prompt: Text("For example: BBC One"))
                .focused($typing, equals: .name)
                .lookField()
            TextField("A note for Paul", text: $note, prompt: Text("A note for Paul (if you like)"), axis: .vertical)
                .lineLimit(2...4)
                .focused($typing, equals: .note)
                .lookField()
            Button {
                Task {
                    if await channels.ask(name: byName, note: note, app) {
                        byName = ""
                        note = ""
                    }
                }
            } label: {
                if channels.working {
                    ProgressView()
                } else {
                    Text("Ask Paul for it")
                }
            }
            .buttonStyle(.main)
            .disabled(byName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || channels.working)
        }
    }
}

private struct ChannelResultRow: View {
    let entry: ChannelEntry
    let asked: Bool
    let onAsk: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.headline)
                if entry.onJellyfin {
                    Text("Already here")
                        .font(.footnote)
                        .foregroundStyle(Look.good)
                } else if let group = entry.group {
                    Text(group)
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                }
            }
            Spacer(minLength: 0)
            if asked {
                Text("Asked")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Look.quiet)
            } else if !entry.onJellyfin {
                Button("Ask", action: onAsk)
                    .buttonStyle(.quietSmall)
                    .accessibilityLabel("Ask for \(entry.name)")
            }
        }
    }
}

/// Asking for one channel from the list, with an optional note.
private struct AskChannelSheet: View {
    let entry: ChannelEntry
    let channels: FamilyChannelsModel

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var problem: String?

    init(entry: ChannelEntry, channels: FamilyChannelsModel) {
        self.entry = entry
        self.channels = channels
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Ask Paul for \(entry.name)?")
                        .font(.look(.title2))
                    TextField("A note for Paul", text: $note, prompt: Text("A note for Paul (if you like)"), axis: .vertical)
                        .lineLimit(2...4)
                        .lookField()
                    // Here, not in a toast the sheet would cover.
                    if let problem {
                        LookNotice(problem, symbol: "exclamationmark.circle")
                    }
                    Button {
                        Task {
                            problem = nil
                            if await channels.ask(entry, note: note, app) {
                                dismiss()
                            } else {
                                problem = channels.outcome.flatMap { $0.succeeded ? nil : $0.message }
                                    ?? "That didn't go through. Try again in a minute."
                            }
                        }
                    } label: {
                        if channels.working {
                            ProgressView()
                        } else {
                            Text("Ask Paul")
                        }
                    }
                    .buttonStyle(.main)
                    .disabled(channels.working)
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Paper())
            .closeButton(dismiss)
        }
    }
}

/// "Live TV acting up?": pick what's wrong, the helper checks (about a
/// minute), then a plain answer (gateway D23).
struct HelpView: View {
    let help: FamilyHelpModel

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @FocusState private var writingNote: Bool

    init(help: FamilyHelpModel) {
        self.help = help
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch help.phase {
                    case .choosing:
                        choosing
                    case .checking:
                        CheckingView(started: help.check?.created ?? .now)
                    case .answered(let message, let fixed):
                        answer(message, fixed: fixed)
                    }
                    if let trouble = help.trouble {
                        LookNotice(trouble, symbol: "exclamationmark.circle")
                        if help.phase == .checking {
                            // Lost track of the check: a way out besides closing.
                            Button("Start over") { help.reset() }
                                .buttonStyle(.quiet)
                        }
                    }
                }
                .padding(20)
                .readableWidth(600)
                .animation(.spring(duration: 0.4), value: help.phase)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Paper())
            .navigationTitle("Live TV acting up?")
            .navigationBarTitleDisplayMode(.inline)
            .closeButton(dismiss)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { writingNote = false }
                        .font(.headline)
                }
            }
        }
        // A check that's still running (the sheet was closed) picks up again.
        .task { await help.follow(app) }
        .sensoryFeedback(trigger: help.phase) { _, new in
            if case .answered(_, let fixed) = new { return fixed ? .success : .impact }
            return nil
        }
    }

    @ViewBuilder private var choosing: some View {
        @Bindable var help = help
        Text("What's going on?")
            .font(.look(.title))
        RowsCard(LiveTVProblem.allCases) { problem in
            Button {
                help.problem = problem
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: problem.symbol)
                        .foregroundStyle(Look.accent)
                        .frame(width: 30)
                        .accessibilityHidden(true)
                    Text(problem.label)
                        .font(.headline)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if help.problem == problem {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Look.accent)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 34)
            }
            .buttonStyle(.press)
            .accessibilityAddTraits(help.problem == problem ? .isSelected : [])
        }
        TextField("Anything else?", text: $help.note,
                  prompt: Text("Anything else? For example: which channel"), axis: .vertical)
            .lineLimit(2...4)
            .focused($writingNote)
            .lookField()
        Button("Check it") {
            Task { await help.start(app) }
        }
        .buttonStyle(.main)
        .disabled(help.problem == nil)
        Text("Paul's helper looks at the server, and may fix it right away. It takes about a minute.")
            .font(.callout)
            .foregroundStyle(Look.quiet)
    }

    private func answer(_ message: String, fixed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: fixed ? "checkmark.circle.fill" : "text.bubble.fill")
                .font(.system(size: 44))
                .foregroundStyle(fixed ? Look.good : Look.accent)
                .symbolEffect(.bounce, value: message)
                .accessibilityHidden(true)
            Text(message)
                .font(.look(.title2, .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Button("Done") { dismiss() }
                .buttonStyle(.main)
            Button("Something else is wrong") { help.reset() }
                .buttonStyle(.quiet)
        }
    }
}

/// A calm "checking" screen: the night sky, and what the helper is doing.
private struct CheckingView: View {
    /// When the check began, so reopening carries on where it was.
    let started: Date

    private static let steps = [
        "Looking at what's playing…",
        "Reading the server's notes…",
        "Checking how busy the server is…",
        "Thinking it over…",
        "Almost there…",
    ]

    var body: some View {
        NightCard {
            ProgressView()
                .controlSize(.large)
                .tint(Look.cream)
                .padding(.bottom, 20)
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let step = min(max(Int(timeline.date.timeIntervalSince(started) / 12), 0), Self.steps.count - 1)
                Text(Self.steps[step])
                    .font(.look(.title2))
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .animation(.easeInOut, value: step)
            }
            .padding(.top, 30)
            Text("This takes about a minute. You can close this; the answer will be here.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 50)
        }
        .accessibilityElement(children: .combine)
    }
}
