import SwiftUI
import TreasurrKit

/// Home: what they were watching, with one big button; what they asked for;
/// then ideas, each row with its reason.
struct FamilyHomeScreen: View {
    let pages: FamilyPages
    let unfinished: FamilyContinueModel

    @Environment(FamilyAppModel.self) private var app
    @Environment(FamilyPlayModel.self) private var play
    @State private var path: [FamilyRoute] = []
    @State private var settings = false

    init(pages: FamilyPages, unfinished: FamilyContinueModel) {
        self.pages = pages
        self.unfinished = unfinished
    }

    private var home: FamilyHomeModel { pages.home }
    private var share: FamilyShareModel { pages.share }
    private var suggest: FamilySuggestModel { pages.suggest }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if let error = home.error {
                        LookNotice(error.familyMessage, symbol: error.familySymbol)
                    }
                    watching
                    if !home.canRequest {
                        LookNotice("Paul still needs to finish setting you up before you can ask for things. You can look around already.",
                                   symbol: "person.badge.clock")
                    }
                    requests
                    if !share.sent.isEmpty {
                        SentSection(share: share, onOpen: open)
                    }
                    if !share.leaving.isEmpty {
                        LeavingSection(share: share, onOpen: open)
                    }
                    ideas
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .readableWidth(900)
            }
            .background(Paper())
            .navigationTitle(Greeting.now())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("You and your settings", systemImage: "gearshape") { settings = true }
                }
            }
            .refreshable {
                async let shared: Void = share.refresh(app)
                async let places: Void = unfinished.refresh(app)
                Task { await suggest.refresh(app, now: true) } // not waited for
                await home.refresh(app)
                await shared
                await places
            }
            .familyPages(pages, path: $path)
        }
        .sheet(isPresented: $settings) {
            FamilySettingsView(home: home)
        }
        .overlay(alignment: .bottom) { NotForMeNote(suggest: suggest) }
        .onChange(of: app.titleToOpen, initial: true) { openTitle() }
    }

    /// A tapped notification is about a title: its page, at once. The page
    /// finds out the rest by itself, and keeps trying.
    private func openTitle() {
        guard let wanted = app.titleToOpen else { return }
        app.titleToOpen = nil
        settings = false
        path = [.title(FamilyTitle(wanted))]
    }

    private func open(_ title: FamilyTitle) {
        path.append(.title(title))
    }

    @ViewBuilder private var watching: some View {
        if let first = unfinished.videos.first {
            ResumeCard(video: first) {
                Task { await play.play(first, app) }
            } onOpen: { open(first.asTitle) }
                .id(first.asTitle.id)
            if unfinished.videos.count > 1 {
                LookSection("Also started") {
                    Shelf {
                        ForEach(unfinished.videos.dropFirst()) { video in
                            StartedCard(video: video) {
                                Task { await play.play(video, app) }
                            } onOpen: { open(video.asTitle) }
                        }
                    }
                }
            }
        } else if home.loaded, home.requests.isEmpty {
            NightCard {
                Text("What are we watching?")
                    .font(.look(.title))
                    .padding(.trailing, 70)
                Text("If it's here, it plays. If it isn't, ask for it.")
                    .padding(.trailing, 70)
                Button("Find something") { app.tab = .find }
                    .buttonStyle(.creamSmall)
                    .padding(.top, 10)
            }
        }
    }

    @ViewBuilder private var requests: some View {
        if !home.requests.isEmpty {
            LookSection("Your requests") {
                let recent = home.recent()
                if recent.isEmpty {
                    Text("Nothing on its way right now.").foregroundStyle(Look.quiet)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 12, alignment: .top)], spacing: 12) {
                        ForEach(recent) { request in
                            Button { open(request.asTitle) } label: { RequestTile(request: request) }
                                .buttonStyle(.press)
                        }
                    }
                }
            } trailing: {
                Button("See all") { path.append(.requests) }
                    .frame(minHeight: 44)
                    .accessibilityLabel("See all your requests")
            }
        }
    }

    @ViewBuilder private var ideas: some View {
        if let problem = suggest.problem {
            LookNotice(problem, symbol: "info.circle")
        }
        if suggest.rows.isEmpty, !home.picks.isEmpty {
            PosterShelf(title: "You might like", titles: home.picks, onOpen: open)
        }
        ForEach(suggest.rows) { row in
            PosterShelf(title: row.heading, titles: row.titles, onOpen: open) { title in
                Task { await suggest.notForMe(title, app) }
            }
        }
    }
}

/// What they were watching last, with its picture and the big button.
private struct ResumeCard: View {
    let video: FamilyVideo
    let onPlay: () -> Void
    let onOpen: () -> Void

    @Environment(FamilyAppModel.self) private var app
    @State private var about: FamilyTitleModel

