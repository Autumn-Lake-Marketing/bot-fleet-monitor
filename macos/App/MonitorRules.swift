import Foundation

// Rules for the accounts strip: switch signals and Use first. Pure functions over
// GET /api/v1/state; no I/O here. Unchanged from the Monitor view on main.

/// OK, Near limit (≥ 80%) or Switch now (≥ 90%, or an exhausted 5-hour window).
enum UsageSignal: Int, Comparable {
    case ok = 0, nearLimit, switchNow

    static let nearAt: Double = 80
    static let switchAt: Double = 90

    static func < (a: UsageSignal, b: UsageSignal) -> Bool { a.rawValue < b.rawValue }

    static func of(used: Double?) -> UsageSignal {
        guard let used else { return .ok }
        if used >= switchAt { return .switchNow }
        if used >= nearAt { return .nearLimit }
        return .ok
    }

    var label: String {
        switch self {
        case .ok: return "OK"
        case .nearLimit: return "Near limit"
        case .switchNow: return "Switch now"
        }
    }

    var tone: Tone {
        switch self {
        case .ok: return .green
        case .nearLimit: return .amber
        case .switchNow: return .red
        }
    }
}

/// One meter on an account tile.
struct MonitorMeter: Hashable {
    /// "5-hour", "Weekly", "Models", "Other", "used".
    var label: String
    /// Percent used; nil when there is no number or no limit.
    var used: Double?
    var noLimit = false
    var resetAt: Double?

    /// An exhausted 5-hour window is at 100%, so it is already Switch now.
    var signal: UsageSignal { UsageSignal.of(used: used) }
}

/// One tile on the accounts strip.
struct AccountCard: Hashable {
    enum Kind: Hashable {
        case mainClaude, adminClaude, cursor, codex, grokWork, grokAdmin
        /// The sessions feed's account key for this card (`SessionRules.acctKey`); Grok Bot usage has no sessions.
        var sessionKey: String? {
            switch self {
            case .mainClaude: return "claudeAgent"
            case .adminClaude: return "claudeAdmin"
            case .cursor: return "cursor"
            case .codex: return "codex"
            case .grokWork, .grokAdmin: return nil
            }
        }
    }

    var kind: Kind
    var name: String
    /// The big number(s): one, or Cursor's Models and Other.
    var headline: [MonitorMeter]
    /// The small lines under it ("Weekly 37%", "5-hour no limit").
    var others: [MonitorMeter]
    var resetAt: Double?
    var useFirst = false
    /// Grok · Admin before the Admin account has pushed any usage: a grey "not reported yet" tile.
    var notReported = false

    var meters: [MonitorMeter] { headline + others }
    var signal: UsageSignal { meters.map(\.signal).max() ?? .ok }
}

enum MonitorRules {
    // MARK: Accounts

