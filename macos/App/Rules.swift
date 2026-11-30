import Foundation

// Small shared rules: the Grok chat deep link, colour families and Fleet time formatting
// (ported from src/shared/time.ts). No I/O here.

enum Rules {
    /// Deep link Avi clicks. Opens whichever Grok Bot account the app is signed into, so the label names the account.
    static func openURL(botId: String) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let id = botId.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "grokbot://app/v1/agent?id=\(id)")
    }

    static func openLabel(_ account: FleetAccount) -> String { "Open chat · \(account.label)" }
}

/// Colour families. Theme.swift maps each to a foreground, tint and fill.
enum Tone: Hashable {
    case red, amber, pink, blue, green, violet, gray, sky, indigo
}

/// Wall-clock times are shown in Asia/Hebron, the same as the web dashboard.
enum Fmt {
    static let zone = TimeZone(identifier: "Asia/Hebron") ?? .current

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = format
        return f
    }

    private static let clockFmt = formatter("h:mm a")
    private static let dayKeyFmt = formatter("yyyy-MM-dd")
    private static let shortDateFmt = formatter("MMM d")
    private static let weekdayFmt = formatter("EEE")
    private static let fullFmt = formatter("EEE, MMM d, h:mm a")

    static func date(_ ms: Double) -> Date { Date(timeIntervalSince1970: ms / 1000) }

    static func isSameDay(_ a: Double, _ b: Double) -> Bool {
        dayKeyFmt.string(from: date(a)) == dayKeyFmt.string(from: date(b))
    }

    /// "8:02 PM".
    static func clock(_ at: Double) -> String { clockFmt.string(from: date(at)) }

    /// "Tue, Nov 24, 8:02 PM".
    static func full(_ at: Double) -> String { fullFmt.string(from: date(at)) }

    /// "now", "14m", "3h", "2d". Future times read as "now".
    static func age(_ at: Double, now: Double) -> String {
        let seconds = (now - at) / 1000
        if seconds < 45 { return "now" }
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        return "\(hours / 24)d"
    }

    /// Reset label: a clock today, a weekday within a week, otherwise "Dec 1".
    static func reset(_ at: Double, now: Double) -> String {
        if isSameDay(at, now) { return clock(at) }
        let days = ((at - now) / 86_400_000).rounded()
        if days >= -1 && days <= 6 { return weekdayFmt.string(from: date(at)) }
        return shortDateFmt.string(from: date(at))
    }
}
