import SwiftUI

/// The rounded card every home and stats section sits in.
struct Card<Content: View>: View {
    let title: String?
    let systemImage: String?
    let stale: Bool
    let content: Content

    init(
        _ title: String? = nil, systemImage: String? = nil, stale: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.stale = stale
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Cards without a title still say when they're out of date.
            if title != nil || stale {
                HStack {
                    if let title, let systemImage {
                        Label(title, systemImage: systemImage)
                    } else if let title {
                        Text(title)
                    }
                    Spacer()
                    if stale { StaleBadge() }
                }
                .font(.headline)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Shown on a section whose data couldn't be refreshed. Gentle on purpose:
/// stale data is still worth looking at.
struct StaleBadge: View {
    var body: some View {
        Label("Out of date", systemImage: "clock.arrow.circlepath")
            .font(.caption2.weight(.medium))
            .foregroundStyle(.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.orange.opacity(0.12), in: Capsule())
    }
}

/// A big number with a caption underneath.
struct StatTile: View {
    let value: String
    let label: String
    var systemImage: String?
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.subheadline)
                    .foregroundStyle(tint)
            }
            Text(value)
                .font(.system(.title2, design: .rounded).weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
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
        .font(.caption)
        .foregroundStyle(.secondary)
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
                .foregroundStyle(.secondary)
            Button("Pair again") { app.forget() }
                .buttonStyle(.borderedProminent)
        }
    }
}
