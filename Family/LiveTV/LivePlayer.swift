import AVFoundation
import AVKit
import SwiftUI
import TreasurrKit

/// The system's player, so full screen, AirPlay and picture in picture work the
/// way they do everywhere else. It stays in place while a lost picture is
/// fetched again; only what it plays changes.
struct LivePlayer: UIViewControllerRepresentable {
    let stream: LiveStart?
    let title: String
    let subtitle: String?
    /// The app is in front.
    let active: Bool
    /// The stream is gone or stuck. `paused`: and nobody was waiting for it.
    let onLost: @MainActor (_ stream: LiveStart, _ paused: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = context.coordinator.player
        controller.delegate = context.coordinator
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = true
        controller.view.backgroundColor = .black
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.onLost = onLost
        coordinator.play(stream, title: title, subtitle: subtitle)
        coordinator.set(active: active)
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.close()
        controller.player = nil
    }

    @MainActor
    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        let player = AVPlayer()
        var onLost: (@MainActor (LiveStart, Bool) -> Void)?

        private var stream: LiveStart?
        private var watcher: Task<Void, Never>?
        private var failure: (any NSObjectProtocol)?
        private var active = true
        private var left: Date?
        /// The person paused it, as of the last look while the app was in front.
        private var paused = false
        private var inPicture = false

        /// Waiting this long for video means the channel is stuck.
        private static let patience = 20
        /// Away for longer than this, the server has let the channel go.
        private static let awayFor: TimeInterval = 20

        func play(_ new: LiveStart?, title: String, subtitle: String?) {
            guard new != stream else { return }
            stream = new
            watcher?.cancel()
            watcher = nil
            forgetFailure()
            guard let new else {
                player.replaceCurrentItem(with: nil)
                return
            }
            let item = AVPlayerItem(url: new.url)
            item.externalMetadata = [Self.metadata(.commonIdentifierTitle, title)]
                + (subtitle.map { [Self.metadata(.iTunesMetadataTrackSubTitle, $0)] } ?? [])
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .moviePlayback)
            try? session.setActive(true)
            failure = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.lost(new, paused: self.paused)
                }
            }
            player.replaceCurrentItem(with: item)
            paused = false
            player.play()
            watcher = Task { [weak self] in
                var waited = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled, let self else { return }
                    waited = self.look(at: new, waited: waited)
                }
            }
        }

        /// Once a second: has the channel died, or is it stuck? Returns for how
        /// many seconds it has been waiting.
        private func look(at stream: LiveStart, waited: Int) -> Int {
            guard active || inPicture || player.isExternalPlaybackActive, let item = player.currentItem else { return 0 }
            if item.status == .failed {
                lost(stream, paused: paused)
                return 0
            }
            paused = player.timeControlStatus == .paused
            guard player.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return 0 }
            if waited + 1 >= Self.patience {
                lost(stream, paused: false)
                return 0
            }
            return waited + 1
        }

        private func lost(_ stream: LiveStart, paused: Bool) {
            guard stream == self.stream else { return }
            onLost?(stream, paused)
        }

        /// Without picture in picture the system pauses a player that leaves the
        /// screen, and the server gives the channel away soon after.
        func set(active new: Bool) {
            guard new != active else { return }
            active = new
            if !new {
                left = .now
                return
            }
            guard let away = left.map({ Date.now.timeIntervalSince($0) }), let stream, !inPicture else { return }
            left = nil
            if away > Self.awayFor, player.timeControlStatus == .paused {
                // After this update: it changes what the screen shows.
                Task { self.lost(stream, paused: self.paused) }
            } else if !paused {
                player.play()
            }
        }

        func close() {
            watcher?.cancel()
            watcher = nil
            forgetFailure()
            stream = nil
            player.pause()
            player.replaceCurrentItem(with: nil)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }

        private func forgetFailure() {
            if let failure { NotificationCenter.default.removeObserver(failure) }
            failure = nil
        }

        // AVKit calls these on the main thread, but doesn't promise it to the compiler.

        nonisolated func playerViewControllerWillStartPictureInPicture(_ controller: AVPlayerViewController) {
            MainActor.assumeIsolated { inPicture = true }
        }

        nonisolated func playerViewControllerDidStopPictureInPicture(_ controller: AVPlayerViewController) {
            MainActor.assumeIsolated { inPicture = false }
        }

        nonisolated func playerViewController(
            _ controller: AVPlayerViewController, failedToStartPictureInPictureWithError error: any Error
        ) {
            MainActor.assumeIsolated { inPicture = false }
        }

        private static func metadata(_ identifier: AVMetadataIdentifier, _ text: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = text as NSString
            item.extendedLanguageTag = "und"
            return item
        }
    }
}
