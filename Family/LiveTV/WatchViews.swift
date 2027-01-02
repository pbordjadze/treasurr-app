import SwiftUI
import TreasurrKit

/// The channels on the Live TV tab. Tap one and it plays.
struct WatchSection: View {
    let model: FamilyWatchModel
    let reservations: ReservationsModel

    @Environment(FamilyAppModel.self) private var app
    @State private var filter = ""
    @State private var shows = LiveFilter.all
    /// Here rather than in the panel, which comes and goes with the list.
    @State private var asking = false

    init(model: FamilyWatchModel, reservations: ReservationsModel) {
        self.model = model
        self.reservations = reservations
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FamilySectionTitle(text: "Watch now", symbol: "play.tv.fill")
            BusyPanel(model: model) { asking = true }
            TellMeButton(model: model)
            if let error = model.error {
                NoticeBanner(text: error.familyMessage, symbol: error.familySymbol)
            }
            if model.channels.isEmpty {
                if model.loaded {
                    if model.error == nil {
                        Text("No channels yet. Ask Paul for one below.")
                            .foregroundStyle(.white.opacity(0.7))
                    }
                } else {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity, minHeight: 80)
                }
            }
            if !model.sports.isEmpty {
                LiveFilterPicker(sports: model.sports, shows: $shows)
            }
            if let sport = shows.sport(of: model.sports) {
                ForEach(model.leagues(sport.isEmpty ? nil : sport)) { league in
                    LeagueCard(league: league, model: model, reservations: reservations)
                }
            }
            if listsChannels { channelList }
        }
        .sheet(isPresented: $asking) {
            AskForLiveTV(model: model)
        }
    }

    /// Also when the sport that was picked has no games any more.
    private var listsChannels: Bool {
        if case .sport(let sport) = shows { return !model.sports.contains(sport) }
        return true
    }

    @ViewBuilder private var channelList: some View {
        if !model.sports.isEmpty {
            FamilySectionTitle(text: "All channels", symbol: "tv")
                .padding(.top, 8)
        }
        if model.channels.count > 12 {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.white.opacity(0.7))
                TextField("Find a channel", text: $filter, prompt: Text.familyPrompt("Find a channel"))
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                if !filter.isEmpty {
                    Button {
                        filter = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // A full-size target without making the field taller.
                    .padding(-10)
                    .accessibilityLabel("Clear")
                }
            }
            .familyField()
        }
        LazyVStack(spacing: 10) {
            ForEach(shown) { channel in
                LiveChannelRow(channel: channel, model: model) {
                    Task { await model.watch(channel, app) }
                }
            }
        }
        if shown.isEmpty, !model.channels.isEmpty {
            Text("No channel by that name. You can ask Paul for it below.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private var shown: [LiveChannel] {
        let text = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, model.channels.count > 12 else { return model.channels }
        return model.channels.filter {
            $0.name.localizedStandardContains(text) || $0.onNow(.now)?.title.localizedStandardContains(text) == true
        }
    }
}

/// Somebody else has Live TV: for how long already, when it opens up, and the
/// way to ask for it after that.
private struct BusyPanel: View {
    let model: FamilyWatchModel
    let onAsk: () -> Void

    @Environment(FamilyAppModel.self) private var app

    init(model: FamilyWatchModel, onAsk: @escaping () -> Void) {
        self.model = model
        self.onAsk = onAsk
    }

