import Foundation

/// Short, friendly numbers for cards and charts.
public enum Format {
    /// `4.19 TB`, `450 MB`.
    public static func bytes(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .decimal, spellsOutZero: false))
    }

    public static func bytes(_ value: Double) -> String {
        bytes(Int64(value.rounded()))
    }

    /// `3.9 MB/s`; `0 B/s` when idle.
    public static func speed(_ bytesPerSecond: Int64) -> String {
        bytesPerSecond <= 0 ? "0 B/s" : bytes(bytesPerSecond) + "/s"
    }

    /// `45 min`, `3.7 h`, `128 h`.
    public static func hours(_ value: Double) -> String {
        if value < 1 {
            return "\(Int((value * 60).rounded())) min"
        }
        if value < 100 {
            let rounded = (value * 10).rounded() / 10
            return rounded == rounded.rounded() ? "\(Int(rounded)) h" : "\(rounded) h"
        }
        return "\(Int(value.rounded())) h"
    }

    /// `99.93%`, `100%`.
    public static func percent(_ ratio: Double) -> String {
        let value = ratio * 100
        if value >= 100 { return "100%" }
        if value >= 99 { return String(format: "%.2f%%", value) }
        return String(format: "%.0f%%", value)
    }

    /// Whole percent for progress, rounded down (99.7% isn't done yet) but not
    /// fooled by float noise (1 - 1.1/2 is 0.4499…, which should read 45).
    public static func wholePercent(_ ratio: Double) -> Int {
        Int((min(max(ratio, 0), 1) * 100 + 1e-6).rounded(.down))
    }

    /// `1,237`.
    public static func count(_ value: Int) -> String {
        value.formatted(.number)
    }

    /// A place in a recording: `0:00`, `41:20`, `1:02:05`. Never negative.
    public static func clock(_ seconds: Int) -> String {
        let total = max(seconds, 0)
        let (h, m, s) = (total / 3600, total % 3600 / 60, total % 60)
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return h > 0 ? "\(h):\(two(m)):\(two(s))" : "\(m):\(two(s))"
    }

    /// A place in a recording in words, for VoiceOver: `41 minutes 20
    /// seconds`, `1 hour 2 minutes 5 seconds`, `0 seconds`. Never negative.
    public static func spokenClock(_ seconds: Int) -> String {
        let total = max(seconds, 0)
        let (h, m, s) = (total / 3600, total % 3600 / 60, total % 60)
        func unit(_ n: Int, _ word: String) -> String { n == 1 ? "1 \(word)" : "\(n) \(word)s" }
        var parts: [String] = []
        if h > 0 { parts.append(unit(h, "hour")) }
        if m > 0 { parts.append(unit(m, "minute")) }
        if s > 0 || parts.isEmpty { parts.append(unit(s, "second")) }
        return parts.joined(separator: " ")
    }

    /// A length in words: `41 minutes`, `1 hour 12 minutes`, `under a minute`.
    public static func spokenDuration(_ seconds: Int) -> String {
        let minutes = max(seconds, 0) / 60
        guard minutes > 0 else { return "under a minute" }
        func unit(_ n: Int, _ word: String) -> String { n == 1 ? "1 \(word)" : "\(n) \(word)s" }
        let (h, m) = (minutes / 60, minutes % 60)
        if h == 0 { return unit(m, "minute") }
        if m == 0 { return unit(h, "hour") }
        return unit(h, "hour") + " " + unit(m, "minute")
    }

    /// Arr `timeleft` (`hh:mm:ss` or `d.hh:mm:ss`) as `12m`, `1h 4m`, `2d 3h`.
    public static func timeLeft(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        var days = 0
        var clock = Substring(raw)
        if let dot = raw.firstIndex(of: "."), let d = Int(raw[..<dot]) {
            days = d
            clock = raw[raw.index(after: dot)...]
        }
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let (h, m, s) = (parts[0], parts[1], parts[2])
        if days > 0 { return "\(days)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m" }
        return "\(s)s"
    }
}
