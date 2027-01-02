import SwiftUI
import TreasurrKit

/// The Live TV tab, for people with Live TV in Jellyfin: the channels to
/// watch right here, what's recording now (to watch from the start, A26),
/// "Live TV acting up?", asking for a channel, and their channel requests with
/// Paul's replies.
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
    @State private var reservations = ReservationsModel()

    init(watch: FamilyWatchModel, channels: FamilyChannelsModel, help: FamilyHelpModel, replay: ReplayModel) {
        self.watch = watch
        self.channels = channels
        self.help = help
        self.replay = replay
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Only while something records: it's the thing to do now.
                    if !replay.unavailable, !replay.recordings.isEmpty {
                        FamilyReplaySection(model: replay)
                    }
                    if !watch.unavailable {
                        WatchSection(model: watch, reservations: reservations)
                        ReservationsSection(model: reservations, channels: watch.channels) {
                            reserving = true
                        }
                    }
                    VStack(spacing: 12) {
                        Button {
                            helping = true
                        } label: {
                            Label("Live TV acting up?", systemImage: "wrench.and.screwdriver.fill")
                        }
                        .buttonStyle(.big)
                        Text("Slow, stopping, or won't play? Paul's helper checks the server and may fix it right away.")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(spacing: 12) {
                        Button {
                            asking = true
                        } label: {
                            Label("Ask for a channel", systemImage: "plus.circle.fill")
                        }
                        .buttonStyle(.bigQuiet)
                        Text("Missing a channel? Ask Paul to add it.")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let error = channels.error {
                        NoticeBanner(text: error.familyMessage, symbol: error.familySymbol)
                    }
                    if !channels.requests.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            FamilySectionTitle(text: "Your channel requests", symbol: "list.bullet")
                            ForEach(channels.open + channels.answered) { request in
                                FamilyChannelRow(request: request)
                                    .familyCard(padding: 14)
                            }
                        }
                    }
                }
                .padding(20)
                .readableWidth(680)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(NavyBackground())
            .navigationTitle("Live TV")
            .refreshable {
                await channels.refresh(app)
                await replay.refresh(app)
                await watch.refresh(app)
                await reservations.refresh(app)
            }
            .toolbar {
                // The list of channels is long, and the help below it far away.
                if !watch.unavailable {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Help") { helping = true }
                            .font(.headline)
                            .accessibilityLabel("Live TV acting up?")
                    }
                }
            }
            .familyBar()
        }
        .outcomeToast(replay.outcome)
        .task(id: scenePhase) {
            // Who's watching, so a channel opens up when they stop.
            guard scenePhase == .active else { return }
            await watch.poll(app)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await reservations.poll(app)
        }
        .outcomeToast(reservations.outcome)
        .outcomeToast(watch.outcome)
        .sheet(isPresented: $reserving) {
            ReserveView(model: reservations, channels: watch.channels)
        }
        .fullScreenCover(isPresented: Binding {
            watch.watching != nil
        } set: { shown in
            if !shown { watch.stop(app) }
        }) {
            WatchView(model: watch, help: help)
        }
        .toolbarBackground(LiveTheme.bar, for: .tabBar)
        .toolbarBackgroundVisibility(.visible, for: .tabBar)
        .task(id: scenePhase) {
            // Where their TV is, every few seconds while this shows.
            guard scenePhase == .active else { return }
            await replay.poll(app)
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
        .onChange(of: app.titlesOpened) {
            // The title's page is in the Library. What they're watching stays.
            reserving = false
            asking = false
            helping = false
        }
        .tint(LiveTheme.accent)
        .environment(\.liveLook, true)
    }
}

struct FamilyChannelRow: View {
    let request: ChannelRequest
    /// "Take it back", while Paul hasn't answered.
    var onWithdraw: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(request.channel)
                .font(.headline)
            Text(request.status.familyLabel)
                .font(.callout.weight(.semibold))
                .foregroundStyle(color)
            if let reply = request.reply, !reply.isEmpty {
                Label("Paul: \(reply)", systemImage: "text.bubble.fill")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.8))
            }
            if request.status == .pending, let onWithdraw {
                Button("Take it back", systemImage: "arrow.uturn.backward", action: onWithdraw)
                    .font(.callout.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .tint(.white)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var color: Color {
        switch request.status {
        case .pending: Theme.gold
        case .approved: Theme.sky
        case .added: Theme.mint
        case .declined, .withdrawn, .unknown: .white.opacity(0.6)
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
        @Bindable var channels = channels
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Which channel?")
                            .font(.title2.bold())
                        HStack(spacing: 12) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.white.opacity(0.7))
                            TextField("Channel name", text: $channels.query, prompt: Text.familyPrompt("Channel name"))
                                .autocorrectionDisabled()
                                .submitLabel(.search)
                                .focused($typing, equals: .search)
                            if channels.searching {
                                ProgressView().tint(.white)
                            }
                        }
                        .familyField()
                        if let error = channels.searchError {
                            NoticeBanner(text: error.familyMessage, symbol: error.familySymbol)
                        }
                        ForEach(channels.results) { entry in
                            ChannelResultRow(entry: entry, asked: channels.hasAsked(entry)) {
                                picked = entry
                            }
                        }
                        if !channels.resultsFor.isEmpty, channels.results.isEmpty, !channels.searching {
                            Text("That isn't in the list. You can still ask for it by name below.")
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Can't find it? Ask by name")
                            .font(.title3.bold())
                        TextField("For example: BBC One", text: $byName, prompt: Text.familyPrompt("For example: BBC One"))
                            .focused($typing, equals: .name)
                            .familyField()
                        TextField("A note for Paul", text: $note, prompt: Text.familyPrompt("A note for Paul (if you like)"), axis: .vertical)
                            .lineLimit(2...4)
                            .focused($typing, equals: .note)
                            .familyField()
                        Button {
                            Task {
                                if await channels.ask(name: byName, note: note, app) {
                                    byName = ""
                                    note = ""
                                }
                            }
                        } label: {
                            if channels.working {
                                ProgressView().tint(Theme.navy)
                            } else {
                                Text("Ask Paul for it")
                            }
                        }
                        .buttonStyle(.big)
                        .disabled(byName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || channels.working)
                    }
                    if !channels.requests.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Your channel requests")
                                .font(.title3.bold())
                            ForEach(channels.open + channels.answered) { request in
                                FamilyChannelRow(request: request) {
                                    Task { await channels.withdraw(request, app) }
                                }
                                .familyCard(padding: 14)
                            }
                        }
                    }
                }
                .padding(20)
                .readableWidth(680)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(NavyBackground())
            .navigationTitle("Ask for a channel")
            .navigationBarTitleDisplayMode(.inline)
            .familyCloseButton(dismiss)
            .familyBar()
            .toolbar {
                // Return adds a line in the note, so the keyboard needs its own way out.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { typing = nil }
                        .font(.headline)
                }
            }
        }
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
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
}

