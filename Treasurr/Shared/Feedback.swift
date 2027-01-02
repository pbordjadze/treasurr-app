import SwiftUI
import TreasurrKit

/// "Ready to watch", "Downloading 45%", "Waiting for approval": a colored
/// label, with a progress bar while downloading.
struct StateBadge: View {
    let state: MediaState
    /// One line in rows; nil on detail screens, where it wraps.
    var lineLimit: Int? = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(state.label, systemImage: Self.symbol(state.tone))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Self.color(state.tone))
                .lineLimit(lineLimit)
            if let progress = state.progress {
                ProgressLine(value: progress, tint: Self.color(state.tone))
                    .frame(maxWidth: 160)
            }
        }
    }

    static func color(_ tone: MediaState.Tone) -> Color {
        switch tone {
        case .ready: Look.good
        case .working: Look.accent
        case .waiting: Look.warn
        case .problem: Look.bad
        case .quiet: Look.quiet
        }
    }

    static func symbol(_ tone: MediaState.Tone) -> String {
        switch tone {
        case .ready: "checkmark.circle.fill"
        case .working: "arrow.down.circle.fill"
        case .waiting: "hourglass"
        case .problem: "xmark.circle.fill"
        case .quiet: "circle.dashed"
        }
    }
}

/// A failed refresh, shown quietly above whatever was loaded before.
struct ErrorRow: View {
    let error: APIError

    var body: some View {
        Label(error.localizedDescription, systemImage: "wifi.exclamationmark")
            .font(.footnote)
            .foregroundStyle(Look.quiet)
    }
}

/// The repair banner above a list: as a heading, so it has no row behind it.
struct ListRepairBanner: View {
    var body: some View {
        Section {} header: {
            RepairBanner().textCase(nil).foregroundStyle(Color.primary)
        }
    }
}
