import Foundation

// Films and episodes playing in Paul's TV (D41).

/// A film or an episode, and how far they are. `kind`, `title` and `poster` are
/// the film's or the show's.
public struct FamilyVideo: Codable, Sendable, Hashable, Identifiable {
    public let itemId: String
    public let kind: MediaKind
    public let tmdbId: Int
    public let title: String
    public let poster: String?
    public let season: Int?
    public let episode: Int?
    /// The episode's own.
    public let name: String?
    public let about: String?
    public let seconds: Int
    /// Seconds in.
    public internal(set) var at: Int
    public let watched: Bool?

    public var id: String { itemId }

    /// "Season 2, episode 3"; nil for a film.
    public var place: String? {
        guard kind == .tv, let episode else { return nil }
        guard let season, season > 0 else { return "Special \(episode)" }
        return "Season \(season), episode \(episode)"
    }

    /// "S2, episode 3", where there's less room.
    public var shortPlace: String? {
        guard kind == .tv, let episode else { return nil }
        guard let season, season > 0 else { return "Special \(episode)" }
        return "S\(season), episode \(episode)"
    }

    /// In the middle of it, not just opened or at the credits.
    public var started: Bool { at >= 10 && (seconds <= 0 || at < seconds - 10) }

    /// On the big button.
    public var watchLabel: String {
        let word = started ? "Keep watching" : "Watch"
        return shortPlace.map { "\(word) \($0)" } ?? word
    }

    /// 0–1, once they've started.
    public var progress: Double? {
        started && seconds > 0 ? min(Double(at) / Double(seconds), 1) : nil
    }

    /// "1 h 5 min left", or how long it is.
    public var length: String? {
        guard seconds > 0 else { return nil }
        let left = started ? seconds - at : seconds
        let (hours, minutes) = max(1, Int((Double(left) / 60).rounded())).quotientAndRemainder(dividingBy: 60)
        let time = hours == 0 ? "\(minutes) min" : minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min"
        return started ? "\(time) left" : time
    }

    public var asTitle: FamilyTitle {
        FamilyTitle(kind: kind, tmdbId: tmdbId, title: title, poster: poster, status: FamilyStatus(stage: .ready), itemId: nil)
    }
}

/// A sound or subtitle track.
public struct FamilyTrack: Decodable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let name: String
    public let on: Bool
    /// Drawn into the picture: the film starts again with it.
    public let picture: Bool
    /// Has to be taken out of the film first, which takes minutes.
    public let waits: Bool

    private enum CodingKeys: CodingKey { case id, name, on, picture, waits }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(Int.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        on = try values.decodeIfPresent(Bool.self, forKey: .on) ?? false
        picture = try values.decodeIfPresent(Bool.self, forKey: .picture) ?? false
        waits = try values.decodeIfPresent(Bool.self, forKey: .waits) ?? false
    }
}

/// A part people skip, in seconds.
public struct FamilySkip: Decodable, Sendable, Hashable {
    public enum Kind: String, Sendable {
        case recap, intro, credits
    }

    /// nil: a newer server's.
    public let kind: Kind?
    public let from: Int
    public let to: Int

    private enum CodingKeys: CodingKey { case kind, from, to }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        kind = Kind(rawValue: try values.decode(String.self, forKey: .kind))
        from = try values.decode(Int.self, forKey: .from)
        to = try values.decode(Int.self, forKey: .to)
    }
}

/// What the button for it does.
public enum SkipOffer: Sendable, Hashable {
    case to(Int, String)
    case next

    public var label: String {
        switch self {
        case .to(_, let label): label
        case .next: "Next episode"
        }
    }
}

/// A film or episode playing on this phone. `url` is for the system player; it
/// starts at `video.at`.
public struct PlayStart: Decodable, Sendable, Hashable {
    public let id: String
    public let url: URL
    public let video: FamilyVideo
    @OrEmpty public var sound: [FamilyTrack]
    @OrEmpty public var subtitles: [FamilyTrack]
    public let next: FamilyVideo?
    @OrEmpty public var skips: [FamilySkip]

    /// What can be skipped at this moment. Credits with nothing after them lead
    /// to the next episode; after a film's there's nothing to skip to.
    public func offer(at place: Double) -> SkipOffer? {
        guard let skip = skips.first(where: { Double($0.from) <= place && place < Double($0.to) - 3 }) else { return nil }
        switch skip.kind {
        case .recap: return .to(skip.to, "Skip recap")
        case .intro: return .to(skip.to, "Skip intro")
        case .credits:
            if skip.to < video.seconds { return .to(skip.to, "Skip credits") }
            return next == nil ? nil : .next
        case nil: return nil
        }
    }
}

struct FamilyVideoList: Decodable {
    @OrEmpty var videos: [FamilyVideo]
}

struct FamilyEpisodeList: Decodable {
    @OrEmpty var episodes: [FamilyVideo]
}

struct PlayAsk: Encodable, Equatable {
    var itemId: String
    var at: Int?
    var sound: Int?
    var subtitles: Int?
    var av1 = false
}

private struct PlayProgress: Encodable {
    let id: String
    let at: Int
    let paused: Bool
    let subtitles: Bool
}

/// How the subtitles that wait are.
enum WaitingSubtitles: String {
    case ready, coming, failed
}

private struct PlayAnswer: Decodable {
    let subtitles: String?
}

extension APIClient {
    func familyContinue() async throws -> (FamilyVideoList, Data) {
        let data = try await fetch("/v1/family/continue")
        return (try Self.decode(FamilyVideoList.self, from: data), data)
    }

    /// What Watch on a title's page starts.
    public func familyWhatToPlay(_ kind: MediaKind, _ tmdbId: Int) async throws -> FamilyVideo {
        try await get("/v1/family/titles/\(kind.rawValue)/\(tmdbId)/play")
    }

    public func familyEpisodes(show tmdbId: Int, season: Int) async throws -> [FamilyVideo] {
        let list: FamilyEpisodeList = try await get("/v1/family/titles/tv/\(tmdbId)/episodes", query: ["season": "\(season)"])
        return list.episodes
    }

    func familyPlay(_ ask: PlayAsk) async throws -> PlayStart {
        var request = try makeRequest("/v1/family/play", query: [:], method: "POST", body: try JSONEncoder().encode(ask))
        request.timeoutInterval = 65
        return try Self.decode(PlayStart.self, from: try await send(request))
    }

    /// `subtitles`: they want some that wait.
    func familyPlayProgress(id: String, at: Int, paused: Bool, subtitles: Bool) async throws -> WaitingSubtitles? {
        let here = PlayProgress(id: id, at: at, paused: paused, subtitles: subtitles)
        let data = try await fetch("/v1/family/play", method: "PUT", body: try JSONEncoder().encode(here))
        return (try? JSONDecoder().decode(PlayAnswer.self, from: data))?.subtitles.flatMap(WaitingSubtitles.init)
    }

    func familyStopPlaying(id: String, at: Int) async throws {
        _ = try await fetch("/v1/family/play", query: ["id": id, "at": "\(at)"], method: "DELETE")
    }
}
