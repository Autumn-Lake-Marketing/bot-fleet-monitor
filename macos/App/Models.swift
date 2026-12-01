import Foundation

// GET /api/v1/state, decoded natively. Shapes follow src/shared/model.ts (StateResponse). Times are
// Unix milliseconds. Only the parts the slim window uses are decoded: bots (for Needs you), usage
// accounts and Grok usage (for the accounts strip). Unknown fields are ignored.

enum FleetAccount: String, Decodable, CaseIterable, Hashable {
    case work, leaf

    /// Names the UI uses. Internal ids stay `work` and `leaf`.
    var label: String { self == .work ? "Avi's Work" : "Admin" }
}

struct FleetState: Decodable {
    var version: Int
    /// Server clock (ms) when the response was built.
    var now: Double
    var bots: [Bot]
    var accounts: [UsageAccount]
    var grok: [GrokUsage]

    private enum Keys: String, CodingKey {
        case version, now, bots, accounts, grok
    }

    init(version: Int = 2, now: Double, bots: [Bot], accounts: [UsageAccount] = [], grok: [GrokUsage] = []) {
        self.version = version
        self.now = now
        self.bots = bots
        self.accounts = accounts
        self.grok = grok
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
        now = try c.decode(Double.self, forKey: .now)
        bots = try c.decodeIfPresent([Bot].self, forKey: .bots) ?? []
        // Collector-owned sections: one that does not decode shows as empty instead of failing
        // the whole reply, so Needs you keeps working.
        accounts = (try? c.decodeIfPresent([UsageAccount].self, forKey: .accounts)) ?? []
        grok = (try? c.decodeIfPresent([GrokUsage].self, forKey: .grok)) ?? []
    }
}

/// A Grok bot. `id` is the bot UUID; the same id can exist in both accounts, so lists use `key`.
struct Bot: Decodable, Hashable {
    var account: FleetAccount
    var id: String
    var name: String
    /// waiting_user, working, idle, done or error. Null until the first report.
    var status: String?
    var step: String?
    var statusAt: Double?
    var lastAviReplyAt: Double?
    /// When it was put in Save for later; null when it is not saved.
    var savedAt: Double?

    var key: String { "\(account.rawValue):\(id)" }
}

struct UsageMeter: Decodable, Hashable {
    var id: String
    var label: String
    var pctUsed: Double?
    var resetAt: Double?
    /// ok (default) or no_limit.
    var state: String?

    var noLimit: Bool { state == "no_limit" }
}

/// A Claude account, Cursor, Codex, or an API pool (`group` = claude, cursor, codex, api).
struct UsageAccount: Decodable, Hashable {
    var id: String
    var label: String
    var group: String
    var meters: [UsageMeter]
}

struct GrokUsage: Decodable, Hashable {
    /// Fleet grok account id (`work`, `leaf`, `personal`, `workteam`, …). Unknown ids are kept
    /// so a newer Worker cannot blank the whole grok list; the accounts strip only shows work/leaf.
    var account: String
    var pctUsed: Double
    var resetAt: Double?
}
