import SwiftUI
import TreasurrKit

/// "Recording now" in the Live TV tab (A26): a recording that's still going
/// can be watched from the start on a Replay channel on their TV. A card
/// each: the channel to pick, then big buttons once their TV is on it. No
/// scrubber: one obvious thing at a time.
struct FamilyReplaySection: View {
    let model: ReplayModel

    init(model: ReplayModel) {
        self.model = model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FamilySectionTitle(text: "Recording now", symbol: "record.circle")
            ForEach(model.recordings) { recording in
                FamilyReplayCard(id: recording.id, model: model)
            }
        }
    }
}

/// One recording: what it is and how far it's got, then how to watch it, or
/// where their TV is with big buttons to move it.
struct FamilyReplayCard: View {
    let id: String
    let model: ReplayModel

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    init(id: String, model: ReplayModel) {
        self.id = id
        self.model = model
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            if let recording = model.displayed(id, at: timeline.date) {
                card(recording)
            }
        }
    }

    private func card(_ recording: ReplayRecording) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(recording.title)
                    .font(.title3.bold())
                if let subtitle = recording.subtitle.nonEmpty {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.7))
                }
                Label(recording.familyStatus, systemImage: recording.finished ? "checkmark.circle.fill" : "record.circle")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(recording.finished ? Color.white.opacity(0.7) : Theme.gold)
            }
            switch recording.familyMode {
            case .yours:
                yours(recording)
            case .pickIt:
                pickIt(recording)
            case .someoneElse, .noChannel:
                Text(recording.familyHint)
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .familyCard()
    }

    /// Nobody's TV is on it: the channel to pick, big.
    private func pickIt(_ recording: ReplayRecording) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(recording.tvChannel ?? "", systemImage: "tv")
                .font(.largeTitle.bold())
                .foregroundStyle(Theme.sky)
            Text(recording.familyHint)
                .font(.title3)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// Their TV is on it: where it is, and big buttons.
    @ViewBuilder
    private func yours(_ recording: ReplayRecording) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(recording.familyHint)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
            if recording.isWatched {
                ProgressLine(value: recording.progress, tint: Theme.bright)
            }
        }
        if recording.isWatched {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(ReplaySkip.familyOrder) { skip in
                    Button {
                        move(skip.seek)
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: skip.symbol)
                                .font(.title2)
                                .accessibilityHidden(true)
                            Text(skip.label)
                        }
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.bigQuiet)
                    .disabled(!recording.allows(skip.seek))
                }
            }
            Button {
                move(.to(0))
            } label: {
                Label("Start over", systemImage: "backward.end.fill")
            }
            .buttonStyle(.bigQuiet)
            .disabled(!recording.allows(.to(0)))
            if !recording.live, !recording.finished {
                Button {
                    move(.live)
                } label: {
                    Label("Catch up", systemImage: "forward.end.fill")
                }
                .buttonStyle(.big)
            }
            Text(footnote(recording))
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Two buttons a row; one at the largest text sizes, where the words need the room.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2)
    }

    private func footnote(_ recording: ReplayRecording) -> String {
        recording.others > 0
            ? "It takes a few seconds to show on the TV. Another TV is watching this too, and it moves there as well."
            : "It takes a few seconds to show on the TV."
    }

    private func move(_ seek: ReplaySeek) {
        Task { await model.seek(id, seek, app) }
    }
}
