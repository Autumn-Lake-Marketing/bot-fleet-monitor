import Foundation

// Session Monitor 3.3 (build 20) sessions feed, ported from claude-sessions-widget
// (Shared/Model.swift wrappers, App/Models.swift). GET /api/sessions on the sessions dashboard set in
// Settings. Every field is optional and decodes leniently, so one odd value never blanks the window.

// MARK: - Lenient decoding
// Every server field decodes to nil (or an empty list) when it is missing, null or of an unexpected type, and list
// elements that fail to decode are skipped, so one odd value can never blank the whole window or the widget.
// Unknown fields are ignored (Codable default).

@propertyWrapper struct Opt<T: Codable>: Codable {
    var wrappedValue: T?
    init(wrappedValue: T?) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws { wrappedValue = try? decoder.singleValueContainer().decode(T.self) }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        if let v = wrappedValue { try c.encode(v) } else { try c.encodeNil() }
    }
}

/// Number that may arrive as a JSON number or a numeric string.
@propertyWrapper struct Num: Codable {
    var wrappedValue: Double?
    init(wrappedValue: Double?) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws {
        let c = try? decoder.singleValueContainer()
        if let v = try? c?.decode(Double.self) { wrappedValue = v }
        else if let s = try? c?.decode(String.self), let v = Double(s.trimmingCharacters(in: .whitespaces)) { wrappedValue = v }
        else { wrappedValue = nil }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        if let v = wrappedValue { try c.encode(v) } else { try c.encodeNil() }
    }
}

private struct SkipValue: Decodable { init(from decoder: Decoder) throws {} }

@propertyWrapper struct Lossy<T: Codable>: Codable {
    var wrappedValue: [T]
    init(wrappedValue: [T]) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws {
        var out: [T] = []
        if var c = try? decoder.unkeyedContainer() {
            while !c.isAtEnd {
                let before = c.currentIndex
                if let v = try? c.decode(T.self) { out.append(v) } else { _ = try? c.decode(SkipValue.self) }
                if c.currentIndex == before { break }   // never spin on a value we can't step over
            }
        }
        wrappedValue = out
    }
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(wrappedValue) }
}

extension KeyedDecodingContainer {
    func decode<T>(_ type: Opt<T>.Type, forKey key: Key) throws -> Opt<T> {
        if let v = try? decodeIfPresent(type, forKey: key) { return v }
        return Opt(wrappedValue: nil)
    }
    func decode(_ type: Num.Type, forKey key: Key) throws -> Num {
        if let v = try? decodeIfPresent(type, forKey: key) { return v }
        return Num(wrappedValue: nil)
    }
    func decode<T>(_ type: Lossy<T>.Type, forKey key: Key) throws -> Lossy<T> {
        if let v = try? decodeIfPresent(type, forKey: key) { return v }
        return Lossy(wrappedValue: [])
    }
}

// MARK: - GET /api/sessions (every field optional; the lenient wrappers are above)