    var body: some View {
        if let message = model.busyMessage {
            Label {
                Text(message)
            } icon: {
                Image(systemName: "person.2.fill")
                    .foregroundStyle(Theme.gold)
            }
            .font(.headline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(LiveTheme.notice, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if let time = model.busyFor {
                HStack(spacing: 8) {
                    fact("Watching for", time)
                    if let opens = model.opensAt {
                        fact("Opens up at", opens.formatted(date: .omitted, time: .shortened))
                    } else if model.canAsk {
                        fact("Open to others", "Now", color: Theme.mint)
                    }
                }
            }
        }
        if let message = model.turnMessage {
            VStack(alignment: .leading, spacing: 10) {
                Label(message, systemImage: model.turn == nil ? "info.circle.fill" : "checkmark.circle.fill")
                    .font(.headline)
                if model.turn != nil {
                    Button("Never mind") {
                        Task { await model.dontAsk(app) }
                    }
                    .font(.callout.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .tint(.white)
                }
            }
            .familyCard(padding: 14)
        }
        if model.canAsk {
            Button("Ask for Live TV", action: onAsk)
                .buttonStyle(.big)
            Text("They've had it for a long time. They get a 5 minute warning, then it's yours.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private func fact(_ label: String, _ value: String, color: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))
            Text(value)
                .font(.title2.bold())
                .foregroundStyle(color)
        }
        .familyCard(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

/// Which channel to ask for.
private struct AskForLiveTV: View {
    let model: FamilyWatchModel

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var working = false

    init(model: FamilyWatchModel) {
        self.model = model
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    Text("What would you like to watch?")
                        .font(.title2.bold())
                        .padding(.bottom, 6)
                    ForEach(model.askable) { channel in
                        Button {
                            working = true
                            Task {
                                // A refusal shows on the tab under this.
                                _ = await model.ask(for: channel, app)
                                dismiss()
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(channel.name)
                                    .font(.headline)
                                if let on = channel.onNow(.now) {
                                    Text(on.title)
                                        .font(.callout)
                                        .foregroundStyle(.white.opacity(0.8))
                                }
                            }
                            .multilineTextAlignment(.leading)
                            .familyCard(padding: 14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(working)
                    }
                }
                .padding(20)
                .readableWidth(680)
            }
            .background(NavyBackground())
            .navigationTitle("Ask for Live TV")
            .navigationBarTitleDisplayMode(.inline)
            .familyCloseButton(dismiss)
            .familyBar()
        }
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
        .tint(LiveTheme.accent)
    }
}

/// While other channels can't play: a notification once they can. Not in
/// Treasurr's look at Paul's TV, whose notifications would be another app's.
private struct TellMeButton: View {
    let model: FamilyWatchModel

    @Environment(FamilyAppModel.self) private var app
    @State private var asking = false

    init(model: FamilyWatchModel) {
        self.model = model
    }

    var body: some View {
        if app.role == .app, let waiting = model.waiting {
            if waiting {
                VStack(alignment: .leading, spacing: 10) {
                    Label("We'll tell you when Live TV is free.", systemImage: "bell.fill")
                        .font(.headline)
                    Button("Never mind") {
                        Task { await model.dontTellMe(app) }
                    }
                    .font(.callout.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .tint(.white)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .familyCard(padding: 14)
            } else if model.busy != nil {
                Button {
                    asking = true
                    Task {
                        await model.tellMe(await PhoneNotifications.shared.ask(), app)
                        asking = false
                    }
                } label: {
                    Label("Tell me when it's free", systemImage: "bell.badge")
                }
                .buttonStyle(.bigQuiet)
                .disabled(asking)
            }
        }
    }
}

/// One channel: its logo, what's on and what's next.
struct LiveChannelRow: View {
    let channel: LiveChannel
    let model: FamilyWatchModel
    let onWatch: () -> Void

    var body: some View {
        let can = model.canWatch(channel)
        Button(action: onWatch) {
            HStack(spacing: 14) {
                PosterImage(path: channel.logo, symbol: "tv", fit: true)
                    .frame(width: 72, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.name)
                        .font(.headline)
                    if let on = channel.onNow(.now) {
                        Text(on.title)
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(2)
                        ProgressLine(value: Self.progress(of: on), tint: LiveTheme.accent)
                            .frame(maxWidth: 160)
                            .accessibilityHidden(true)
                    }
                    if model.isOn(channel) {
                        Label("On now, you can join", systemImage: "person.2.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(Theme.mint)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if can {
                    Image(systemName: "play.circle.fill")
                        .font(.title)
                        .foregroundStyle(LiveTheme.accent)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(.white.opacity(0.7))
                        .accessibilityHidden(true)
                }
            }
            .familyCard(padding: 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!can)
        .opacity(can ? 1 : 0.45)
        .accessibilityHint(can ? "Plays this channel" : "Can't play while someone else is watching")
    }

    private static func progress(of programme: LiveProgramme) -> Double {
        let length = programme.end.timeIntervalSince(programme.start)
        return length > 0 ? min(max(Date.now.timeIntervalSince(programme.start) / length, 0), 1) : 0
    }
}

/// A channel playing. Upright: the picture with the other channels under it.
/// Turned on its side: only the picture.
struct WatchView: View {
    let model: FamilyWatchModel
    let help: FamilyHelpModel

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var height
    @State private var helping = false

    init(model: FamilyWatchModel, help: FamilyHelpModel) {
        self.model = model
        self.help = help
    }

    /// A phone on its side.
    private var wide: Bool { height == .compact }

    var body: some View {
        VStack(spacing: 0) {
            if !wide { topBar }
            picture
            if !wide { below }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            if wide {
                Color.black.ignoresSafeArea()
            } else {
                NavyBackground()
            }
        }
        .statusBarHidden(wide)
        .persistentSystemOverlays(wide ? .hidden : .automatic)
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
        .tint(LiveTheme.accent)
        .onAppear {
            ScreenTurning.allow(true)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            // The player's own full screen may cover this too: still watching.
            guard model.watching == nil else { return }
            ScreenTurning.allow(false)
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .sheet(isPresented: $helping, onDismiss: {
            if case .answered = help.phase { help.reset() }
        }) {
            HelpView(help: help)
        }
    }

    private var topBar: some View {
        HStack {
            Text(model.watching?.name ?? "")
                .font(.title3.bold())
                .lineLimit(1)
            Spacer()
            FamilyCloseButton { model.stop(app) }
                .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
    }

    private var picture: some View {
        ZStack {
            LivePlayer(
                stream: model.stream, title: model.watching?.name ?? "Live TV",
                subtitle: model.watching?.onNow(.now)?.title, active: scenePhase == .active
            ) { stream, paused in
                Task { await model.lost(stream, paused: paused, app) }
            }
            // On its side there's no room under the picture for it.
            if wide, model.stream != nil, let warning = model.warningMessage {
                Text(warning)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    // Rounded, not a capsule, so two lines keep their corners.
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 20)
                    .allowsHitTesting(false)
            }
            if model.stream == nil {
                Color.black
                cover
                    .padding(16)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: wide ? .infinity : nil)
        .ignoresSafeArea(edges: wide ? .all : [])
    }

    /// Over the picture while there isn't one.
    @ViewBuilder private var cover: some View {
        switch model.phase {
        case .idle, .playing:
            EmptyView()
        case .starting:
            waiting("Starting \(model.watching?.name ?? "the channel")…")
        case .recovering:
            waiting("Getting the picture back…")
        case .failed(let message):
            notice(message, button: "Try again")
        case .ended:
            notice("Still watching?", button: "Keep watching")
        }
    }

    private func waiting(_ text: String) -> some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
            Text(text)
                .font(.headline)
                .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .combine)
    }

    private func notice(_ text: String, button: String) -> some View {
        VStack(spacing: 14) {
            Text(text)
                .font(.headline)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button(button) {
                    Task { await model.again(app) }
                }
                .buttonStyle(.borderedProminent)
                .tint(LiveTheme.steel)
                // On its side there's no other way out.
                if wide {
                    Button("Close") { model.stop(app) }
                        .buttonStyle(.bordered)
                }
            }
            .font(.headline)
            .controlSize(.large)
        }
    }

    private var below: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let warning = model.warningMessage {
                    NoticeBanner(text: warning, symbol: "clock.badge.exclamationmark.fill")
                }
                if let channel = model.watching, let on = channel.onNow(.now) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(on.title)
                            .font(.title2.bold())
                        Text("Until \(on.end.formatted(date: .omitted, time: .shortened))")
                            .foregroundStyle(.white.opacity(0.7))
                        if let next = channel.upNext(.now) {
                            Text("Next: \(next.title)")
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }
                Button {
                    helping = true
                } label: {
                    Label("Live TV acting up?", systemImage: "wrench.and.screwdriver.fill")
                }
                .buttonStyle(.bigQuiet)
                if let message = model.refusal ?? model.busyMessage {
                    NoticeBanner(text: message, symbol: "person.2.fill")
                }
                FamilySectionTitle(text: "Other channels", symbol: "list.bullet")
                LazyVStack(spacing: 10) {
                    ForEach(model.channels.filter { $0.id != model.watching?.id }) { channel in
                        LiveChannelRow(channel: channel, model: model) {
                            Task { await model.watch(channel, app) }
                        }
                    }
                }
            }
            .padding(20)
            .readableWidth(680)
        }
    }
}
