import Foundation

/// A pairing link from the QR code the server prints:
/// `treasurr://pair?url=https%3A%2F%2Fexample.com%2Ftreasurr&code=ABCDE23456`.
public struct PairingLink: Equatable, Sendable, Identifiable {
    public let baseURL: URL
    public let code: String

    public var id: String { baseURL.absoluteString + "#" + code }

    /// The code as the server shows it, `ABCDE-23456`.
    public var displayCode: String { String(code.prefix(5)) + "-" + String(code.dropFirst(5)) }

    public init(baseURL: URL, code: String) {
        self.baseURL = baseURL
        self.code = code
    }

    public init?(url: URL) {
        guard url.scheme?.lowercased() == "treasurr", url.host()?.lowercased() == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let server = items.first(where: { $0.name == "url" })?.value,
              let base = Self.validBaseURL(server),
              let rawCode = items.first(where: { $0.name == "code" })?.value,
              let code = Self.normalizeCode(rawCode)
        else { return nil }
        self.init(baseURL: base, code: code)
    }

    /// Accepts a scanned string, which should be a pairing link.
    public init?(scanned: String) {
        guard let url = URL(string: scanned.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(url: url)
    }

    /// Codes are 10 characters from the gateway's alphabet, shown as `ABCDE-23456`.
    /// Case, dashes and spaces don't matter.
    public static func normalizeCode(_ raw: String) -> String? {
        let allowed = Set("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let cleaned = raw.uppercased().filter { $0 != "-" && !$0.isWhitespace }
        guard cleaned.count == 10, cleaned.allSatisfy({ allowed.contains($0) }) else { return nil }
        return cleaned
    }

    /// The gateway's base URL: HTTPS only, a host, no credentials, query or
    /// fragment. A trailing slash is dropped. A bare host gets `https://`.
    public static func validBaseURL(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let components = URLComponents(string: text),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil
        else { return nil }
        return components.url
    }

    public var host: String {
        baseURL.host() ?? baseURL.absoluteString
    }
}
