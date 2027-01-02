import SwiftUI
import TreasurrKit

/// The channels on the Live TV tab. Tap one and it plays.
struct LiveChannelList: View {
    let model: FamilyWatchModel

    @Environment(FamilyAppModel.self) private var app
    @State private var filter = ""

    private static let few = 12

    init(model: FamilyWatchModel) {
        self.model = model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.channels.count > Self.few {
                LookSearchField("Find a channel", text: $filter)
            }
            if shown.isEmpty {
                Text("No channel by that name. You can ask Paul for it below.")
                    .font(.callout)
                    .foregroundStyle(Look.quiet)
            } else {
                RowsCard(shown) { channel in
                    LiveChannelRow(channel: channel, model: model) {
                        Task { await model.watch(channel, app) }
                    }
                }
            }
        }
    }

    private var shown: [LiveChannel] {
        let text = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, model.channels.count > Self.few else { return model.channels }
        return model.channels.filter {
            $0.name.localizedStandardContains(text) || $0.onNow(.now)?.title.localizedStandardContains(text) == true
        }
    }
}

/// Somebody else has Live TV: for how long already, when it opens up, and what
/// they can do about it. Nothing when it's free.
struct LiveStatusCard: View {
    let model: FamilyWatchModel
    let onAsk: () -> Void

    @Environment(FamilyAppModel.self) private var app
    @State private var asking = false

    init(model: FamilyWatchModel, onAsk: @escaping () -> Void) {
        self.model = model
        self.onAsk = onAsk
    }

    var body: some View {
        if model.busy != nil || model.turnMessage != nil || waits == true {
            NightCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.look(.title2))
                    ForEach(facts, id: \.self) { Text($0).font(.callout) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, 72)
                .accessibilityElement(children: .combine)
                buttons
                    .padding(.top, 12)
            }
        }
    }

    /// Whether they'll be told when it's free; nil where that isn't possible.
    /// Not in Treasurr's look at Paul's TV, whose notifications would be
    /// another app's.
    private var waits: Bool? { app.role == .app ? model.waiting : nil }

    private var title: String {
        switch model.busy?.reason {
        case .recording: "Something is being recorded"
        case .reserved: "Live TV is reserved"
        case .testing: "Paul is testing Live TV"
        case .watching, .unknown: "Someone is watching"
        case nil: model.turnMessage == nil ? "Live TV is free" : "Your turn"
        }
    }

    private var facts: [String] {
        var out: [String] = []
        if model.busy?.reason == .testing {
            out.append("It'll be back in a few minutes.")
        } else if model.busy != nil {
            if let time = model.busyFor { out.append("For \(time) so far.") }
            if let opens = model.opensAt {
                out.append("Other channels open up at \(opens.formatted(date: .omitted, time: .shortened)).")
            } else if model.canAsk {
                out.append("You can ask for a turn: they get 5 minutes' notice, then it's yours.")
            } else if model.turnMessage == nil {
                out.append("Other channels can't play right now.")
            }
        }
        if let turn = model.turnMessage { out.append(turn) }
        if waits == true { out.append("We'll tell you when it's free.") }
        return out
    }

    @ViewBuilder private var buttons: some View {
        let join = model.busy == nil ? nil : model.channels.first { model.isOn($0) && model.canWatch($0) }
        VStack(alignment: .leading, spacing: 10) {
            if let join {
                Button("Watch \(join.name) with them") {
                    Task { await model.watch(join, app) }
                }
                .buttonStyle(.cream)
            }
            if model.canAsk {
                Button("Ask for a turn", action: onAsk)
                    .buttonStyle(join == nil ? LookButtonStyle.cream : .veil)
            } else if model.turn != nil {
                Button("Never mind, I don't need it") { Task { await model.dontAsk(app) } }
                    .buttonStyle(.veil)
            }
            if waits == true {
                Button("Never mind, don't tell me") { Task { await model.dontTellMe(app) } }
                    .buttonStyle(.veil)
            } else if waits == false, model.busy != nil {
                Button {
                    asking = true
                    Task {
                        await model.tellMe(await PhoneNotifications.shared.ask(), app)
                        asking = false
                    }
                } label: {
                    Label("Tell me when it's free", systemImage: "bell")
                }
                .buttonStyle(.veil)
                .disabled(asking)
            }
        }
    }
}

/// Which channel to ask for.
struct AskForLiveTV: View {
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
                LookSection("What would you like to watch?") {
                    RowsCard(model.askable) { channel in
                        Button {
                            working = true
                            Task {
                                // A refusal shows on the tab under this.
                                _ = await model.ask(for: channel, app)
                                dismiss()
                            }
                        } label: {
                            HStack(spacing: 14) {
                                LogoTile(channel.logo, width: 54)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(channel.name).font(.headline)
                                    if let on = channel.onNow(.now) {
                                        Text(on.title)
                                            .font(.subheadline)
                                            .foregroundStyle(Look.quiet)
                                    }
                                }
                                .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                        }
                        .buttonStyle(.press)
                        .disabled(working)
                    }
                }
                .padding(20)
                .readableWidth(640)
            }
            .background(Paper())
            .navigationTitle("Ask for a turn")
            .navigationBarTitleDisplayMode(.inline)
            .closeButton(dismiss)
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
                LogoTile(channel.logo)
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.name)
                        .font(.headline)
                    if let on = channel.onNow(.now) {
                        Text(on.title)
                            .font(.subheadline)
                            .foregroundStyle(Look.quiet)
                            .lineLimit(2)
                        ProgressLine(value: Self.progress(of: on))
                            .frame(maxWidth: 130)
                            .accessibilityHidden(true)
                    }
                    if model.isOn(channel) {
                        Text("On now, you can join")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Look.good)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: can ? "play.circle.fill" : "lock.fill")
                    .font(can ? .title : .body)
                    .foregroundStyle(can ? Look.accent : Look.quiet)
                    .accessibilityHidden(true)
            }
            .opacity(can ? 1 : 0.6)
        }
        .buttonStyle(.press)
        .disabled(!can)
        .accessibilityElement(children: .combine)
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
                Paper()
            }
        }
        .statusBarHidden(wide)
        .persistentSystemOverlays(wide ? .hidden : .automatic)
        .preferredColorScheme(.dark)
        .tint(Look.accent)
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
                .font(.look(.title3))
                .lineLimit(1)
            Spacer()
            TVButton()
                .frame(width: 44, height: 44)
            CloseButton { model.stop(app) }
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
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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
                .buttonStyle(.creamSmall)
                // On its side there's no other way out.
                if wide {
                    Button("Close") { model.stop(app) }
                        .buttonStyle(.veilSmall)
                }
            }
        }
    }

    private var below: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let warning = model.warningMessage {
                    LookNotice(warning, symbol: "clock.badge.exclamationmark.fill")
                }
                if let channel = model.watching, let on = channel.onNow(.now) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(on.title)
                            .font(.look(.title2))
                        Text(["Until \(on.end.formatted(date: .omitted, time: .shortened))",
                              channel.upNext(.now).map { "then \($0.title)" }].compactMap { $0 }.joined(separator: ", "))
                            .foregroundStyle(Look.quiet)
                    }
                }
                Button("Live TV acting up?") { helping = true }
                    .buttonStyle(.quiet)
                if let message = model.refusal ?? model.busyMessage {
                    LookNotice(message, symbol: "person.2.fill")
                }
                LookSection("Other channels") {
                    RowsCard(model.channels.filter { $0.id != model.watching?.id }) { channel in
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
