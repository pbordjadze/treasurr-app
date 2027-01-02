import AVFoundation
import AVKit
import SwiftUI
import TreasurrKit
import VideoToolbox

/// Plays one film or episode at a time and knows where it is. The buttons under
/// the picture and the system's own on it work the same player.
@MainActor
@Observable
final class FilmPlayer {
    /// Seconds in, and how long it is.
    private(set) var place = 0.0
    private(set) var length = 0.0
    private(set) var paused = false
    /// Waiting for the picture.
    private(set) var waiting = true
    /// Over AirPlay.
    private(set) var onTV = false

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored var onLost: (@MainActor (PlayStart, Int) -> Void)?
    @ObservationIgnored var onEnd: (@MainActor (PlayStart) -> Void)?
    /// It's here now; for the server.
    @ObservationIgnored var onPlace: (@MainActor (PlayStart, Int, Bool) -> Void)?

    @ObservationIgnored private var stream: PlayStart?
    @ObservationIgnored private var subtitle: FamilyTrack?
    @ObservationIgnored private var subtitleSet = false
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    /// It began where the server said to.
    @ObservationIgnored private var arrived = false
    /// Where a skip is going, until it's there.
    @ObservationIgnored private var heading: Double?
    @ObservationIgnored private var seeks = 0
    @ObservationIgnored private var awake = UIBackgroundTaskIdentifier.invalid

    /// Waiting this long for the picture means it's stuck. The first one, or one
    /// after a skip, can take the server a while.
    private static let patience = 45
    private static let reportEvery = 10

