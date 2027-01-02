import SwiftUI
import TreasurrKit

/// "Keep watching": what they're in the middle of. A tap plays it.
struct ContinueRow: View {
    let videos: [FamilyVideo]
    let onPlay: (FamilyVideo) -> Void
    let onOpen: (FamilyVideo) -> Void

    @ScaledMetric(relativeTo: .body) private var scaledWidth: CGFloat = 268

    init(videos: [FamilyVideo], onPlay: @escaping (FamilyVideo) -> Void, onOpen: @escaping (FamilyVideo) -> Void) {
        self.videos = videos
        self.onPlay = onPlay
        self.onOpen = onOpen
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FamilySectionTitle(text: "Keep watching", symbol: "play.circle.fill")
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(videos) { video in
                        Button {
                            onPlay(video)
                        } label: {
                            card(video)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("About it", systemImage: "info.circle") { onOpen(video) }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollClipDisabled()
        }
    }

    private func card(_ video: FamilyVideo) -> some View {
        HStack(spacing: 14) {
            FamilyPoster(path: video.poster, kind: video.kind, width: 56)
            VStack(alignment: .leading, spacing: 5) {
                Text(video.title)
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text([video.shortPlace, video.length].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                if let progress = video.progress {
                    ProgressLine(value: progress, tint: Theme.bright)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "play.circle.fill")
                .font(.title)
                .foregroundStyle(Theme.sky)
                .accessibilityHidden(true)
        }
        .familyCard(padding: 12)
        .frame(width: min(scaledWidth, 330))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint(video.started ? "Plays on from where you were" : "Plays it")
    }
}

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
                    .font(.title)
                    .foregroundStyle(Theme.sky)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text([video.episode.map { "\($0)." }, video.name].compactMap { $0 }.joined(separator: " "))
                        .font(.headline)
                        .multilineTextAlignment(.leading)
                    if let length = video.length {
                        Text(length)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    if let progress = video.progress {
                        ProgressLine(value: progress, tint: Theme.bright)
                    }
                }
                Spacer(minLength: 0)
                if video.watched == true {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.mint)
                        .accessibilityLabel("Watched")
                }
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
