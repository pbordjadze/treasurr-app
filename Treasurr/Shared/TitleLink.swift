import SwiftUI
import TreasurrKit

/// The screen a movie or show opens: Radarr's or Sonarr's when the item came
/// from there (a download, the calendar), otherwise Seerr's detail, which links
/// on to the Arr once the title is in the library.
enum TitleDestination: View {
    case radarr(Int, title: String)
    case sonarr(Int, title: String)
    case seerr(MediaRef, title: String)

    /// Nil when the gateway didn't know the ids (older items, deleted titles).
    init?(app: String? = nil, arrId: Int? = nil, media: MediaRef?, title: String) {
        if let arrId, app == "radarr" {
            self = .radarr(arrId, title: title)
        } else if let arrId, app == "sonarr" {
            self = .sonarr(arrId, title: title)
        } else if let media {
            self = .seerr(media, title: title)
        } else {
            return nil
        }
    }

    var body: some View {
        switch self {
        case .radarr(let id, let title):
            ArrMovieView(id: id, title: title)
        case .sonarr(let id, let title):
            ArrSeriesView(id: id, title: title)
        case .seerr(let media, let title):
            MediaDetailView(
                kind: media.kind, tmdbId: media.tmdbId,
                preview: MediaSummary(title: title, year: nil, posterPath: nil))
        }
    }
}

/// A row that opens its title when there's somewhere to go, and is plain
/// otherwise. In cards, add `.buttonStyle(.plain)` so the row keeps its colors.
struct TitleLink<Label: View>: View {
    let destination: TitleDestination?
    let label: Label

    init(_ destination: TitleDestination?, @ViewBuilder label: () -> Label) {
        self.destination = destination
        self.label = label()
    }

    var body: some View {
        if let destination {
            NavigationLink {
                destination
            } label: {
                label.contentShape(Rectangle())
            }
        } else {
            label
        }
    }
}
