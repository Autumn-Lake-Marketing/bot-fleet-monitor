import XCTest

/// The ported Session Monitor 3.3 (b20) feed: lenient decoding and the row texts.
final class SessionsFeedTests: XCTestCase {
    private func decode(_ json: String) throws -> SessionsDoc {
        try JSONDecoder().decode(SessionsDoc.self, from: Data(json.utf8))
    }

    func testListsAndLenientFields() throws {
        let doc = try decode(#"""
        {"server_time":"2026-11-25T10:49:12Z","received_at":"2026-11-25T10:49:00Z",
         "main":[{"id":"a","owner":"Sample PM","status":"running","account":"claudeMax","model":"claude-opus-5-5",
                  "effort":"xhigh","runtime_sec":"120","tokens":{"input":1000000,"output":200000},"cost_usd":4.1,
                  "plan":{"done":2,"total":5,"items":[{"content":"A","status":"completed"},{"content":"B","status":"completed"},
                          {"content":"C","status":"in_progress"},{"content":"D","status":"pending"},{"content":"E","status":"pending"}]}},
                 {"no_id":true},
                 {"id":"b","status":"in_review","account":"Admin Claude","review":{"round":2,"max":5,"target":9,
                  "reviewers":[{"name":"Opus","account":"Admin","status":"done","score":8.6},{"name":"Codex","status":"running"},
                               {"name":"Grok","status":"skipped"}]}}],
         "recent":"not a list",
         "hidden":[{"id":"c","status":"finished","dismissed_at":"2026-11-25T08:00:00Z","account":"cursor"}]}
        """#)
        XCTAssertEqual(doc.main.map(\.id), ["a", "b"], "an element without an id is skipped, not fatal")
        XCTAssertTrue(doc.recent.isEmpty)
        XCTAssertEqual(doc.hidden.first?.accountLabel, "Cursor")

        let a = doc.main[0]
        XCTAssertEqual(a.runtime_sec, 120, "numeric strings decode as numbers")
        XCTAssertEqual(a.title, "Sample PM")
        XCTAssertEqual(a.accountLabel, "Main Claude")
        XCTAssertEqual(a.step?.txt, "step 3/5")
        XCTAssertEqual(a.metaLine, "Opus 5.5 xhigh · 1.2M tok · ~$4.10")
        XCTAssertTrue(a.isLive)
        XCTAssertEqual(a.statusInfo.label, "Running")

        let b = doc.main[1]
        XCTAssertTrue(b.isReview)
        XCTAssertEqual(b.accountLabel, "Admin Claude")
        XCTAssertEqual(b.review?.head, "Round 2/5")
        XCTAssertEqual(b.review?.line, "Round 2/5 · Opus (Admin) 8.6 · Codex ⏳ · Grok ⏭ · target 9")
    }

    func testReviewChips() throws {
        let doc = try decode(#"""
        {"main":[{"id":"p","status":"finished","review":{"status":"passed","reviewers":[{"name":"Opus","status":"done","score":9},
                   {"name":"Codex","status":"done","score":9.2}]}},
                 {"id":"r","status":"finished","review":{"mode":"project","status":"reviewed","reviewers":[{"name":"Grok","status":"done","score":7.4}]}}]}
        """#)
        XCTAssertEqual(doc.main[0].review?.head, "Review passed")
        XCTAssertEqual(doc.main[1].review?.head, "📋 Report ready")
        XCTAssertEqual(doc.main[1].review?.scores, "Grok 7.4")
    }

    func testStatusVocabulary() {
        XCTAssertEqual(Status.of("running", stale: true, waiting: false).label, "Working?")
        XCTAssertEqual(Status.of("in_review", stale: false, waiting: false).tone, .violet)
        XCTAssertEqual(Status.of("stopped_early", stale: false, waiting: false).tone, .red)
        XCTAssertEqual(Status.of("finished", stale: false, waiting: false).tone, .gray)
        XCTAssertEqual(SessionRules.acctKey("Claude API (backup)"), "claudeApi")
        XCTAssertEqual(SessionRules.ownerName("Unassigned"), "")
    }

    func testBoxSilence() throws {
        let doc = try decode(#"{"received_at":"2026-11-25T10:00:00Z"}"#)
        let now = SFmt.date("2026-11-25T10:30:00Z") ?? Date()
        XCTAssertEqual(doc.boxSilent(now) ?? 0, 1800, accuracy: 1)
    }
}
