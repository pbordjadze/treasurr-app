import Foundation

/// Types that have an obvious empty value, so `@OrEmpty` can stand in for a
/// missing or `null` field.
public protocol EmptyDefault {
    init()
}

extension Array: EmptyDefault {}
extension Dictionary: EmptyDefault {}

/// Decodes a missing or `null` collection as empty. The gateway is written in Go,
/// where an empty slice can be encoded as `null`, and sections that haven't been
/// collected yet may be missing.
@propertyWrapper
public struct OrEmpty<Value: Decodable & Sendable & EmptyDefault>: Decodable, Sendable {
    public var wrappedValue: Value

    public init(wrappedValue: Value) {
        self.wrappedValue = wrappedValue
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        wrappedValue = try container.decodeNil() ? Value() : container.decode(Value.self)
    }
}

extension OrEmpty: Equatable where Value: Equatable {}
extension OrEmpty: Hashable where Value: Hashable {}

extension KeyedDecodingContainer {
    public func decode<Value>(_ type: OrEmpty<Value>.Type, forKey key: Key) throws -> OrEmpty<Value> {
        try decodeIfPresent(type, forKey: key) ?? OrEmpty(wrappedValue: Value())
    }
}

/// Timestamps from the gateway: RFC 3339 in UTC with anywhere from 0 to 9
/// fractional digits (Go writes up to 9, Jellyfin-sourced dates have 7).
/// `ISO8601DateFormatter` only copes with up to 3, so the fraction is parsed
/// separately.
public enum GatewayDate {
    public static func parse(_ string: String) -> Date? {
        var main = string
        var fraction = 0.0
        if let dot = string.firstIndex(of: ".") {
            var end = string.index(after: dot)
            while end < string.endIndex, string[end].isASCII, string[end].isNumber {
                end = string.index(after: end)
            }
            fraction = Double("0" + String(string[dot..<end])) ?? 0
            main = String(string[..<dot]) + String(string[end...])
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: main) else { return nil }
        return date.addingTimeInterval(fraction)
    }
}

/// Day keys like `"2026-10-04"` (the gateway's timezone). Returned as noon on that
/// calendar day locally, which keeps charts away from midnight/DST edges.
public enum GatewayDay {
    public static func parse(_ string: String) -> Date? {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)
        return Calendar.current.date(from: components)
    }
}

extension JSONDecoder {
    /// A decoder configured for gateway responses.
    public static func gateway() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = GatewayDate.parse(string) else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "Not an RFC 3339 timestamp: \(string)")
            }
            return date
        }
        return decoder
    }
}
