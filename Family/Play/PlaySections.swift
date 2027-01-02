import SwiftUI
import TreasurrKit

/// One episode on a show's page.
struct FamilyEpisodeRow: View {
    let video: FamilyVideo
    let onPlay: () -> Void

    init(video: FamilyVideo, onPlay: @escaping () -> Void) {
        self.video = video
        self.onPlay = onPlay
    }

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 12) {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Look.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text([video.episode.map { "\($0)." }, video.name].compactMap { $0 }.joined(separator: " "))
                        .font(.callout.weight(.medium))
                        .multilineTextAlignment(.leading)
                    if let length = video.length {
                        Text(length)
                            .font(.footnote)
                            .foregroundStyle(Look.quiet)
                    }
                    if let progress = video.progress {
                        ProgressLine(value: progress)
                    }
                }
                Spacer(minLength: 0)
                if video.watched == true {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Look.quiet)
                        .accessibilityLabel("Watched")
                }
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// The player over everything, and what's unfinished kept up to date.
struct PlaysVideos: ViewModifier {
    let play: FamilyPlayModel
    let unfinished: FamilyContinueModel

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    init(play: FamilyPlayModel, unfinished: FamilyContinueModel) {
        self.play = play
        self.unfinished = unfinished
    }

    private struct Key: Hashable {
        let active: Bool
        let stopped: Int
    }

    func body(content: Content) -> some View {
        content
            .environment(play)
            .fullScreenCover(isPresented: Binding {
                play.video != nil
            } set: { shown in
                if !shown { play.close(app) }
            }) {
                PlayView(model: play)
            }
            // Also when they're back: they may have watched on the TV.
            .task(id: Key(active: scenePhase == .active, stopped: play.stopped)) {
                play.av1 = FilmPlayer.showsAV1
                unfinished.restore()
                if scenePhase == .active { await unfinished.refresh(app) }
            }
    }
}
