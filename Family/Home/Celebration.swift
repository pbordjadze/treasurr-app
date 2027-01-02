import SwiftUI
import TreasurrKit

/// A little celebration when something they asked for is ready: a banner and
/// a shower of gold stars, once per request (FamilyHomeModel.newlyReady).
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
                    ReadyStars()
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
            // Let Home settle first.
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
                LookPoster(first.smallPosterURL, symbol: first.kind.symbol, width: 48)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(headline)
                    .font(.look(.headline))
                    .lineLimit(3)
                Text("Here, or in Jellyfin on your TV.")
                    .font(.subheadline)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Look.cream)
        .padding(16)
        .padding(.trailing, 64)
        .background { NightSky(moon: 40) }
        .clipShape(RoundedRectangle(cornerRadius: Look.radius, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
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

/// Gold stars, falling once.
private struct ReadyStars: View {
    private struct Piece {
        let x: Double
        let speed: Double
        let drift: Double
        let spin: Double
        let size: Double
        let delay: Double
    }

    @State private var start = Date.now
    @State private var pieces: [Piece] = (0..<44).map { _ in
        Piece(
            x: .random(in: 0...1), speed: .random(in: 200...360), drift: .random(in: -60...60),
            spin: .random(in: -2...2), size: .random(in: 9...22), delay: .random(in: 0...0.5))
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
                    var star = context
                    star.opacity = max(0, min(1, 3.2 - age))
                    star.translateBy(x: x, y: y)
                    star.rotate(by: .radians(piece.spin * age))
                    let rect = CGRect(x: -piece.size / 2, y: -piece.size / 2, width: piece.size, height: piece.size)
                    star.fill(Sparkle().path(in: rect), with: .color(Look.gold))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
