import AVFoundation
import AVKit
import SwiftUI
import TreasurrKit

/// A few minutes of a channel straight from the provider, relayed by the
/// gateway (D24). It stops when this closes, after 3 minutes, or when the
/// player stops fetching. The provider allows one stream at a time, shared
/// with Jellyfin: if someone's watching, it asks before cutting them off.
struct ChannelPreviewSheet: View {
    let target: ChannelPreviewTarget
    let model: LiveTVModel

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .starting
    @State private var player: AVPlayer?

    enum Phase: Equatable {
        case starting
        case playing(PreviewStart)
        case inUse
        case failed(String)
        case ended
    }

    init(target: ChannelPreviewTarget, model: LiveTVModel) {
        self.target = target
        self.model = model
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Paper())
                .navigationTitle(target.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .task { await start(force: false) }
        .task(id: endsAt) {
            guard let endsAt else { return }
            try? await Task.sleep(for: .seconds(max(0, endsAt.timeIntervalSinceNow)))
            guard !Task.isCancelled, case .playing = phase else { return }
            stopPlayer()
            phase = .ended
        }
        .onDisappear {
            stopPlayer()
            Task { await model.stopPreview(app) }
        }
    }

    private var endsAt: Date? {
        if case .playing(let start) = phase { return start.expires }
        return nil
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .starting:
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                Text("Tuning in…")
                    .foregroundStyle(Look.quiet)
            }
        case .playing(let start):
            VStack(spacing: 14) {
                if let player {
                    VideoPlayer(player: player)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                Label {
                    Text("Ends in \(Text(timerInterval: Date.now...max(start.expires, .now), countsDown: true))")
                        .monospacedDigit()
                } icon: {
                    Image(systemName: "timer")
                }
                .font(.subheadline)
                Text("The provider allows one stream at a time, so Live TV on Jellyfin waits while this plays.")
                    .font(.footnote)
                    .foregroundStyle(Look.quiet)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .padding()
        case .inUse:
            ContentUnavailableView {
                Label("Someone's watching Live TV", systemImage: "person.2.wave.2")
            } description: {
                Text("The provider allows one stream at a time. Previewing now stops theirs.")
            } actions: {
                Button("Preview anyway") {
                    Task { await start(force: true) }
                }
                .buttonStyle(.mainSmall)
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("No picture", systemImage: "tv.slash")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") {
                    Task { await start(force: false) }
                }
                .buttonStyle(.quietSmall)
            }
        case .ended:
            ContentUnavailableView {
                Label("Preview over", systemImage: "stop.circle")
            } description: {
                Text("Previews last a few minutes, to keep the stream free for Jellyfin.")
            } actions: {
                Button("Watch again") {
                    Task { await start(force: false) }
                }
                .buttonStyle(.mainSmall)
            }
        }
    }

    private func start(force: Bool) async {
        stopPlayer()
        phase = .starting
        let outcome = await model.startPreview(streamId: target.streamId, name: target.name, force: force, app)
        switch outcome {
        case .playing(let start)?:
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            let player = AVPlayer(url: start.url)
            player.play()
            self.player = player
            phase = .playing(start)
        case .inUse?:
            phase = .inUse
        case .failed(let message)?:
            phase = .failed(message)
        case nil:
            // Face ID cancelled (back to the question), or the sheet closed.
            phase = force ? .inUse : .failed("The preview didn't start.")
        }
    }

    private func stopPlayer() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }
}
