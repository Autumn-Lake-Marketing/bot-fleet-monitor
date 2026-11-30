import Foundation

// Needs you: the bots on either Grok account that are waiting on Avi's answer. Computed here from
// GET /api/v1/state `bots[]` (not the server's `attention` list, which also counts stuck and stale
// bots). The window strip, the menu-bar count, the menu list and notifications all use `list`.
// Pure; no I/O. Foundation only, so the unit tests compile it on its own.

struct NeedsYouItem: Hashable {
    var account: FleetAccount
    var id: String
    var name: String
    /// The bot's one-line step without a "[TEST]" prefix; empty when it sent none.
    var step: String
    /// When it started waiting (its `statusAt`), for the age and the order.
    var since: Double?

    var key: String { "\(account.rawValue):\(id)" }
    /// One waiting_user report: the bot plus that report's time. A dismissal hides only this report,
    /// so the bot comes back when it reports waiting_user again (the server stamps a new `statusAt`).
    var dismissKey: String { "\(key)@\(since.map { String(Int64($0)) } ?? "-")" }
}

enum NeedsYou {
    /// Waiting on Avi: last status is `waiting_user`, not saved for later, and Avi has not replied
    /// since that status. Stuck (error), stale, idle, done and working never count.
    static func isWaiting(_ bot: Bot) -> Bool {
        guard bot.status == "waiting_user", bot.savedAt == nil else { return false }
        guard let replied = bot.lastAviReplyAt else { return true }
        guard let at = bot.statusAt else { return false }
        return at > replied
    }

    /// Both accounts, oldest-waiting first (a bot with no time goes last), then by name.
    static func list(_ bots: [Bot]) -> [NeedsYouItem] {
        bots.filter(isWaiting)
            .map { NeedsYouItem(account: $0.account, id: $0.id, name: $0.name, step: clean($0.step ?? ""), since: $0.statusAt) }
            .sorted { a, b in
                switch (a.since, b.since) {
                case let (x?, y?) where x != y: return x < y
                case (.some, nil): return true
                case (nil, .some): return false
                default: return a.name != b.name ? a.name < b.name : a.key < b.key
                }
            }
    }

    /// The list without the reports Avi dismissed.
    static func visible(_ items: [NeedsYouItem], dismissed: [String: Double]) -> [NeedsYouItem] {
        items.filter { dismissed[$0.dismissKey] == nil }
    }

    /// Dismissals to keep: those whose report is still waiting, plus any made in the last 30 days
    /// (a safety margin while Fleet is unreachable). Everything else is pruned.
    static func prune(_ dismissed: [String: Double], current: [NeedsYouItem], now: Double) -> [String: Double] {
        let live = Set(current.map(\.dismissKey))
        let cutoff = now - 30 * 24 * 3600 * 1000
        return dismissed.filter { live.contains($0.key) || $0.value >= cutoff }
    }

    /// Display text without a leftover "[TEST] " prefix (some bots still send one).
    static func clean(_ text: String) -> String {
        var out = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let range = out.range(of: #"^\[test\]\s*"#, options: [.regularExpression, .caseInsensitive]) {
            out.removeSubrange(range)
        }
        return out
    }

    /// Menu-bar title: the count while something waits, else the app's short name.
    static func badge(_ items: [NeedsYouItem], reachable: Bool) -> String {
        reachable && !items.isEmpty ? "\(items.count)" : "Fleet"
    }

    /// Reports (`dismissKey`) that were not in the last list: these ring a notification, so a bot that
    /// asks again (a new waiting_user) rings too. The first read is a baseline.
    static func newcomers(_ items: [NeedsYouItem], seen: Set<String>, primed: Bool) -> [NeedsYouItem] {
        primed ? items.filter { !seen.contains($0.dismissKey) } : []
    }
}
