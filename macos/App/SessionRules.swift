import Foundation

// Session Monitor 3.3 (build 20) rules, ported from claude-sessions-widget Shared/Fmt.swift and
// Shared/Rules.swift (the session parts). Renamed where they clash with Fleet's: Clock → SClock,
// Fmt → SFmt, Rules → SessionRules; its Tone.neutral is Fleet's .gray.

/// "Now" for every age/stale rule. Corrected by the server's clock (skew) and frozen in --snapshot mode.
enum SClock {
    static var fixed: Date? = nil
    static var skew: TimeInterval = 0
    static var now: Date { fixed ?? Date().addingTimeInterval(skew) }
    /// Learns the offset between this Mac and the server; ignores differences under 2 s.
    static func learn(server: Date) { let d = server.timeIntervalSince(Date()); skew = abs(d) > 2 ? d : 0 }
}

/// Session formatting, 12-hour clock. Same rules as the sessions dashboard's model.js, in Asia/Hebron
/// like the rest of this window (b20 used Asia/Jerusalem).
enum SFmt {
    static let tz = Fmt.zone
    private static func df(_ f: String) -> DateFormatter {
        let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.timeZone = tz; d.dateFormat = f; return d
    }
    private static let fTime = df("h:mm a"), fWeekday = df("EEE"), fMonthDay = df("MMM d")
    private static let isoFrac: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let iso = ISO8601DateFormatter()
    private static let httpDate: DateFormatter = { let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.timeZone = TimeZone(identifier: "GMT"); d.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"; return d }()
    private static var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c }

    /// Tolerant parse: ISO with any fraction length (Python sends microseconds), naive ISO (treated as UTC), epoch s/ms.
    static func date(_ s: String?) -> Date? {
        guard var x = s?.trimmingCharacters(in: .whitespacesAndNewlines), !x.isEmpty else { return nil }
        if let n = Double(x) { return Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n) }
        if let r = x.range(of: #"\.\d+"#, options: .regularExpression) {
            var frac = String(x[r].prefix(4))
            while frac.count < 4 { frac += "0" }
            x.replaceSubrange(r, with: frac)
        }
        if x.range(of: #"(Z|[+-]\d{2}:?\d{2})$"#, options: .regularExpression) == nil, x.contains("T") { x += "Z" }
        return isoFrac.date(from: x) ?? iso.date(from: x)
    }
    static func parseHTTPDate(_ s: String?) -> Date? { guard let s else { return nil }; return httpDate.date(from: s) }
    static func isoString(_ d: Date) -> String { isoFrac.string(from: d) }

    static func sameDay(_ a: Date, _ b: Date) -> Bool { cal.isDate(a, inSameDayAs: b) }
    /// "7:09 PM"
    static func clock(_ d: Date) -> String { fTime.string(from: d) }
    static func clock(_ s: String?) -> String { guard let d = date(s) else { return "" }; return clock(d) }
    /// Today: "7:09 PM"; other days: "Oct 26, 4:01 PM".
    static func stamp(_ d: Date, now: Date = SClock.now) -> String { sameDay(d, now) ? clock(d) : "\(fMonthDay.string(from: d)), \(clock(d))" }
    static func stamp(_ s: String?, now: Date = SClock.now) -> String { guard let d = date(s) else { return "" }; return stamp(d, now: now) }
    /// Reset times: today "7:09 PM"; within 6 days "Wed 1:00 PM"; later "Nov 3".
    static func when(_ s: String?, now: Date = SClock.now) -> String {
        guard let d = date(s) else { return "" }
        if sameDay(d, now) { return clock(d) }
        return abs(d.timeIntervalSince(now)) < 6 * 86400 ? "\(fWeekday.string(from: d)) \(clock(d))" : fMonthDay.string(from: d)
    }
    static func dur(_ x: Double?) -> String {
        guard let x, x.isFinite else { return "" }
        let s = max(0, Int(x)), h = s / 3600, m = (s % 3600) / 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
    static func ago(_ x: Double?) -> String {
        guard let x, x.isFinite else { return "" }
        let s = max(0, Int(x))
        return s < 60 ? "\(s)s" : s < 3600 ? "\(s / 60)m" : s < 172800 ? dur(Double(s)) : "\(s / 86400)d"
    }
    static func money(_ x: Double?) -> String { guard let x, x.isFinite else { return "–" }; return String(format: "$%.2f", x) }
    static func num(_ x: Double?) -> String {
        guard let x else { return "–" }
        return x >= 1e6 ? String(format: "%.1fM", x / 1e6) : x >= 1e3 ? String(format: "%.1fk", x / 1e3) : String(Int(x))
    }

    private static let modelLabels: [String: String] = [
        "claude-opus-5-5": "Opus 5.5", "claude-opus-5": "Opus 5", "claude-opus-4-8": "Opus 4.8",
        "claude-opus-4-7": "Opus 4.7", "claude-opus-4-6": "Opus 4.6", "claude-opus-4-5": "Opus 4.5",
        "claude-sonnet-5-5": "Sonnet 5.5", "claude-sonnet-5": "Sonnet 5",
        "claude-sonnet-4-6": "Sonnet 4.6", "claude-sonnet-4-5": "Sonnet 4.5", "claude-sonnet": "Sonnet",
        "claude-haiku-5-5": "Haiku 5.5", "claude-haiku-4-5": "Haiku 4.5",
        "claude-fable-5-2": "Fable 5.2", "claude-fable-5-1": "Fable 5.1", "claude-fable-5": "Fable 5",
        "grok-4.7": "Grok 4.7", "grok-4.7-fast": "Grok 4.7 Fast",
        "gpt-6.1-sol": "GPT-6.1 Sol", "gpt-6.2-sol": "GPT-6.2 Sol", "gpt-6-sol": "GPT-6 Sol",
        "gemini-4-neon": "Gemini 4 Neon", "gemini-4-argon": "Gemini 4 Argon", "muse-wonder": "Muse Wonder"
    ]
    static func modelKey(_ raw: String?) -> String {
        let s = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.isEmpty { return "" }
        if modelLabels[s] != nil { return s }
        return modelLabels.keys.sorted { $0.count > $1.count }.first { s == $0 || s.hasPrefix($0 + "-") || s.hasPrefix($0 + "@") } ?? ""
    }
    /// Lead model + effort, e.g. "Opus 5.5 high". Empty when the run has no model.
    static func modelLabel(_ model: String?, effort: String?) -> String {
        let key = modelKey(model)
        var name = key.isEmpty ? (model ?? "").replacingOccurrences(of: "^claude-", with: "", options: .regularExpression).replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces) : (modelLabels[key] ?? "")
        if name.isEmpty { return "" }
        if key.isEmpty { name = name.capitalized }
        let eff = (effort ?? "").trimmingCharacters(in: .whitespaces)
        return eff.isEmpty ? name : "\(name) \(eff)"
    }
    static func tokenTotal(input: Double?, output: Double?, cacheRead: Double?, cacheWrite: Double?) -> Double? {
        let parts = [input, output, cacheRead, cacheWrite]
        if parts.allSatisfy({ $0 == nil }) { return nil }
        return parts.reduce(0) { $0 + ($1 ?? 0) }
    }
    /// "Opus 5.5 high · 1.2M tok · ~$4.80". Missing tokens/cost are left out (just the model), never invented.
    static func metaLine(model: String?, effort: String?, input: Double?, output: Double?, cacheRead: Double?, cacheWrite: Double?, cost: Double?) -> String {
        let label = modelLabel(model, effort: effort)
        let tot = tokenTotal(input: input, output: output, cacheRead: cacheRead, cacheWrite: cacheWrite)
        let tok = tot.map { "\(num($0)) tok" }
        let money = cost.flatMap { $0.isFinite ? "~\(self.money($0))" : nil }
        let tail = [tok, money].compactMap { $0 }.joined(separator: " · ")
        if tail.isEmpty { return label.isEmpty ? "–" : label }
        return label.isEmpty ? tail : "\(label) · \(tail)"
    }

}

