import SwiftUI
import TreasurrKit

/// "Recording now" at the top of Live TV (A26): a row per recording in
/// progress, each opening the remote for its Replay channel. Shown only
/// while something records.
struct ReplaySection: View {
    let model: ReplayModel

    init(model: ReplayModel) {
        self.model = model
    }

    var body: some View {
        Section {
            ForEach(model.recordings) { recording in
                NavigationLink {
                    ReplayRemoteView(id: recording.id, model: model)
                } label: {
                    ReplayRow(id: recording.id, model: model)
                }
            }
            // Unpaired shows once, in the repair banner above.
            if let error = model.error, !error.isUnauthorized {
                ErrorRow(error: error)
            }
        } header: {
            Text("Recording now")
        } footer: {
            Text("Pick a recording's Replay channel in Live TV on a TV to watch it from the start. Tap it here to skip.")
        }
    }
}

/// A recording: what it is, where its Replay channel is, and who's on it.
/// It moves on by itself every second.
struct ReplayRow: View {
    let id: String
    let model: ReplayModel

    init(id: String, model: ReplayModel) {
        self.id = id
        self.model = model
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            if let recording = model.displayed(id, at: timeline.date) {
                content(recording)
            }
        }
    }

    private func content(_ recording: ReplayRecording) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(recording.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Spacer(minLength: 0)
                if recording.live {
                    ReplayLiveBadge()
                }
            }
            Text(recording.timesText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            if let position = recording.position {
                ProgressLine(value: recording.progress)
                Text("\(Format.clock(position)) / \(Format.clock(recording.recorded))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text("\(Format.clock(recording.recorded)) recorded")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Label(recording.watchingText, systemImage: recording.isWatched ? "tv.fill" : "tv")
                .font(.caption)
                .foregroundStyle(recording.isWatched ? Color.primary : Color.secondary)
                .lineLimit(2)
            if let problem = recording.problemText {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }
}

/// "LIVE", while a Replay channel keeps up with its recording.
struct ReplayLiveBadge: View {
    var body: some View {
        Text("LIVE")
            .font(.caption2.weight(.heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.red, in: Capsule())
            .accessibilityLabel("Live")
    }
}

extension ReplayRecording {
    /// "UK: BBC One HD · since 19:29 · ends 21:00", in the phone's time.
    var timesText: String {
        var parts: [String] = []
        if !channel.isEmpty { parts.append(channel) }
        parts.append("since " + started.formatted(date: .omitted, time: .shortened))
        if finished {
            parts.append("finished")
        } else if let ends {
            parts.append("ends " + ends.formatted(date: .omitted, time: .shortened))
        }
        return parts.joined(separator: " · ")
    }
}