private struct ChannelResultRow: View {
    let entry: ChannelEntry
    let asked: Bool
    let onAsk: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(.headline)
                if entry.onJellyfin {
                    Text("Already on Paul's TV")
                        .font(.callout)
                        .foregroundStyle(Theme.mint)
                } else if let group = entry.group {
                    Text(group)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer(minLength: 0)
            if asked {
                Text("Asked")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.gold)
            } else if !entry.onJellyfin {
                Button("Ask", action: onAsk)
                    .font(.headline)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(Theme.bright)
            }
        }
        .familyCard(padding: 14)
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
                        .font(.title2.bold())
                    TextField("A note for Paul", text: $note, prompt: Text.familyPrompt("A note for Paul (if you like)"), axis: .vertical)
                        .lineLimit(2...4)
                        .familyField()
                    // Here, not in a toast the sheet would cover.
                    if let problem {
                        NoticeBanner(text: problem, symbol: "exclamationmark.circle")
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
                            ProgressView().tint(Theme.navy)
                        } else {
                            Text("Ask Paul")
                        }
                    }
                    .buttonStyle(.big)
                    .disabled(channels.working)
                }
                .padding(24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(NavyBackground())
            .familyCloseButton(dismiss)
        }
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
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
                VStack(alignment: .leading, spacing: 22) {
                    switch help.phase {
                    case .choosing:
                        choosing
                    case .checking:
                        CheckingView(started: help.check?.created ?? .now)
                    case .answered(let message, let fixed):
                        answer(message, fixed: fixed)
                    }
                    if let trouble = help.trouble {
                        NoticeBanner(text: trouble, symbol: "exclamationmark.circle")
                        if help.phase == .checking {
                            // Lost track of the check: a way out besides closing.
                            Button("Start over") { help.reset() }
                                .buttonStyle(.bigQuiet)
                        }
                    }
                }
                .padding(20)
                .readableWidth(640)
                .animation(.spring(duration: 0.4), value: help.phase)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(NavyBackground())
            .navigationTitle("Live TV help")
            .navigationBarTitleDisplayMode(.inline)
            .familyCloseButton(dismiss)
            .familyBar()
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { writingNote = false }
                        .font(.headline)
                }
            }
        }
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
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
            .font(.title.bold())
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            ForEach(LiveTVProblem.allCases) { problem in
                Button {
                    help.problem = problem
                } label: {
                    VStack(spacing: 10) {
                        Image(systemName: problem.symbol)
                            .font(.system(size: 30))
                            .accessibilityHidden(true)
                        Text(problem.label)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 104)
                    .foregroundStyle(help.problem == problem ? Theme.navy : .white)
                    .background(help.problem == problem ? Color.white : Theme.card,
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.cardStroke))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(help.problem == problem ? .isSelected : [])
            }
        }
        TextField("Anything else?", text: $help.note,
                  prompt: Text.familyPrompt("Anything else? For example: which channel"), axis: .vertical)
            .lineLimit(2...4)
            .focused($writingNote)
            .familyField()
        Button {
            Task { await help.start(app) }
        } label: {
            Label("Check it", systemImage: "stethoscope")
        }
        .buttonStyle(.big)
        .disabled(help.problem == nil)
        Text("Paul's helper looks at the server, and may fix it right away. It takes about a minute.")
            .font(.callout)
            .foregroundStyle(.white.opacity(0.7))
    }

    private func answer(_ message: String, fixed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: fixed ? "wand.and.stars" : "checkmark.bubble.fill")
                .font(.system(size: 48))
                .foregroundStyle(fixed ? Theme.mint : Theme.sky)
                .symbolEffect(.bounce, value: message)
            Text(message)
                .font(.title2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Button("Done") { dismiss() }
                .buttonStyle(.big)
            Button("Something else is wrong") { help.reset() }
                .buttonStyle(.bigQuiet)
        }
    }
}

/// A calm "checking" screen: a pulsing TV and what the helper is doing.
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
        VStack(spacing: 22) {
            Image(systemName: "tv.and.mediabox.fill")
                .font(.system(size: 64))
                .foregroundStyle(Theme.sky)
                .symbolEffect(.pulse, options: .repeating)
                .padding(.top, 30)
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let step = min(max(Int(timeline.date.timeIntervalSince(started) / 12), 0), Self.steps.count - 1)
                Text(Self.steps[step])
                    .font(.title2.weight(.semibold))
                    .contentTransition(.opacity)
                    .animation(.easeInOut, value: step)
            }
            Text("This takes about a minute. You can close this; the answer will be here.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
