import SwiftUI

/// A screen's own page: cards down the middle, on paper.
struct Page<Content: View>: View {
    let spacing: CGFloat
    let content: Content

    @Environment(AppModel.self) private var app

    init(spacing: CGFloat = 28, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                if app.needsRepair { RepairBanner() }
                content
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
            .readableWidth(900)
        }
        .background(Paper())
    }
}

/// A card with a serif title, for charts and numbers.
struct Card<Content: View>: View {
    let title: String?
    let stale: Bool
    let content: Content

    init(_ title: String? = nil, stale: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.stale = stale
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Cards without a title still say when they're out of date.
            if title != nil || stale {
                HStack(alignment: .firstTextBaseline) {
                    if let title {
                        Text(title)
                            .font(.look(.title3))
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 0)
                    if stale { StaleBadge() }
                }
            }
            content
        }
        .lookCard()
    }
}

/// A row that leads somewhere: a symbol, words, and a chevron.
struct LinkLabel: View {
    let title: String
    let symbol: String
    let detail: String?

    init(_ title: String, symbol: String, detail: String? = nil) {
        self.title = title
        self.symbol = symbol
        self.detail = detail
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .foregroundStyle(Look.accent)
                .frame(width: 26)
                .accessibilityHidden(true)
            Text(title)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if let detail {
                Text(detail).foregroundStyle(Look.quiet)
            }
            Chevron()
        }
        .frame(minHeight: 32)
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}

/// A title's page: its picture melting into the paper, its name over the foot
/// of it, then what to do and what to know.
struct TitleScreen<Content: View>: View {
    let title: String
    let facts: String
    let wide: String?
    let poster: String?
    let content: Content

    init(title: String, facts: String, wide: String? = nil, poster: String?, @ViewBuilder content: () -> Content) {
        self.title = title
        self.facts = facts
        self.wide = wide
        self.poster = poster
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                TitleHero(title: title, facts: facts)
                content
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableWidth(720)
            .background(alignment: .top) {
                TitlePicture(wide: wide, poster: poster, showsPoster: true)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(Paper())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A card that opens another page.
struct LinkCard<Destination: View>: View {
    let title: String
    let symbol: String
    let detail: String?
    let destination: () -> Destination

    init(_ title: String, symbol: String, detail: String? = nil, @ViewBuilder destination: @escaping () -> Destination) {
        self.title = title
        self.symbol = symbol
        self.detail = detail
        self.destination = destination
    }

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            LinkLabel(title, symbol: symbol, detail: detail).lookCard(14)
        }
        .buttonStyle(.press)
    }
}

/// Details most visits don't need, folded away.
struct DetailsCard<Content: View>: View {
    let content: Content
    @State private var open = false

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 12) { content }
                .font(.subheadline)
                .padding(.top, 12)
        } label: {
            Text("Details").font(.look(.title3)).foregroundStyle(Color.primary)
        }
        .tint(Look.accent)
        .lookCard()
    }
}

/// Nothing yet, while it loads.
struct LoadingPage: View {
    var body: some View {
        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
    }
}

/// Shown on a section whose data couldn't be refreshed. Gentle on purpose:
/// stale data is still worth looking at.
struct StaleBadge: View {
    var body: some View {
        Label("Out of date", systemImage: "clock.arrow.circlepath")
            .font(.caption.weight(.medium))
            .foregroundStyle(Look.warn)
    }
}

/// A big number with a caption underneath.
struct StatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.look(.title2))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            Text(label)
                .font(.footnote)
                .foregroundStyle(Look.quiet)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Updated 2 min ago", from when the app last heard from the gateway.
struct UpdatedFooter: View {
    let updatedAt: Date?
    let stale: Bool

    var body: some View {
        VStack(spacing: 4) {
            if let updatedAt {
                // "Updated 2 minutes ago", redrawn every half minute rather
                // than ticking by the second.
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text("Updated \(updatedAt.formatted(.relative(presentation: .named)))")
                }
            }
            if stale {
                Text("Some sections are out of date; showing the last good data.")
            }
        }
        .font(.footnote)
        .foregroundStyle(Look.quiet)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

/// Shown on every tab when the gateway rejects this phone's token.
struct RepairBanner: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Card {
            Label("This phone was unpaired on the gateway.", systemImage: "link.badge.plus")
                .font(.subheadline.weight(.semibold))
            Text("Make a new code on the server with `treasurr-api pair`, then pair again.")
                .font(.footnote)
                .foregroundStyle(Look.quiet)
            Button("Pair again") { app.forget() }
                .buttonStyle(.mainSmall)
        }
    }
}
