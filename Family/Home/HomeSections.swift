import SwiftUI
import TreasurrKit

/// "Your requests": a card each, ready ones first, with where it's at in words.
struct RequestsSection<AllRequests: View>: View {
    /// Home's short list (FamilyHomeModel.recent).
    let requests: [FamilyRequest]
    /// How many there are in all.
    let total: Int
    let loaded: Bool
    let canRequest: Bool
    let onOpen: (FamilyRequest) -> Void
    let onSearch: () -> Void
    let allRequests: AllRequests

    init(requests: [FamilyRequest], total: Int, loaded: Bool, canRequest: Bool,
         onOpen: @escaping (FamilyRequest) -> Void, onSearch: @escaping () -> Void,
         @ViewBuilder allRequests: () -> AllRequests) {
        self.requests = requests
        self.total = total
        self.loaded = loaded
        self.canRequest = canRequest
        self.onOpen = onOpen
        self.onSearch = onSearch
        self.allRequests = allRequests()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FamilySectionTitle(text: "Your requests", symbol: "film.stack")
            if requests.isEmpty {
                empty
            } else {
                ForEach(requests) { request in
                    Button {
                        onOpen(request)
                    } label: {
                        RequestCard(request: request)
                    }
                    .buttonStyle(.plain)
                }
            }
            if total > requests.count {
                NavigationLink {
                    allRequests
                } label: {
                    HStack {
                        Label("See all your requests (\(total))", systemImage: "list.bullet")
                            .font(.title3.weight(.semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.35))
                    }
                    .familyCard(padding: 16)
                    .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
    }

    @ViewBuilder private var empty: some View {
        if !loaded {
            HStack {
                Spacer()
                ProgressView().tint(.white)
                Spacer()
            }
            .padding(.vertical, 24)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text(!canRequest
                     ? "Paul still needs to finish setting you up before you can ask for things. You can look around already."
                     : total > 0 ? "Nothing on its way right now. Search for a movie or show, and tap Get."
                     : "Nothing asked for yet. Search for a movie or show, and tap Get.")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.8))
                if canRequest {
                    Button(action: onSearch) {
                        Label("Find something", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.bigQuiet)
                }
            }
            .familyCard()
        }
    }
}

/// Every request, from "See all your requests": ready, on its way, didn't
/// work out; newest first in each.
struct AllRequestsView: View {
    let home: FamilyHomeModel
    let onOpen: (FamilyRequest) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(home.requestGroups) { group in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(group.title)
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.requests) { request in
                            Button {
                                onOpen(request)
                            } label: {
                                RequestCard(request: request)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(20)
            .readableWidth(760)
        }
        .background(NavyBackground())
        .navigationTitle("Your requests")
        .navigationBarTitleDisplayMode(.inline)
        .familyBar()
    }
}

struct FamilySectionTitle: View {
    let text: String
    let symbol: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.title2.bold())
            .labelStyle(SectionLabelStyle())
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SectionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.icon
                .font(.title3)
                .foregroundStyle(Theme.sky)
            configuration.title
        }
    }
}

/// One request: the poster, the title, and where it's at.
struct RequestCard: View {
    let request: FamilyRequest

    @Environment(\.dynamicTypeSize) private var typeSize

    init(request: FamilyRequest) {
        self.request = request
    }

    var body: some View {
        // At the largest text sizes the words go under the poster, where
        // there's room for them.
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        layout {
            FamilyPoster(path: request.smallPosterURL, kind: request.kind, width: 76)
            VStack(alignment: .leading, spacing: 8) {
                Text(request.displayTitle)
                    .font(.title3.weight(.semibold))
                    .lineLimit(large ? 4 : 2)
                    .multilineTextAlignment(.leading)
                if let detail = subtitle {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.65))
                }
                StatusPill(status: request.status)
            }
            if !large {
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.top, 4)
            }
        }
        .familyCard(padding: 14)
        .overlay {
            if request.status.isReady {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Theme.mint.opacity(0.55), lineWidth: 1.5)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows more about it")
    }

    private var subtitle: String? {
        let parts = [request.year, request.seasons].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// A row of posters: "New on Paul's TV", "You might like".
struct PosterShelf: View {
    let title: String
    let symbol: String
    let titles: [FamilyTitle]
    let onOpen: (FamilyTitle) -> Void

    /// Wider posters with larger text, so titles keep their two lines.
    @ScaledMetric(relativeTo: .callout) private var scaledWidth: CGFloat = 128
    private var width: CGFloat { min(scaledWidth, 180) }

    init(title: String, symbol: String, titles: [FamilyTitle], onOpen: @escaping (FamilyTitle) -> Void) {
        self.title = title
        self.symbol = symbol
        self.titles = titles
        self.onOpen = onOpen
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FamilySectionTitle(text: title, symbol: symbol)
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(titles) { item in
                        Button {
                            onOpen(item)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                FamilyPoster(path: item.posterURL, kind: item.kind, width: width)
                                Text(item.title)
                                    .font(.callout.weight(.medium))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .frame(width: width, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(item.year.map { "\(item.title), \($0)" } ?? item.title)
                    }
                }
                .padding(.horizontal, 20)
            }
            // On an iPad the shelf runs to the screen's edges, not the
            // reading column's.
            .scrollClipDisabled()
        }
    }
}