struct PlanItem: Codable, Hashable {
    @Opt var content: String? = nil
    @Opt var status: String? = nil
    @Opt var activeForm: String? = nil
    static func == (a: PlanItem, b: PlanItem) -> Bool { a.content == b.content && a.status == b.status && a.activeForm == b.activeForm }
    func hash(into h: inout Hasher) { h.combine(content); h.combine(status) }
}
struct Plan: Codable {
    @Opt var source: String? = nil
    @Num var done: Double? = nil
    @Num var total: Double? = nil
    @Lossy var items: [PlanItem] = []
}
struct Tokens: Codable {
    @Num var input: Double? = nil
    @Num var output: Double? = nil
    @Num var cache_read: Double? = nil
    @Num var cache_write: Double? = nil
}
struct Activity: Codable {
    @Opt var ts: String? = nil
    @Opt var text: String? = nil
    @Opt var what: String? = nil
    @Opt var tool: String? = nil
    @Opt var kind: String? = nil
    @Opt var ok: Bool? = nil
}
struct Stage: Codable {
    @Opt var name: String? = nil
    @Opt var done: Bool? = nil
}
struct Fanout: Codable {
    @Opt var kind: String? = nil
    @Opt var desc: String? = nil
    @Opt var status: String? = nil
}
struct UltraStep: Codable {
    @Opt var title: String? = nil
    @Opt var status: String? = nil
}
struct UltraLane: Codable {
    @Opt var title: String? = nil
    @Opt var kind: String? = nil
    @Opt var status: String? = nil
    @Opt var start: String? = nil
    @Opt var end: String? = nil
    @Opt var detail: String? = nil
    @Num var wave: Double? = nil
    @Lossy var steps: [UltraStep] = []
}
struct UltraMain: Codable {
    @Opt var text: String? = nil
    @Opt var at: String? = nil
}
struct UltraCounts: Codable {
    @Num var running: Double? = nil
    @Num var done: Double? = nil
    @Num var failed: Double? = nil
    @Num var stopped: Double? = nil
}
struct Ultra: Codable {
    @Opt var main: UltraMain? = nil
    @Lossy var lanes: [UltraLane] = []
    @Opt var counts: UltraCounts? = nil
    var summary: String {
        var b: [String] = []
        for (n, l) in [(counts?.running, "running"), (counts?.done, "done"), (counts?.failed, "failed"), (counts?.stopped, "stopped")] {
            if let n, n > 0 { b.append("\(Int(n)) \(l)") }
        }
        return b.isEmpty ? "main agent only" : b.joined(separator: " · ")
    }
}

/// Review stack (3.3): one reviewer of the latest round.
struct Reviewer: Codable, Hashable {
    @Opt var name: String? = nil
    @Opt var account: String? = nil
    @Opt var instance: String? = nil
    @Opt var model: String? = nil
    @Opt var status: String? = nil
    @Num var score: Double? = nil
    @Opt var skipped: String? = nil
    static func == (a: Reviewer, b: Reviewer) -> Bool { a.name == b.name && a.status == b.status && a.score == b.score }
    func hash(into h: inout Hasher) { h.combine(name); h.combine(status) }
    var short: String { name == "Muse Wonder" ? "Muse" : (name ?? "?") }
    var value: String {
        switch status ?? "" {
        case "running": return "⏳"
        case "skipped": return "⏭ skipped"
        case "failed", "stopped": return "✕ failed"
        default: return score.map { String(format: $0 == $0.rounded() ? "%.0f/10" : "%.1f/10", $0) } ?? "no score"
        }
    }
}
struct Review: Codable {
    @Num var round: Double? = nil
    @Num var max: Double? = nil
    @Num var target: Double? = nil
    @Opt var status: String? = nil
    @Opt var verdict: String? = nil
    @Num var running: Double? = nil
    @Lossy var reviewers: [Reviewer] = []
    @Opt var mode: String? = nil
    /// Whole-project review (report only): finished ones read "📋 Report ready", never "Review stopped".
    var isProject: Bool { mode == "project" }
    var isReport: Bool { status == "report" || (isProject && ["passed", "stopped", "reviewed"].contains(status ?? "")) }
    var head: String {
        isReport ? "📋 Report ready" : status == "passed" ? "Review passed" : status == "stopped" ? "Review stopped" : "Round \(Int(round ?? 1))/\(Int(max ?? 3))"
    }
    /// "Round 2/3 · Opus (Admin) 9.3 · Codex ⏭ · Muse ⏳ · Grok ⏳ · target 9"
    var line: String {
        let parts = reviewers.map { r -> String in
            let acct = (r.name ?? "").hasPrefix("Opus") && r.account != nil && !(r.name ?? "").contains("(") ? " (\(r.account ?? ""))" : ""
            switch r.status ?? "" {
            case "skipped": return "\(r.short) ⏭"
            case "running": return "\(r.short)\(acct) ⏳"
            case "failed", "stopped": return "\(r.short) ✕"
            default: return "\(r.short)\(acct) " + (r.score.map { String(format: $0 == $0.rounded() ? "%.0f" : "%.1f", $0) } ?? "no score")
            }
        }
        return ([head] + parts + (isProject || isReport ? [] : ["target \(Int(target ?? 9))"])).joined(separator: " · ")
    }
    /// "Codex 6.8 · Grok 7.4 · Muse 7.8 · Opus (Main) 7.5"
    var scores: String { line.components(separatedBy: " · ").dropFirst().joined(separator: " · ") }
}

