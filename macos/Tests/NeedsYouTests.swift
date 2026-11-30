import XCTest

/// The Needs you rule: only bots waiting on Avi's answer, on both accounts, oldest first.
final class NeedsYouTests: XCTestCase {
    private func bot(_ name: String, account: FleetAccount = .work, status: String?, statusAt: Double? = 1_000,
                     replied: Double? = nil, saved: Double? = nil, step: String? = nil) -> Bot {
        Bot(account: account, id: "id-\(name)", name: name, status: status, step: step, statusAt: statusAt,
            lastAviReplyAt: replied, savedAt: saved)
    }

    func testWaitingWithNoReplyCounts() {
        XCTAssertTrue(NeedsYou.isWaiting(bot("A", status: "waiting_user")))
    }

    func testWaitingAfterAviRepliedCounts() {
        XCTAssertTrue(NeedsYou.isWaiting(bot("A", status: "waiting_user", statusAt: 2_000, replied: 1_000)))
    }

    func testAviRepliedAfterTheQuestionClearsIt() {
        XCTAssertFalse(NeedsYou.isWaiting(bot("A", status: "waiting_user", statusAt: 1_000, replied: 2_000)))
        // A reply at the same moment as the status also answers it.
        XCTAssertFalse(NeedsYou.isWaiting(bot("A", status: "waiting_user", statusAt: 1_000, replied: 1_000)))
    }

    func testSavedForLaterIsExcluded() {
        XCTAssertFalse(NeedsYou.isWaiting(bot("A", status: "waiting_user", saved: 500)))
    }

    func testStuckIsExcluded() {
        XCTAssertFalse(NeedsYou.isWaiting(bot("A", status: "error")))
    }

    func testStaleWorkingIsExcluded() {
        // Working, silent for days: the old Monitor called this Stale and counted it. Not any more.
        XCTAssertFalse(NeedsYou.isWaiting(bot("A", status: "working", statusAt: 1)))
    }

    func testOtherStatusesAreExcluded() {
        for status in ["idle", "done", "working", nil] as [String?] {
            XCTAssertFalse(NeedsYou.isWaiting(bot("A", status: status)), "\(status ?? "nil")")
        }
    }

    func testBothAccountsOldestFirst() {
        let bots = [
            bot("Work new", account: .work, status: "waiting_user", statusAt: 3_000, step: "[TEST] Pick a logo"),
            bot("Admin old", account: .leaf, status: "waiting_user", statusAt: 1_000),
            bot("Work stuck", account: .work, status: "error", statusAt: 500),
            bot("Admin replied", account: .leaf, status: "waiting_user", statusAt: 900, replied: 950),
            bot("Work saved", account: .work, status: "waiting_user", statusAt: 100, saved: 200),
        ]
        let list = NeedsYou.list(bots)
        XCTAssertEqual(list.map(\.name), ["Admin old", "Work new"])
        XCTAssertEqual(list.map(\.account), [.leaf, .work])
        XCTAssertEqual(list.last?.step, "Pick a logo")
        XCTAssertEqual(list.first?.key, "leaf:id-Admin old")
    }

    func testSameIdOnBothAccountsIsTwoRows() {
        let bots = [
            Bot(account: .work, id: "same", name: "Twin", status: "waiting_user", step: nil, statusAt: 1, lastAviReplyAt: nil, savedAt: nil),
            Bot(account: .leaf, id: "same", name: "Twin", status: "waiting_user", step: nil, statusAt: 1, lastAviReplyAt: nil, savedAt: nil),
        ]
        XCTAssertEqual(Set(NeedsYou.list(bots).map(\.key)), ["work:same", "leaf:same"])
    }

    func testCleanStripsRepeatedTestPrefixes() {
        XCTAssertEqual(NeedsYou.clean("  [TEST] [test]  OK to archive?"), "OK to archive?")
        XCTAssertEqual(NeedsYou.clean("Plain"), "Plain")
    }

    func testBadgeAndNewcomers() {
        let items = NeedsYou.list([bot("A", status: "waiting_user"), bot("B", account: .leaf, status: "waiting_user")])
        XCTAssertEqual(NeedsYou.badge(items, reachable: true), "2")
        XCTAssertEqual(NeedsYou.badge(items, reachable: false), "Fleet")
        XCTAssertEqual(NeedsYou.badge([], reachable: true), "Fleet")
        XCTAssertTrue(NeedsYou.newcomers(items, seen: [], primed: false).isEmpty)
        XCTAssertEqual(NeedsYou.newcomers(items, seen: [items[0].dismissKey], primed: true).map(\.name), ["B"])
        // A new waiting_user from a bot already in the list rings again.
        let asksAgain = NeedsYou.list([bot("A", status: "waiting_user", statusAt: 9_000)])
        XCTAssertEqual(NeedsYou.newcomers(asksAgain, seen: [items[0].dismissKey], primed: true).map(\.name), ["A"])
    }

    func testDecodesTheStateReply() throws {
        let json = #"""
        {"version":2,"now":5000,"staleAfterMs":600000,"attention":[],"sessions":[],"activity":{"items":[]},
         "bots":[{"account":"leaf","id":"x","name":"Leaf","group":"Leaf account","sortIndex":0,"status":"waiting_user",
                  "step":"OK to roll out?","statusAt":4000,"summaryAt":null,"unread":2,"lastAviReplyAt":3000,
                  "lastReportAt":4000,"savedAt":null,"avatar":null}],
         "accounts":[],"grok":[]}
        """#
        let state = try JSONDecoder().decode(FleetState.self, from: Data(json.utf8))
        XCTAssertEqual(NeedsYou.list(state.bots).map(\.name), ["Leaf"])
    }

    func testDismissHidesOnlyThatReport() {
        let items = NeedsYou.list([bot("A", status: "waiting_user", statusAt: 1_000),
                                   bot("B", account: .leaf, status: "waiting_user", statusAt: 2_000)])
        let dismissed = [items[0].dismissKey: 1_500.0]
        XCTAssertEqual(NeedsYou.visible(items, dismissed: dismissed).map(\.name), ["B"])
        // A NEW waiting_user report from A (a later statusAt) comes back.
        let again = NeedsYou.list([bot("A", status: "waiting_user", statusAt: 3_000)])
        XCTAssertEqual(NeedsYou.visible(again, dismissed: dismissed).map(\.name), ["A"])
        // The same id on the other account is a different bot.
        let other = NeedsYou.list([bot("A", account: .leaf, status: "waiting_user", statusAt: 1_000)])
        XCTAssertEqual(NeedsYou.visible(other, dismissed: dismissed).count, 1)
    }

    func testPruneKeepsLiveAndRecentDismissals() {
        let day = 24.0 * 3600 * 1000, now = 100 * day
        let live = NeedsYou.list([bot("A", status: "waiting_user", statusAt: 1_000)])
        let dismissed = [live[0].dismissKey: 1.0, "work:id-old@5": now - 31 * day, "work:id-new@6": now - day]
        XCTAssertEqual(Set(NeedsYou.prune(dismissed, current: live, now: now).keys), [live[0].dismissKey, "work:id-new@6"])
    }
}