    /// The phone's own chip shows AV1.
    static var showsAV1: Bool { VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) }

    init() {
        // What's chosen here counts, not the phone's settings for captions.
        player.appliesMediaSelectionCriteriaAutomatically = false
        // A screen over AirPlay gets the film itself, not a copy of this one.
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
    }

    var seconds: Int { Int(heading ?? place) }

    // MARK: Loading

    func load(_ new: PlayStart?, subtitle: FamilyTrack?) {
        if new != stream { start(new) }
        if subtitle != self.subtitle {
            self.subtitle = subtitle
            subtitleSet = false
        }
    }

    private func start(_ new: PlayStart?) {
        watcher?.cancel()
        watcher = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        stream = new
        subtitleSet = false
        heading = nil
        arrived = false
        waiting = true
        guard let new else {
            player.replaceCurrentItem(with: nil)
            return
        }
        place = Double(new.video.at)
        length = Double(new.video.seconds)
        let item = AVPlayerItem(url: new.url)
        item.externalMetadata = [Self.metadata(.commonIdentifierTitle, new.video.title)]
            + (new.video.place.map { [Self.metadata(.iTunesMetadataTrackSubTitle, $0)] } ?? [])
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        observe(AVPlayerItem.failedToPlayToEndTimeNotification, item) { $0.lost(new) }
        observe(AVPlayerItem.didPlayToEndTimeNotification, item) { $0.ended(new) }
        player.replaceCurrentItem(with: item)
        paused = false
        player.play()
        watcher = Task { [weak self] in
            var waited = 0, since = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                waited = self.look(at: new, waited: waited)
                since += 1
                if since >= 2 * Self.reportEvery {
                    since = 0
                    self.tell()
                }
            }
        }
    }

    private func observe(_ name: Notification.Name, _ item: AVPlayerItem, _ act: @escaping @MainActor (FilmPlayer) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { act(self) }
            }
        })
    }

    /// Twice a second. Returns for how many looks it has been waiting.
    private func look(at stream: PlayStart, waited: Int) -> Int {
        guard let item = player.currentItem else { return 0 }
        lookForTV()
        if item.status == .failed {
            lost(stream)
            return 0
        }
        if item.status == .readyToPlay {
            let now = player.currentTime().seconds
            if !arrived {
                arrived = true
                if stream.video.at > 0, abs(now - Double(stream.video.at)) > 30 { go(to: Double(stream.video.at)) }
            }
            if now.isFinite, heading == nil { place = now }
            let all = item.duration.seconds
            if all.isFinite, all > 0 { length = all }
            if !subtitleSet { showSubtitle(item) }
        }
        let stopped = player.timeControlStatus == .paused
        if stopped != paused {
            paused = stopped
            tell()  // the server keeps the place
        }
        waiting = item.status != .readyToPlay || player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        guard waiting, !stopped else { return 0 }
        if waited + 1 >= 2 * Self.patience {
            lost(stream)
            return 0
        }
        return waited + 1
    }

    private func tell() {
        guard let stream, player.currentItem?.status == .readyToPlay else { return }
        onPlace?(stream, seconds, paused)
    }

    private func lookForTV() {
        if player.isExternalPlaybackActive != onTV { onTV.toggle() }
    }

    private func lost(_ stream: PlayStart) {
        guard stream == self.stream else { return }
        lookForTV()
        onLost?(stream, seconds)
    }

    private func ended(_ stream: PlayStart) {
        guard stream == self.stream else { return }
        // A broken one can end early.
        let now = player.currentTime().seconds
        if now.isFinite { place = now }
        if length > 0, place < length - 120 {
            onLost?(stream, seconds)
        } else {
            onEnd?(stream)
        }
    }

    // MARK: Buttons

    func toggle() {
        if player.timeControlStatus == .paused { player.play() } else { player.pause() }
    }

    func skip(_ by: Double) { go(to: (heading ?? place) + by) }

    func go(to wanted: Double) {
        guard player.currentItem?.status == .readyToPlay else { return }
        let target = min(max(wanted, 0), max(length - 5, 0))
        heading = target
        place = target
        seeks += 1
        let mine = seeks
        let near = CMTime(seconds: 2, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: near, toleranceAfter: near) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.seeks == mine else { return }
                self.heading = nil
                self.tell()
            }
        }
    }

    /// Subtitles that aren't part of the picture are tracks of the stream.
    private func showSubtitle(_ item: AVPlayerItem) {
        subtitleSet = true
        let chosen = subtitle
        let wanted = subtitle.flatMap { $0.picture ? nil : $0 }
        let texts = stream?.subtitles.filter { !$0.picture } ?? []
        Task { [weak self] in
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) else { return }
            var option: AVMediaSelectionOption?
            if let wanted {
                let options = group.options.filter { $0.mediaType == .subtitle || $0.mediaType == .text }
                for candidate in options where option == nil {
                    if await Self.name(of: candidate) == wanted.name { option = candidate }
                }
                // Else in the same order as the server's list. The phone's own
                // name for it can be just the language, so that comes last.
                if option == nil, options.count == texts.count, let n = texts.firstIndex(of: wanted) { option = options[n] }
                option = option ?? options.first { $0.displayName == wanted.name }
            }
            guard let self, self.player.currentItem === item, self.subtitle == chosen else { return }
            item.select(option, in: group)
        }
    }

    /// Its NAME in the playlist.
    private static func name(of option: AVMediaSelectionOption) async -> String? {
        for item in option.commonMetadata where item.commonKey == .commonKeyTitle {
            if let name = try? await item.load(.stringValue) { return name }
        }
        return nil
    }

    /// With the phone locked and the film on a TV, the system stops the app soon
    /// after nothing plays: this gets it over the gap to what comes next.
    func keepAwake(_ on: Bool) {
        if awake != .invalid {
            UIApplication.shared.endBackgroundTask(awake)
            awake = .invalid
        }
        guard on else { return }
        awake = UIApplication.shared.beginBackgroundTask(withName: "Next film") { [weak self] in
            MainActor.assumeIsolated { self?.keepAwake(false) }
        }
    }

    func close() {
        keepAwake(false)
        start(nil)
        player.pause()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func metadata(_ identifier: AVMetadataIdentifier, _ text: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = text as NSString
        item.extendedLanguageTag = "und"
        return item
    }
}

/// The picture, in the system's player: full screen, AirPlay and picture in
/// picture work the way they do everywhere else.
struct FilmPicture: UIViewControllerRepresentable {
    let player: FilmPlayer
    /// There's a picture. Without one the full screen goes, or it would hide
    /// what the screen under it says.
    let showing: Bool

    init(player: FilmPlayer, showing: Bool) {
        self.player = player
        self.showing = showing
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player.player
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = true
        controller.view.backgroundColor = .black
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if !showing, controller.presentedViewController != nil {
            controller.dismiss(animated: true)
        }
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: ()) {
        controller.player = nil
    }
}
