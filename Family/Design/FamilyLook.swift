import SwiftUI
import TreasurrKit

/// "phone" or "iPad", for sentences about this device.
enum ThisDevice {
    @MainActor static var word: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "phone"
    }
}

/// How a status looks: a color and a symbol to go with the words.
extension FamilyStatus {
    var color: Color {
        switch stage {
        case .ready, .partial, .downloading, .approved, .unknown: Look.accent
        case .waiting, .failed: Look.warn
        case .declined, .unavailable: Look.quiet
        case .none: .primary
        }
    }

    var symbol: String {
        switch stage {
        case .ready: "play.fill"
        case .partial: "circle.lefthalf.filled"
        case .downloading: "arrow.down"
        case .approved, .unknown: "paperplane.fill"
        case .waiting: "hourglass"
        case .failed: "exclamationmark.triangle.fill"
        case .declined: "hand.raised.fill"
        case .none: "plus"
        case .unavailable: "nosign"
        }
    }
}

extension MediaKind {
    var symbol: String { self == .tv ? "tv" : "film" }
}

/// A poster with a line under it, for shelves and grids.
struct FamilyPosterTile: View {
    let title: FamilyTitle
    /// Its status under the poster; the title's name otherwise.
    let status: FamilyStatus?
    let width: CGFloat?

    init(title: FamilyTitle, status: FamilyStatus? = nil, width: CGFloat? = nil) {
        self.title = title
        self.status = status
        self.width = width
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            LookPoster(title.posterURL, symbol: title.kind.symbol, width: width)
                .overlay {
                    if status != nil, title.posterURL == nil {
                        Text(title.title)
                            .font(.look(.callout))
                            .multilineTextAlignment(.center)
                            .lineLimit(5)
                            .padding(8)
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                }
            if let status {
                HStack(spacing: 5) {
                    Image(systemName: status.symbol).imageScale(.small)
                    Text(status.short)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(status.color)
            } else {
                Text(title.title)
                    .font(.footnote.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: width, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title.title, title.year, status?.label].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
    }
}
