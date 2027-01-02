import SwiftUI
import TreasurrKit

/// A film or episode playing. Upright: the picture with big buttons under it.
/// Turned on its side: only the picture.
struct PlayView: View {
    let model: FamilyPlayModel

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.verticalSizeClass) private var height
    @State private var film = FilmPlayer()
    /// Where a finger on the line is.
    @State private var dragged: Double?
    @State private var countdown: Int?

    init(model: FamilyPlayModel) {
        self.model = model
    }

    /// A phone on its side.
    private var wide: Bool { height == .compact }

    var body: some View {
        screen
            .statusBarHidden(wide)
            .persistentSystemOverlays(wide ? .hidden : .automatic)
            .preferredColorScheme(.dark)
            .tint(Look.accent)
            .onAppear(perform: appeared)
            .onDisappear {
                // The player's own full screen may cover this too: still watching.
                guard model.video == nil else { return }
                film.close()
                ScreenTurning.allow(false)
                UIApplication.shared.isIdleTimerDisabled = false
            }
            .onChange(of: model.stream, initial: true) { film.load(model.stream, subtitle: model.shownSubtitle) }
            .onChange(of: model.shownSubtitle) { film.load(model.stream, subtitle: model.shownSubtitle) }
            .onChange(of: staysLit) { _, lit in
                UIApplication.shared.isIdleTimerDisabled = lit
            }
            .onChange(of: film.onTV, initial: true) { _, onTV in model.onTV = onTV }
            .onChange(of: between, initial: true) { _, between in film.keepAwake(between) }
            .task(id: model.phase == .finished) { await goOn() }
    }

    private var staysLit: Bool {
        switch model.phase {
        case .playing: !film.paused
        case .starting, .recovering: true
        case .finished: countdown != nil
        case .idle, .failed: false
        }
    }

    /// Nothing plays for a moment, but something is about to.
    private var between: Bool {
        switch model.phase {
        case .starting, .recovering: true
        case .finished: model.next != nil && model.goesOn
        case .idle, .playing, .failed: false
        }
    }

    private var screen: some View {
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
    }

    private func appeared() {
        ScreenTurning.allow(true)
        UIApplication.shared.isIdleTimerDisabled = true
        film.onLost = { stream, place in
            model.onTV = film.onTV
            Task { await model.lost(stream, at: place, app) }
        }
        film.onEnd = { model.finished($0, app) }
        film.onPlace = { stream, place, paused in Task { await model.report(stream, at: place, paused: paused, app) } }
    }

    private func close() { model.close(at: film.seconds, app) }

    /// After an episode the next one starts by itself, unless nobody has
    /// touched anything for a few.
    private func goOn() async {
        countdown = nil
        guard model.phase == .finished, model.next != nil, model.goesOn else { return }
        // With the phone locked there isn't long.
        for left in stride(from: film.onTV ? 3 : 10, to: 0, by: -1) {
            countdown = left
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
        countdown = nil
        guard model.phase == .finished else { return }
        await model.playNext(byItself: true, app)
    }

    // MARK: On top, and the picture

    private var topBar: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.video?.title ?? "")
                    .font(.look(.title3))
                    .lineLimit(1)
                if let place = model.video?.place {
                    Text([place, model.video?.name].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout)
                        .foregroundStyle(Look.quiet)
                        .lineLimit(1)
                }
            }
            Spacer()
            TVButton()
                .frame(width: 44, height: 44)
            CloseButton(action: close)
                .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
    }

    private var picture: some View {
        ZStack {
            FilmPicture(player: film, showing: model.stream != nil || model.phase == .starting)
            if let offer = model.stream?.offer(at: film.place) {
                Button(offer.label) { take(offer) }
                    .buttonStyle(.creamSmall)
                    // Clear of the system's own line at the bottom.
                    .padding(.trailing, 16)
                    .padding(.bottom, wide ? 72 : 48)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .transition(.opacity)
            }
            if model.stream == nil {
                Color.black
                cover
                    .padding(16)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.stream?.offer(at: film.place))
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
            waiting("Starting…")
        case .recovering:
            waiting("Getting the picture back…")
        case .failed(let message):
            notice(message, button: "Try again") { await model.again(app) }
        case .finished:
            if let next = model.next {
                notice(nextText(next), button: "Play now") { await model.playNext(app) }
            } else {
                notice("That's the end.", button: "Close") { close() }
            }
        }
    }

    private func take(_ offer: SkipOffer) {
        switch offer {
        case .to(let place, _): film.go(to: Double(place))
        case .next: Task { await model.playNext(seen: true, app) }
        }
    }

    private func nextText(_ next: FamilyVideo) -> String {
        let name = [next.place, next.name].compactMap { $0 }.joined(separator: " · ")
        return countdown.map { "Next in \($0): \(name)" } ?? "Next: \(name)"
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

    private func notice(_ text: String, button: String, _ act: @escaping @MainActor () async -> Void) -> some View {
        VStack(spacing: 14) {
            Text(text)
                .font(.headline)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button(button) { Task { await act() } }
                    .buttonStyle(.creamSmall)
                // On its side there's no other way out.
                if button != "Close", wide || model.phase == .finished {
                    Button("Close", action: close)
                        .buttonStyle(.veilSmall)
                }
            }
        }
    }

    // MARK: Under the picture

    private var below: some View {
        ScrollView {
            VStack(spacing: 24) {
                if model.stream != nil {
                    line
                    buttons
                    choices
                }
                if film.onTV, model.stream != nil { LookNotice("Playing on your TV. Pause and skip here.", symbol: "tv") }
                if let note = model.note { LookNotice(note, symbol: "info.circle") }
                if model.subtitlesComing {
                    LookNotice("Getting the subtitles ready. The first time takes a few minutes, then they show up by themselves.", symbol: "captions.bubble")
                }
                if let next = model.next, model.stream != nil {
                    Button {
                        Task { await model.playNext(app) }
                    } label: {
                        Label("Next episode", systemImage: "forward.end.fill")
                    }
                    .buttonStyle(.quiet)
                    .accessibilityHint([next.place, next.name].compactMap { $0 }.joined(separator: ", "))
                }
                if let about = model.video?.about, !about.isEmpty {
                    Text(about)
                        .foregroundStyle(Look.quiet)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(20)
            .readableWidth(680)
        }
    }

    private var line: some View {
        VStack(spacing: 4) {
            Slider(value: Binding { dragged ?? film.place } set: { dragged = $0 }, in: 0...max(film.length, 1), onEditingChanged: { editing in
                guard !editing, let wanted = dragged else { return }
                film.go(to: wanted)
                dragged = nil
            })
            .accessibilityLabel("Where you are")
            .accessibilityValue(Self.clock(dragged ?? film.place))
            HStack {
                Text(Self.clock(dragged ?? film.place))
                Spacer()
                Text("\(Self.clock(max(film.length - (dragged ?? film.place), 0))) left")
            }
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(Look.quiet)
            .accessibilityHidden(true)
        }
    }

    private static func clock(_ seconds: Double) -> String {
        Duration.seconds(Int(seconds)).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    private var buttons: some View {
        HStack(spacing: 30) {
            round("gobackward.10", size: 64, "Back 10 seconds") { film.skip(-10) }
            Button { film.toggle() } label: {
                Group {
                    if film.waiting, !film.paused {
                        ProgressView().controlSize(.large).tint(.white)
                    } else {
                        Image(systemName: film.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 84, height: 84)
                .background(Look.plum, in: Circle())
            }
            .buttonStyle(.press)
            .accessibilityLabel(film.paused ? "Play" : "Pause")
            round("goforward.30", size: 64, "Ahead 30 seconds") { film.skip(30) }
        }
    }

    private func round(_ symbol: String, size: CGFloat, _ label: String, _ act: @escaping @MainActor () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .semibold))
                .frame(width: size, height: size)
                .background(Look.fill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(label)
    }

    @ViewBuilder private var choices: some View {
        if !model.subtitles.isEmpty || model.sound.count > 1 {
            HStack(spacing: 10) {
                if !model.subtitles.isEmpty { subtitles }
                if model.sound.count > 1 { sound }
            }
        }
    }

    private var subtitles: some View {
        Menu {
            Picker("Subtitles", selection: Binding { model.subtitle } set: { track in
                Task { await model.choose(subtitle: track, at: film.seconds, app) }
            }) {
                Text("Off").tag(FamilyTrack?.none)
                ForEach(model.subtitles) { Text($0.name).tag(FamilyTrack?.some($0)) }
            }
        } label: {
            choice("Subtitles", "captions.bubble", model.subtitle?.name ?? "Off")
        }
    }

    private var sound: some View {
        Menu {
            Picker("Language", selection: Binding { model.sound.first(where: \.on)?.id } set: { id in
                guard let track = model.sound.first(where: { $0.id == id }) else { return }
                Task { await model.choose(sound: track, at: film.seconds, app) }
            }) {
                ForEach(model.sound) { Text($0.name).tag(Int?.some($0.id)) }
            }
        } label: {
            choice("Language", "waveform", model.sound.first(where: \.on)?.name ?? "")
        }
    }

    private func choice(_ label: String, _ symbol: String, _ now: String) -> some View {
        VStack(spacing: 4) {
            Label(label, systemImage: symbol)
                .font(.headline)
            Text(now)
                .font(.subheadline)
                .foregroundStyle(Look.quiet)
                .lineLimit(1)
        }
        .foregroundStyle(Color.primary)
        .frame(maxWidth: .infinity, minHeight: 64)
        .padding(.horizontal, 10)
        .background(Look.fill, in: RoundedRectangle(cornerRadius: Look.radius, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
