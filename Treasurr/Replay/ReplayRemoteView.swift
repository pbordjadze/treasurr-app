import SwiftUI
import TreasurrKit

/// The remote for a recording's Replay channel (A26). Every TV on the
/// channel sees the same picture, and this moves it: a scrubber, skips, the
/// start, and what's just been recorded. No Face ID: a remote changes nothing
/// that's stored. A phone without the admin scope sees where it is, without
/// the controls.
struct ReplayRemoteView: View {
    let id: String
    let model: ReplayModel

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    /// The scrubber's value while it's held or just let go, in seconds.
    @State private var scrub: Double?
    @State private var dragging = false
    /// Where the scrubber was let go, sent after a short pause.
    @State private var commit: ScrubCommit?
    /// The last commit sent. The pause runs again when this screen comes
    /// back, with the same commit, and mustn't send it again.
    @State private var sent: UUID?

    /// A new one every time, so letting go twice at the same place sends twice.
    private struct ScrubCommit: Equatable {
        let target: Int
        let id = UUID()
        let made = Date.now
    }

    init(id: String, model: ReplayModel) {
        self.id = id
        self.model = model
    }

    /// Moving a channel needs the admin scope; without it this is read-only.
    private var canControl: Bool {
        app.session?.device.scopes.contains("admin") ?? false
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            if let recording = model.displayed(id, at: timeline.date) {
                remote(recording)
            } else {
                ContentUnavailableView(
                    "Recording over", systemImage: "stop.circle",
                    description: Text("It isn't on a Replay channel any more."))
            }
        }
        .navigationTitle(model.recordings.first(where: { $0.id == id })?.title ?? "Recording")
        .navigationBarTitleDisplayMode(.inline)
        .noteButton(screen: "replay")
        .refreshable { await model.refresh(app) }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await model.poll(app)
        }
        .task(id: commit) {
            // A short pause after letting go, so a VoiceOver swipe or two
            // sends one seek. Once: this runs again when the screen comes back.
            guard let commit, commit.id != sent else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, !dragging else { return }
            send(commit)
        }
        .outcomeToast(model.outcome)
    }

    private func remote(_ recording: ReplayRecording) -> some View {
        let enabled = canControl && recording.isWatched
        return LookList {
            if let error = model.error {
                Section {
                    ErrorRow(error: error)
                }
            }
            Section {
                header(recording)
            }
            Section {
                watching(recording)
            } header: {
                ListHeading("Watching")
            } footer: {
                if recording.viewers.count > 1, let tv = recording.tvChannel.nonEmpty {
                    Text("Everyone on \(tv) sees the same picture, so a skip moves it for all of them.")
                }
            }
            Section {
                position(recording)
                scrubber(recording, enabled: enabled)
                skips(recording, enabled: enabled)
                ends(recording, enabled: enabled)
            } header: {
                ListHeading("Position")
            } footer: {
                Text(positionFooter(recording))
            }
        }
    }

    private func header(_ recording: ReplayRecording) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(recording.title)
                    .font(.look(.title3))
                Spacer(minLength: 0)
                if recording.live {
                    ReplayLiveBadge()
                }
            }
            if let subtitle = recording.subtitle.nonEmpty {
                Text(subtitle)
                    .font(.subheadline)
            }
            Text(recording.timesText)
                .font(.subheadline)
                .foregroundStyle(Look.quiet)
            if let tv = recording.tvChannel.nonEmpty {
                Label("On the TV: \(tv)", systemImage: "tv")
                    .font(.subheadline.weight(.semibold))
            } else {
                Label("Not on a Replay channel: they're all in use", systemImage: "tv.slash")
                    .font(.subheadline)
                    .foregroundStyle(Look.quiet)
            }
            if let problem = recording.problemText {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Look.warn)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func watching(_ recording: ReplayRecording) -> some View {
        if recording.viewers.isEmpty {
            Label(recording.watchingText, systemImage: "tv")
                .foregroundStyle(Look.quiet)
        } else {
            ForEach(Array(recording.viewers.enumerated()), id: \.offset) { item in
                Label(item.element.label, systemImage: "tv.fill")
            }
        }
        if recording.isWatched, !recording.state.label.isEmpty {
            LabeledContent("Now", value: recording.state.label)
        }
    }

    /// The big clock: where the channel is (or where the scrubber is held).
    private func position(_ recording: ReplayRecording) -> some View {
        let shown = scrub.map { Int($0.rounded()) } ?? recording.position
        return VStack(spacing: 4) {
            HStack(spacing: 10) {
                // The spinner's room on both sides, there or not, so the
                // time stays put (and centred) when it shows.
                ProgressView()
                    .hidden()
                Text(shown.map(Format.clock) ?? "–:––")
                    .font(.look(.largeTitle))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(shown == nil ? Color.secondary : Color.primary)
                if model.seeking.contains(id) {
                    ProgressView()
                } else {
                    ProgressView()
                        .hidden()
                }
            }
            Text("of \(Format.clock(recording.recorded)) recorded")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Look.quiet)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        // "41 minutes 20 seconds in, of 1 hour 2 minutes 5 seconds recorded",
        // not "41:20".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenPosition(shown, recording))
    }

    private func spokenPosition(_ shown: Int?, _ recording: ReplayRecording) -> String {
        let recorded = "\(Format.spokenClock(recording.recorded)) recorded"
        guard let shown else { return recorded }
        return "\(Format.spokenClock(shown)) in, of \(recorded)"
    }

    private func scrubber(_ recording: ReplayRecording, enabled: Bool) -> some View {
        let upper = Double(max(recording.recorded, 1))
        let value = Binding<Double> {
            min(scrub ?? Double(recording.position ?? 0), upper)
        } set: { newValue in
            scrub = newValue
            // Moved without a drag (a keyboard, say): sent after a short pause.
            if !dragging { commit = ScrubCommit(target: Int(newValue.rounded())) }
        }
        return Slider(value: value, in: 0...upper, onEditingChanged: { editing in
            dragging = editing
            if !editing, let scrub {
                commit = ScrubCommit(target: Int(scrub.rounded()))
            }
        })
        .disabled(!enabled)
        .accessibilityLabel("Position")
        .accessibilityValue("\(Format.spokenClock(Int(value.wrappedValue))) of \(Format.spokenClock(recording.recorded))")
        // VoiceOver moves it 30 seconds a swipe (by itself, a tenth of the
        // recording); swipes close together go as one seek.
        .accessibilityAdjustableAction { direction in
            let step: Double
            switch direction {
            case .increment: step = 30
            case .decrement: step = -30
            @unknown default: return
            }
            guard enabled else { return }
            let moved = min(max(value.wrappedValue + step, 0), upper)
            scrub = moved
            commit = ScrubCommit(target: Int(moved.rounded()))
        }
    }

    private func skips(_ recording: ReplayRecording, enabled: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(ReplaySkip.allCases) { skip in
                Button {
                    move(skip.seek)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: skip.symbol)
                            .font(.title3)
                        Text(skip.shortLabel)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.press)
                .background(Look.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .opacity(enabled && recording.allows(skip.seek) ? 1 : 0.45)
                .disabled(!enabled || !recording.allows(skip.seek))
                .accessibilityLabel(skip.label)
            }
        }
    }

    /// From the start, and to what's just been recorded (while it still records).
    private func ends(_ recording: ReplayRecording, enabled: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                move(.to(0))
            } label: {
                Label("From the start", systemImage: "backward.end.fill")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.quietSmall)
            .disabled(!enabled || !recording.allows(.to(0)))
            if !recording.finished {
                Button {
                    move(.live)
                } label: {
                    Label("Jump to live", systemImage: "forward.end.fill")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.mainSmall)
                .disabled(!enabled || !recording.allows(.live))
            }
        }
        .font(.subheadline.weight(.semibold))
    }

    private func positionFooter(_ recording: ReplayRecording) -> String {
        guard let tv = recording.tvChannel.nonEmpty else {
            return "Both Replay channels are in use, so this one can't be watched from the start right now."
        }
        if !canControl {
            return "This phone can see where \(tv) is. Moving it needs a phone paired with the admin scope."
        }
        if !recording.isWatched {
            return "Nobody is on \(tv), so there's nothing to move. Pick \(tv) in Live TV on a TV: it starts from the beginning."
        }
        return "A skip takes a few seconds to show on the TV: what's already buffered plays first."
    }

    private func move(_ seek: ReplaySeek) {
        Task { await model.seek(id, seek, app) }
    }

    /// Sends where the scrubber was let go, if that moves the channel: while
    /// it records, the far end is "live", and a touch where it is is
    /// nothing. From a task of its own, as the buttons are: leaving the
    /// screen mustn't cancel a seek on its way, or the taps waiting behind it.
    private func send(_ commit: ScrubCommit) {
        sent = commit.id
        // Let go a while ago (the screen went away before it was sent): too late now.
        guard Date.now.timeIntervalSince(commit.made) < 3, let recording = model.displayed(id),
              let seek = recording.scrub(to: commit.target), let target = recording.target(of: seek)
        else {
            scrub = nil  // nowhere new: back to where the channel is
            return
        }
        scrub = Double(target)
        Task {
            await model.seek(id, seek, app)
            // Back to the channel, unless the scrubber was taken again meanwhile.
            if !dragging, self.commit?.id == commit.id { scrub = nil }
        }
    }
}
