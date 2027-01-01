import SwiftUI
import TreasurrKit

/// "Ready to watch", "Downloading 45%", "Waiting for approval": a coloured
/// label, with a progress bar while downloading.
struct StateBadge: View {
    let state: MediaState
    /// One line in rows; nil on detail screens, where it wraps.
    var lineLimit: Int? = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(state.label, systemImage: Self.symbol(state.tone))
                .font(.caption.weight(.semibold))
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
        case .ready: .green
        case .working: .blue
        case .waiting: .orange
        case .problem: .red
        case .quiet: .secondary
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
            .foregroundStyle(.secondary)
    }
}

/// The repair banner, sized for a list.
struct ListRepairBanner: View {
    var body: some View {
        Section {
            RepairBanner()
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        }
    }
}