/// Display rules for sessions. Mirrors the sessions dashboard's model.js.
enum SessionRules {
    static let boxSilent: TimeInterval = 20 * 60        // no push from the box for this long = box silent

    static let cardNames = ["claudeAgent": "Main Claude", "claudeAdmin": "Admin Claude", "claudeApi": "Claude API", "codex": "Codex", "cursor": "Cursor"]

    /// Maps an account id, card name, T3 instance id or session account label to one card key. Order matters:
    /// Claude API (backup) must not be counted as Main Claude.
    static func acctKey(_ x: String?) -> String {
        let v = (x ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if v.isEmpty { return "" }
        func has(_ p: String) -> Bool { v.range(of: p, options: .regularExpression) != nil }
        if v.contains("admin") { return "claudeAdmin" }
        if has(#"claude ?api|claudeapi|pay-per-use|\bbackup\b"#) { return "claudeApi" }
        if v.contains("cursor") || v.contains("grok") { return "cursor" }
        if v.contains("codex") || v.contains("chatgpt") { return "codex" }
        if has(#"claudemax|claudeagent|\bmain\b|^claude"#) { return "claudeAgent" }
        return v
    }
    static func ownerName(_ o: String?) -> String {
        let s = (o ?? "").trimmingCharacters(in: .whitespaces)
        return (s.isEmpty || s == "Unassigned" || s == "?") ? "" : s
    }
    static func label(_ s: String?) -> String { (s ?? "").components(separatedBy: " (").first ?? "" }
}

// MARK: - Session status vocabulary

struct StatusInfo { var key: String; var label: String; var tone: Tone }

enum Status {
    static func of(_ status: String?, stale: Bool, waiting: Bool) -> StatusInfo {
        switch status ?? "" {
        case "running":
            if stale { return StatusInfo(key: "stale", label: "Working?", tone: .amber) }
            if waiting { return StatusInfo(key: "waiting", label: "Waiting", tone: .green) }
            return StatusInfo(key: "running", label: "Running", tone: .green)
        case "in_review": return StatusInfo(key: "in_review", label: "In review", tone: .violet)
        case "paused_limit": return StatusInfo(key: "paused_limit", label: "Paused", tone: .amber)
        case "stopped_early": return StatusInfo(key: "stopped_early", label: "Stopped early", tone: .red)
        case "failed": return StatusInfo(key: "failed", label: "Failed", tone: .red)
        case "stopped": return StatusInfo(key: "stopped", label: "Stopped", tone: .amber)
        case "finished": return StatusInfo(key: "finished", label: "Done", tone: .gray)
        case "resumed": return StatusInfo(key: "resumed", label: "Resumed", tone: .gray)
        case "aborted": return StatusInfo(key: "aborted", label: "Aborted", tone: .gray)
        default: return StatusInfo(key: "unknown", label: "Unknown", tone: .gray)
        }
    }
}
