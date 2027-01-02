import SwiftUI
import TreasurrKit

/// Loads gateway posters with the bearer token (so plain `AsyncImage` won't do)
/// and TMDB artwork without it, keeps them in memory, and remembers which items
/// have no artwork.
@MainActor
final class ImageLoader {
    static let shared = ImageLoader()

    var client: APIClient? {
        didSet {
            cache.removeAllObjects()
            missing.removeAll()
        }
    }

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, any Error>] = [:]
    private var missing: Set<String> = []

    private init() {
        cache.totalCostLimit = 120_000_000  // decoded pixels
    }

    func cached(_ path: String) -> UIImage? {
        cache.object(forKey: path as NSString)
    }

    /// `path` is a gateway image path (sent with the token) or a TMDB image URL
    /// from Seerr (fetched directly, without it).
    func image(_ path: String) async -> UIImage? {
        if let hit = cached(path) { return hit }
        guard !missing.contains(path) else { return nil }
        let task: Task<UIImage?, any Error>
        if let running = inFlight[path] {
            task = running
        } else if TMDB.isImageURL(path) {
            task = Task { await Self.decoded(try await TMDB.image(path)) }
            inFlight[path] = task
        } else if let client {
            task = Task { await Self.decoded(try await client.image(path)) }
            inFlight[path] = task
        } else {
            return nil
        }
        defer { inFlight[path] = nil }
        do {
            guard let image = try await task.value else { return nil }
            let pixels = image.size.width * image.scale * image.size.height * image.scale
            cache.setObject(image, forKey: path as NSString, cost: Int(pixels) * 4)
            return image
        } catch let error as APIError {
            // 404: the item has no artwork. Don't ask again this session.
            if case .server(404, _, _) = error { missing.insert(path) }
            return nil
        } catch {
            return nil
        }
    }

    /// Decoded off the main thread. Otherwise it happens there, the first time
    /// each picture shows, and scrolling stutters.
    private static func decoded(_ data: Data) async -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        return await image.byPreparingForDisplay() ?? image
    }
}

/// A poster from a gateway path, with a placeholder while loading or when there's no art.
struct PosterImage: View {
    let path: String?
    var symbol = "film"
    /// Fit instead of fill, for logos (Live TV channels) that mustn't be cropped.
    var fit = false

    @State private var image: UIImage?
    /// What `image` is a picture of.
    @State private var shownPath: String?

    init(path: String?, symbol: String = "film", fit: Bool = false) {
        self.path = path
        self.symbol = symbol
        self.fit = fit
        let cached = path.flatMap { ImageLoader.shared.cached($0) }
        _image = State(initialValue: cached)
        _shownPath = State(initialValue: cached == nil ? nil : path)
    }

    var body: some View {
        // The image fills an overlay, so the poster is exactly the size it's
        // given: a filled image in a ZStack reports its own, wider size and
        // pushes the screen's content off the edge.
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: fit ? .fit : .fill)
                        .padding(fit ? 4 : 0)
                        .transition(.opacity)
                } else {
                    Image(systemName: symbol)
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                }
            }
            .clipped()
        .task(id: path) {
            guard path != shownPath || image == nil else { return }
            // Never the last title's picture while this one loads.
            image = path.flatMap { ImageLoader.shared.cached($0) }
            shownPath = path
            guard let path, image == nil else { return }
            let loaded = await ImageLoader.shared.image(path)
            guard !Task.isCancelled, let loaded else { return }
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
    }
}