    /// Main Claude, Admin Claude, Cursor, Codex, Grok · Work, then Grok · Admin once it has been
    /// pushed. API pools are not on this strip. Accounts that never reported are left out.
    /// A window whose reset time has passed (by the app's clock, which keeps moving while Fleet is
    /// offline) counts as reset (0%), so a reading from before the reset never says Switch now.
    static func accounts(_ state: FleetState, now: Double) -> [AccountCard] {
        var cards: [AccountCard] = []
        let byId = Dictionary(state.accounts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if let a = byId["claudeMax"] { cards.append(windowed(a, kind: .mainClaude, name: "Main Claude", now: now)) }
        if let a = byId["claudeAdmin"] { cards.append(windowed(a, kind: .adminClaude, name: "Admin Claude", now: now)) }
        if let a = byId["cursor"] { cards.append(cursor(a, now: now)) }
        if let a = byId["codex"] { cards.append(windowed(a, kind: .codex, name: "Codex", now: now)) }
        if let g = state.grok.first(where: { $0.account == "work" }) { cards.append(grok(g, kind: .grokWork, name: "Grok · Work", now: now)) }
        if let g = state.grok.first(where: { $0.account == "leaf" }) { cards.append(grok(g, kind: .grokAdmin, name: "Grok · Admin", now: now)) }
        cards = cards.filter { card in card.meters.contains { $0.used != nil || $0.noLimit } }
        // The other Grok account: say it is missing instead of leaving it out, so it isn't a mystery.
        if cards.contains(where: { $0.kind == .grokWork }), !cards.contains(where: { $0.kind == .grokAdmin }) {
            cards.append(AccountCard(kind: .grokAdmin, name: "Grok · Admin",
                                     headline: [MonitorMeter(label: "not reported yet")], others: [], resetAt: nil,
                                     notReported: true))
        }
        if let i = useFirstIndex(cards) { cards[i].useFirst = true }
        return cards
    }

    /// Main Claude while it has room; Cursor when Main needs a switch and Cursor has room. Never
    /// Admin Claude or Codex, and nothing while Main Claude has not reported.
    static func useFirstIndex(_ cards: [AccountCard]) -> Int? {
        guard let main = cards.firstIndex(where: { $0.kind == .mainClaude }) else { return nil }
        if cards[main].signal != .switchNow { return main }
        if let cursor = cards.firstIndex(where: { $0.kind == .cursor }), cards[cursor].signal != .switchNow { return cursor }
        return nil
    }

    /// Strip header: "Switch Main Claude", "Grok · Work near limit", or "No switch needed".
    static func headerText(_ cards: [AccountCard]) -> String {
        let cards = cards.filter { !$0.notReported }
        let hot = cards.filter { $0.signal == .switchNow }.map(\.name)
        if !hot.isEmpty { return "Switch \(hot.joined(separator: ", "))" }
        let near = cards.filter { $0.signal == .nearLimit }.map(\.name)
        if !near.isEmpty { return "\(near.joined(separator: ", ")) near limit" }
        return "No switch needed"
    }

    /// Claude and Codex: the 5-hour window is the big number unless it has no limit; then the weekly.
    private static func windowed(_ a: UsageAccount, kind: AccountCard.Kind, name: String, now: Double) -> AccountCard {
        let five = Usage.fiveHour(a).map { meter($0, label: "5-hour", now: now) }
        let week = Usage.weekly(a).map { meter($0, label: "Weekly", now: now) }
        var headline: [MonitorMeter] = []
        var others: [MonitorMeter] = []
        if let five, !five.noLimit, five.used != nil {
            headline = [five]
            if let week { others.append(week) }
        } else if let week {
            headline = [week]
            if let five { others.append(five) }
        } else if let primary = Usage.primary(a) {
            headline = [meter(primary, label: primary.label, now: now)]
        }
        return AccountCard(kind: kind, name: name, headline: headline, others: others,
                           resetAt: reset(headline + others))
    }

    /// Cursor: Models and Other side by side. The plan month stays off the tile.
    private static func cursor(_ a: UsageAccount, now: Double) -> AccountCard {
        let models = a.meters.first { $0.id == "cursor-models" }.map { meter($0, label: "Models", now: now) }
        let other = a.meters.first { $0.id == "other-models" }.map { meter($0, label: "Other", now: now) }
        var headline = [models, other].compactMap { $0 }
        if headline.isEmpty, let primary = Usage.primary(a) { headline = [meter(primary, label: primary.label, now: now)] }
        return AccountCard(kind: .cursor, name: "Cursor", headline: headline, others: [], resetAt: reset(headline))
    }

    private static func grok(_ g: GrokUsage, kind: AccountCard.Kind, name: String, now: Double) -> AccountCard {
        let used = fresh(MonitorMeter(label: "used", used: g.pctUsed, resetAt: g.resetAt), now: now)
        return AccountCard(kind: kind, name: name, headline: [used], others: [], resetAt: used.resetAt)
    }

    private static func meter(_ m: UsageMeter, label: String, now: Double) -> MonitorMeter {
        fresh(MonitorMeter(label: label, used: m.noLimit ? nil : m.pctUsed, noLimit: m.noLimit, resetAt: m.resetAt),
              now: now)
    }

    /// Past its reset time the window has started over: 0% and no reset to show.
    private static func fresh(_ meter: MonitorMeter, now: Double) -> MonitorMeter {
        guard let at = meter.resetAt, at <= now else { return meter }
        var out = meter
        out.resetAt = nil
        if out.used != nil { out.used = 0 }
        return out
    }

    /// The reset that matters: the hot meter's (the fullest), else the soonest one.
    private static func reset(_ meters: [MonitorMeter]) -> Double? {
        let hot = meters.filter { $0.signal != .ok && $0.resetAt != nil }
            .max { ($0.signal, $0.used ?? 0) < ($1.signal, $1.used ?? 0) }
        if let at = hot?.resetAt { return at }
        return meters.compactMap(\.resetAt).min()
    }

    /// "3.9%", "60.2%", "6%".
    static func pct(_ value: Double) -> String {
        let tenths = (value * 10).rounded() / 10
        if tenths == tenths.rounded() || tenths >= 100 { return "\(Int(tenths.rounded()))%" }
        return String(format: "%.1f%%", tenths)
    }

    /// "7:07 PM" today, "Fri 6:00 PM" within the week, otherwise "Dec 25".
    static func resetText(_ at: Double, now: Double) -> String {
        if Fmt.isSameDay(at, now) { return Fmt.clock(at) }
        let days = (at - now) / 86_400_000
        if days > 0 && days < 6.5 { return "\(Fmt.reset(at, now: now)) \(Fmt.clock(at))" }
        return Fmt.reset(at, now: now)
    }
}

/// Which meter is which on a usage account (from main's Derived.swift, the parts the strip uses).
enum Usage {
    static func isWeekly(_ m: UsageMeter) -> Bool {
        "\(m.id) \(m.label)".range(of: "week", options: .caseInsensitive) != nil
    }

    static func isFiveHour(_ m: UsageMeter) -> Bool {
        "\(m.id) \(m.label)".range(of: #"(^|[^a-z0-9])5\s*-?\s*h(our)?s?\b|five[ -]?hour"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func fiveHour(_ a: UsageAccount) -> UsageMeter? { a.meters.first(where: isFiveHour) }
    static func weekly(_ a: UsageAccount) -> UsageMeter? { a.meters.first(where: isWeekly) }

    /// The meter that drives the big number: the 5-hour window, else the first non-weekly meter.
    static func primary(_ a: UsageAccount) -> UsageMeter? {
        fiveHour(a) ?? a.meters.first { !isWeekly($0) } ?? a.meters.first
    }
}