    init(video: FamilyVideo, onPlay: @escaping () -> Void, onOpen: @escaping () -> Void) {
        self.video = video
        self.onPlay = onPlay
        self.onOpen = onOpen
        _about = State(initialValue: FamilyTitleModel(video.asTitle))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 0) {
                    picture
                    VStack(alignment: .leading, spacing: 3) {
                        Text(video.title)
                            .font(.look(.title2))
                            .multilineTextAlignment(.leading)
                        Text([video.place, video.length].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(Look.quiet)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                }
            }
            .buttonStyle(.press)
            .accessibilityHint("Shows more about it")
            Button(action: onPlay) {
                Label(video.started ? "Keep watching" : "Watch", systemImage: "play.fill")
            }
            .buttonStyle(.main)
            .padding(16)
        }
        .lookCard(0)
        .task { await about.load(app) }
    }

    private var picture: some View {
        Color.clear
            .frame(height: 176)
            .frame(maxWidth: .infinity)
            .overlay {
                if let wide = about.detail?.backdropURL {
                    PosterImage(path: wide, symbol: "photo").transition(.opacity)
                } else {
                    PosterImage(path: video.poster, symbol: video.kind.symbol).blur(radius: 16, opaque: true)
                }
            }
            .overlay(alignment: .bottom) {
                if let progress = video.progress {
                    GeometryReader { place in
                        Rectangle().fill(.black.opacity(0.4))
                        Rectangle().fill(Color(red: 0.72, green: 0.42, blue: 0.74)).frame(width: place.size.width * progress)
                    }
                    .frame(height: 4)
                }
            }
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: Look.radius, topTrailingRadius: Look.radius, style: .continuous))
            .animation(.easeOut(duration: 0.3), value: about.detail?.backdropURL)
            .accessibilityHidden(true)
    }
}

/// Something else they started: a tap plays it.
private struct StartedCard: View {
    let video: FamilyVideo
    let onPlay: () -> Void
    let onOpen: () -> Void

    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 240

    init(video: FamilyVideo, onPlay: @escaping () -> Void, onOpen: @escaping () -> Void) {
        self.video = video
        self.onPlay = onPlay
        self.onOpen = onOpen
    }

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 12) {
                LookPoster(video.poster, symbol: video.kind.symbol, width: 50)
                VStack(alignment: .leading, spacing: 4) {
                    Text(video.title)
                        .font(.look(.headline))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text([video.shortPlace, video.length].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                        .lineLimit(1)
                    if let progress = video.progress {
                        ProgressLine(value: progress).padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
            }
            .lookCard(12)
            .frame(width: min(width, 330))
        }
        .buttonStyle(.press)
        .contextMenu {
            Button("About it", systemImage: "info.circle", action: onOpen)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(video.started ? "Plays on from where you were" : "Plays it")
    }
}

/// A request on Home: how far it is, or its poster once it's there.
private struct RequestTile: View {
    let request: FamilyRequest

    init(request: FamilyRequest) {
        self.request = request
    }

    var body: some View {
        HStack(spacing: 12) {
            if request.status.stage == .downloading, let progress = request.status.progress {
                LookRing(progress)
            } else {
                LookPoster(request.smallPosterURL, symbol: request.kind.symbol, width: 44)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(request.displayTitle)
                    .font(.look(.subheadline))
                    .lineLimit(2)
                Text(request.status.stage == .ready ? "Ready to watch" : request.status.short)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(request.status.color)
                    .lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 66)
        .lookCard(12)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows more about it")
    }
}

/// Every request, from "See all": ready, on its way, didn't work out.
struct AllRequestsView: View {
    let home: FamilyHomeModel
    let onOpen: (FamilyRequest) -> Void

    init(home: FamilyHomeModel, onOpen: @escaping (FamilyRequest) -> Void) {
        self.home = home
        self.onOpen = onOpen
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(home.requestGroups) { group in
                    LookSection(group.title) {
                        RowsCard(group.requests) { request in
                            Button { onOpen(request) } label: { RequestRowView(request: request) }
                                .buttonStyle(.press)
                        }
                    }
                }
            }
            .padding(20)
            .readableWidth(720)
        }
        .background(Paper())
        .navigationTitle("Your requests")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RequestRowView: View {
    let request: FamilyRequest

    init(request: FamilyRequest) {
        self.request = request
    }

    var body: some View {
        HStack(spacing: 14) {
            LookPoster(request.smallPosterURL, symbol: request.kind.symbol, width: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(request.displayTitle)
                    .font(.look(.headline))
                    .lineLimit(3)
                let facts = [request.year, request.seasons].compactMap { $0 }.filter { !$0.isEmpty }
                if !facts.isEmpty {
                    Text(facts.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(Look.quiet)
                }
                Text(request.status.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(request.status.color)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if request.status.stage == .downloading, let progress = request.status.progress {
                LookRing(progress)
            } else {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows more about it")
    }
}

/// A row of posters. Holding one down offers "Not for me", where that makes
/// sense; its page has the button too.
struct PosterShelf: View {
    let title: String
    let titles: [FamilyTitle]
    let onOpen: (FamilyTitle) -> Void
    let onNot: ((FamilyTitle) -> Void)?

    /// Wider posters with larger text, so titles keep their two lines.
    @ScaledMetric(relativeTo: .footnote) private var width: CGFloat = 116

    init(title: String, titles: [FamilyTitle], onOpen: @escaping (FamilyTitle) -> Void,
         onNot: ((FamilyTitle) -> Void)? = nil) {
        self.title = title
        self.titles = titles
        self.onOpen = onOpen
        self.onNot = onNot
    }

    var body: some View {
        LookSection(title) {
            Shelf {
                ForEach(titles) { item in
                    Button { onOpen(item) } label: {
                        FamilyPosterTile(title: item, width: min(width, 170))
                    }
                    .buttonStyle(.press)
                    .contextMenu {
                        if let onNot {
                            Button("Not for me", systemImage: "hand.thumbsdown") { onNot(item) }
                        }
                    }
                }
            }
        }
    }
}
