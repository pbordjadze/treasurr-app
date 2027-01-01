import Foundation

/// The last good response for each screen, so the app opens on data instead of a
/// spinner. Lives in Caches (the system may purge it) and is cleared on unpair.
public struct ResponseCache: Sendable {
    /// Where the files go; nil keeps nothing (tests, previews).
    public let directory: URL?

    public init(directory: URL?) {
        self.directory = directory
    }

    public static let shared = ResponseCache(
        directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appending(path: "responses", directoryHint: .isDirectory))

    public static let disabled = ResponseCache(directory: nil)

    private func file(_ key: String) -> URL? {
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return directory?.appending(path: String(safe) + ".json")
    }

    public func read(_ key: String) -> Data? {
        guard let url = file(key) else { return nil }
        return try? Data(contentsOf: url)
    }

    public func write(_ key: String, _ data: Data) {
        guard let directory, let url = file(key) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: url, options: [.atomic])
        #endif
    }

    /// Decodes a cached gateway or passthrough response, if there is a readable one.
    public func decoded<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = read(key) else { return nil }
        return try? APIClient.decode(type, from: data)
    }

    public func clear() {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory)
    }
}