struct FullSession: Codable, Identifiable {
    var id: String
    @Opt var name: String? = nil
    @Opt var owner: String? = nil
    @Opt var owner_label: String? = nil
    @Opt var status: String? = nil
    @Opt var source: String? = nil
    @Opt var provider: String? = nil
    @Opt var account: String? = nil
    @Opt var machine: String? = nil
    @Opt var model: String? = nil
    @Opt var effort: String? = nil
    @Opt var folder: String? = nil
    @Opt var branch: String? = nil
    @Opt var start_time: String? = nil
    @Opt var end_time: String? = nil
    @Opt var finished_at: String? = nil
    @Opt var last_activity: String? = nil
    @Num var runtime_sec: Double? = nil
    @Num var stale_sec: Double? = nil
    @Opt var current_step: String? = nil
    @Opt var plan: Plan? = nil
    @Lossy var stages: [Stage] = []
    @Lossy var fanout: [Fanout] = []
    @Num var fanout_pending: Double? = nil
    @Opt var waiting_note: String? = nil
    @Lossy var recent_messages: [Activity] = []
    @Lossy var recent_actions: [Activity] = []
    @Lossy var errors: [Activity] = []
    @Num var error_count: Double? = nil
    @Opt var tokens: Tokens? = nil
    @Num var cost_usd: Double? = nil
    @Opt var usage_live: Bool? = nil     // tokens/cost are running totals of a turn still in progress
    @Num var tool_calls: Double? = nil
    @Opt var attention: String? = nil
    @Opt var note: String? = nil
    @Opt var suggested_fix: String? = nil
    @Opt var dismissed_at: String? = nil
    @Num var pr: Double? = nil
    @Opt var pr_url: String? = nil
    @Opt var ultra: Ultra? = nil
    @Opt var resumed_by: String? = nil
    @Opt var status_before_resume: String? = nil
    @Opt var superseded: Bool? = nil
    @Opt var limit_reset: String? = nil
    @Opt var review: Review? = nil

    var isStale: Bool { (stale_sec ?? 0) > 0 }
    var isRunning: Bool { status == "running" }
    var isReview: Bool { status == "in_review" }
    var isLive: Bool { (isRunning || isReview) && !isStale }
    var needsAttention: Bool { (status == "stopped_early" || status == "failed") && resumed_by == nil }
    var statusInfo: StatusInfo { Status.of(status, stale: isStale, waiting: (fanout_pending ?? 0) > 0) }
    var acctKey: String { source == "cursor-cloud" ? "cursor" : SessionRules.acctKey(account ?? provider) }

