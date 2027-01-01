import SwiftUI
import TreasurrKit

/// A title: artwork, a few facts, where it's at, and one big button that says
/// exactly what will happen.
struct TitleSheet: View {
    let canRequest: Bool
    let onAsked: (FamilyRequest) -> Void

    @Environment(FamilyAppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model: FamilyTitleModel
    @State private var choosingSeasons = false

    init(title: FamilyTitle, canRequest: Bool, onAsked: @escaping (FamilyRequest) -> Void) {
        _model = State(initialValue: FamilyTitleModel(title))
        self.canRequest = canRequest
        self.onAsked = onAsked
    }

    private var title: FamilyTitle { model.title }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    artwork
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(model.detail?.title ?? title.title)
                                .font(.largeTitle.bold())
                                .fixedSize(horizontal: false, vertical: true)
                            Text(model.detail?.facts ?? fallbackFacts)
                                .font(.title3)
                                .foregroundStyle(.white.opacity(0.7))
                            if let comesOut = model.detail?.comesOut {
                                Label(comesOut, systemImage: "calendar")
                                    .font(.headline)
                                    .foregroundStyle(Theme.gold)
                            }
                        }
                        // Up here, where it's seen, not under the overview.
                        if let error = model.error, model.detail == nil {
                            NoticeBanner(text: error.familyMessage, symbol: error.familySymbol)
                        }
                        status
                        action
                        if let tagline = model.detail?.tagline, !tagline.isEmpty {
                            Text(tagline)
                                .font(.title3.italic())
                                .foregroundStyle(Theme.sky)
                        }
                        if let overview = model.detail?.overview ?? title.overview, !overview.isEmpty {
                            Text(overview)
                                .font(.body)
                                .foregroundStyle(.white.opacity(0.85))
                                .lineSpacing(3)
                        }
                        if let genres = model.detail?.genres, !genres.isEmpty {
                            Text(genres.joined(separator: " · "))
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .animation(.spring(duration: 0.4), value: model.asked?.id)
                    .padding(20)
                    .readableWidth(680)
                }
            }
            .ignoresSafeArea(edges: .top)
            .background(NavyBackground())
            .familyCloseButton(dismiss)
            .familyBar()
        }
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
        .task { await model.load(app) }
        .sensoryFeedback(.success, trigger: model.asked?.id) { _, new in new != nil }
        .confirmationDialog("How much of \(title.title)?", isPresented: $choosingSeasons, titleVisibility: .visible) {
            Button("The whole show") { ask(.all) }
            Button("Just the newest season") { ask(.latest) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The whole show can take a while to arrive. The newest season comes quicker.")
        }
    }

    private var fallbackFacts: String {
        [title.year, title.kind.label].compactMap { $0 }.joined(separator: " · ")
    }

    /// The wide picture with the poster over its corner. Until the wide one
    /// loads (or when there isn't one), the poster stands in, softened, so
    /// nothing moves when it arrives.
    private var artwork: some View {
        let poster = model.detail?.posterURL ?? title.posterURL
        return ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(height: 280)
                .frame(maxWidth: .infinity)
                .overlay {
                    if let backdrop = model.detail?.backdropURL {
                        PosterImage(path: backdrop, symbol: "photo")
                            .transition(.opacity)
                    } else {
                        PosterImage(path: poster, symbol: "photo")
                            .blur(radius: 28, opaque: true)
                            .opacity(0.6)
                    }
                }
                .clipped()
                .overlay {
                    LinearGradient(colors: [.clear, Theme.navy.opacity(0.6), Theme.navy], startPoint: .top, endPoint: .bottom)
                }
                .animation(.easeOut(duration: 0.3), value: model.detail?.backdropURL)
            FamilyPoster(path: poster, kind: title.kind, width: 96)
                .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
                .padding(.leading, 20)
                .offset(y: 28)
        }
        .padding(.bottom, 36)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var status: some View {
        let current = model.status
        if current.stage != .none || model.asked != nil {
            VStack(alignment: .leading, spacing: 10) {
                StatusPill(status: current, large: true)
                Text(current.explanation)
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                if title.kind == .tv, current.isReady {
                    // The box's next-season job (next_season.py).
                    Label("New seasons of shows you've watched come by themselves when they come out. No need to ask.",
                          systemImage: "sparkles")
                        .font(.callout)
                        .foregroundStyle(Theme.sky)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .familyCard()
        }
    }

    @ViewBuilder private var action: some View {
        if let done = model.doneMessage {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(Theme.mint)
                    .symbolEffect(.bounce, value: model.asked?.id)
                Text(done)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .familyCard()
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        } else {
            switch model.action(canRequest: canRequest) {
            case .ask(let label), .askRest(let label):
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        if title.kind == .tv, model.status.stage == .none {
                            choosingSeasons = true
                        } else {
                            ask(.all)
                        }
                    } label: {
                        // A spinner while it's being asked for, or while
                        // the details load (the button waits for them).
                        if model.asking || model.detail == nil && model.error == nil {
                            ProgressView().tint(Theme.navy)
                        } else {
                            Label(label, systemImage: "plus.circle.fill")
                        }
                    }
                    .buttonStyle(.big)
                    .disabled(model.asking || model.detail == nil && model.error == nil)
                    if let problem = model.problem {
                        NoticeBanner(text: problem, symbol: "exclamationmark.circle")
                    } else {
                        Text(model.detail?.comesOut != nil
                             ? "It comes by itself once it's out. You'll see it on your home screen."
                             : "It starts on its way right away. You'll see it on your home screen.")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
            case .notSetUp:
                NoticeBanner(text: "Paul still needs to finish setting you up before you can ask for things. Let him know!",
                             symbol: "person.badge.clock")
            case .none:
                if let problem = model.problem {
                    NoticeBanner(text: problem, symbol: "info.circle")
                }
            }
        }
    }

    private func ask(_ seasons: FamilySeasons) {
        Task {
            if let request = await model.ask(seasons, app) {
                onAsked(request)
            }
        }
    }
}