/// A little celebration when something they asked for is ready: a banner and
/// a burst of confetti, once per request (FamilyHomeModel.newlyReady).
struct Celebration: View {
    let ready: [FamilyRequest]
    /// Called with the requests that were shown, once they've been seen.
    let onDone: ([Int]) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: [FamilyRequest] = []

    init(ready: [FamilyRequest], onDone: @escaping ([Int]) -> Void) {
        self.ready = ready
        self.onDone = onDone
    }

    var body: some View {
        ZStack(alignment: .top) {
            if !shown.isEmpty {
                if !reduceMotion {
                    ReadyConfetti()
                        .allowsHitTesting(false)
                        .ignoresSafeArea()
                }
                banner
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .sensoryFeedback(.success, trigger: shown.count) { old, new in new > old }
        .task(id: ready.map(\.id)) {
            guard !ready.isEmpty else { return }
            // Let the home screen settle first.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            let now = ready
            withAnimation(.spring(duration: 0.5)) { shown = now }
            AccessibilityNotification.Announcement(headline).post()
            // Shown for a while (or until tapped); seen either way.
            try? await Task.sleep(for: .seconds(7))
            withAnimation(.easeOut(duration: 0.4)) { shown = [] }
            onDone(now.map(\.id))
        }
    }

    private var banner: some View {
        HStack(spacing: 14) {
            if let first = shown.first {
                FamilyPoster(path: first.smallPosterURL, kind: first.kind, width: 52)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(headline)
                    .font(.headline)
                    .lineLimit(2)
                Text("Open Jellyfin on your TV to watch.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
            }
            Spacer(minLength: 0)
            Image(systemName: "party.popper.fill")
                .font(.title)
                .foregroundStyle(Theme.gold)
                .symbolEffect(.bounce, value: shown.count)
        }
        .padding(16)
        .background(
            LinearGradient(colors: [Theme.blue, Theme.navy], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.mint.opacity(0.6), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.4), radius: 16, y: 8)
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.3)) { shown = [] }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Dismisses")
    }

    private var headline: String {
        guard let first = shown.first else { return "" }
        if shown.count == 1 {
            return "\(first.displayTitle) is ready to watch!"
        }
        return "\(first.displayTitle) and \(shown.count - 1) more are ready to watch!"
    }
}

/// Paper in Paul's blues and a little gold, falling once.
private struct ReadyConfetti: View {
    private struct Piece {
        let x: Double
        let speed: Double
        let drift: Double
        let spin: Double
        let size: CGSize
        let color: Color
        let delay: Double
    }

    @State private var start = Date.now
    @State private var pieces: [Piece] = (0..<70).map { _ in
        Piece(
            x: .random(in: 0...1), speed: .random(in: 260...420), drift: .random(in: -60...60),
            spin: .random(in: -6...6), size: CGSize(width: .random(in: 6...10), height: .random(in: 10...16)),
            color: [Theme.bright, Theme.sky, .white, Theme.gold, Theme.mint].randomElement() ?? .white,
            delay: .random(in: 0...0.5))
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSince(start)
                for piece in pieces {
                    let age = t - piece.delay
                    guard age > 0, age < 3.2 else { continue }
                    let y = -20 + piece.speed * age + 60 * age * age
                    guard y < size.height + 20 else { continue }
                    let x = piece.x * size.width + piece.drift * sin(age * 2)
                    var paper = context
                    paper.opacity = max(0, min(1, 3.2 - age))
                    paper.translateBy(x: x, y: y)
                    paper.rotate(by: .radians(piece.spin * age))
                    let rect = CGRect(x: -piece.size.width / 2, y: -piece.size.height / 2,
                                      width: piece.size.width, height: piece.size.height)
                    paper.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(piece.color))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