    var project: String {
        if let l = owner_label, !l.isEmpty { return l }
        let f = (folder ?? "") + " " + (name ?? "")
        if f.range(of: #"almdam|\bdam\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return "DAM" }
        if f.range(of: "alhc", options: .caseInsensitive) != nil { return "ALHC" }
        return folder ?? owner ?? "Session"
    }
    var ownerName: String { SessionRules.ownerName(owner) }
    /// Row title: owning bot's name, falling back to the repo/project.
    var title: String { ownerName.isEmpty ? project : ownerName }
    /// Thread name without a leading "[Tag]" that only repeats the owner or repo.
    var shortName: String {
        let n = name ?? ""
        guard let r = n.range(of: #"^\s*\[([^\]]{1,40})\]\s*"#, options: .regularExpression) else { return n }
        let tag = norm(String(n[r]))
        let rest = String(n[r.upperBound...])
        guard !tag.isEmpty, !rest.isEmpty else { return n }
        let hit = [ownerName, folder ?? "", project, owner_label ?? ""].contains { x in let y = norm(x); return !y.isEmpty && (y.contains(tag) || tag.contains(y)) }
        return hit ? rest : n
    }
    private func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    /// Thread title for hover / the expanded card. Not shown on the row face.
    var subtitle: String { ownerName.isEmpty ? shortName : [folder ?? project, shortName].filter { !$0.isEmpty }.joined(separator: " · ") }
    /// Card-face meta: lead model, total tokens, API-equivalent cost.
    var metaLine: String { SFmt.metaLine(model: model, effort: effort, input: tokens?.input, output: tokens?.output, cacheRead: tokens?.cache_read, cacheWrite: tokens?.cache_write, cost: cost_usd) }
    /// Account chip: "Main Claude", "Admin Claude", "Cursor", "Codex", by the names on the accounts strip.
    var accountLabel: String {
        if let n = SessionRules.cardNames[acctKey] { return n }
        if source == "t3code" || source == "cursor-cloud" { return SessionRules.label(account ?? provider ?? "T3") }
        return "Claude"
    }
    func liveRuntime(_ now: Date = SClock.now) -> Double? {
        if isRunning || isReview, let st = SFmt.date(start_time) { return now.timeIntervalSince(st) }
        return runtime_sec
    }
    var step: (txt: String, pct: Double)? {
        if let p = plan, let total = p.total, total > 0 {
            let done = p.done ?? 0
            let cur = p.items.firstIndex { $0.status == "in_progress" }
            let x = done >= total ? Int(total) : (cur.map { $0 + 1 } ?? min(Int(done) + 1, Int(total)))
            return (done >= total ? "\(Int(total))/\(Int(total))" : "step \(x)/\(Int(total))", min(1, max(0, done / total)))
        }
        if !stages.isEmpty {
            let d = stages.filter { $0.done == true }.count
            return ("stage \(min(d + 1, stages.count))/\(stages.count)", Double(d) / Double(stages.count))
        }
        return nil
    }
    /// "Finished 3:03 PM" / "Ended Oct 19, 3:03 PM" / "Stopped …"; nil when not done.
    func finishedLabel(_ now: Date = SClock.now) -> String? {
        let notDone = ["running", "in_review", "starting", "paused_limit", "resumed", "unknown"].contains(status ?? "")
        let t = finished_at ?? ((notDone || source == "cursor-cloud") ? nil : end_time)
        guard let d = SFmt.date(t) else { return nil }
        let lbl = status == "failed" ? "Ended" : (status == "stopped" || status == "aborted") ? "Stopped" : "Finished"
        return "\(lbl) \(SFmt.stamp(d, now: now))"
    }
}

/// GET /api/sessions. Only the session lists are read; the dashboard's account cards are not used here
/// (the accounts strip comes from Fleet).
struct SessionsDoc: Codable {
    @Lossy var main: [FullSession] = []
    @Lossy var recent: [FullSession] = []
    @Lossy var hidden: [FullSession] = []
    @Num var active: Double? = nil
    @Num var attention: Double? = nil
    @Opt var generated_at: String? = nil
    @Opt var received_at: String? = nil
    @Opt var server_time: String? = nil

    var all: [FullSession] { main + recent + hidden }
    /// Running sessions per account card key (b20's green bubble). In review never counts; stale never counts.
    func activeCounts() -> [String: Int] {
        var m: [String: Int] = [:]
        for s in main + recent where s.isRunning && !s.isStale && !s.acctKey.isEmpty { m[s.acctKey, default: 0] += 1 }
        return m
    }
    /// Review stack: reviewers running right now per card key (b20's violet "🔍 N"), kept apart from activeCounts.
    func reviewCounts() -> [String: Int] {
        var m: [String: Int] = [:]
        for s in main + recent where s.isReview {
            for r in s.review?.reviewers ?? [] where r.status == "running" {
                let k = SessionRules.acctKey(r.instance ?? r.account)
                if !k.isEmpty { m[k, default: 0] += 1 }
            }
        }
        return m
    }
    /// Seconds since the box last pushed.
    func boxSilent(_ now: Date = SClock.now) -> TimeInterval? { SFmt.date(received_at).map { max(0, now.timeIntervalSince($0)) } }
}
