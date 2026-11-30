import AppKit
import SwiftUI

/// CI preview:
/// `<app> --snapshot state.json out.png [sessions=sessions.json] [width=1440] [height=900] [dark]
///  [state=offline|down|notv2] [needs=none] [sessions-state=unset|notoken|offline] [open=plan|none|all] [recent]`
/// renders the real window from a saved GET /api/v1/state reply and a saved GET /api/sessions reply,
/// prints what it decoded, and exits. Both clocks are frozen at the samples' times, so ages are the
/// same on every run. No network, no Keychain. Every picture is stamped SAMPLE DATA.
@MainActor
enum Snapshot {
    static func run(sample: String, out: String, options: [String]) -> Bool {
        func option(_ name: String) -> String? {
            options.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) }
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        guard let data = FileManager.default.contents(atPath: sample) else {
            print("no sample at \(sample)")
            return false
        }
        var state: FleetState
        do {
            state = try JSONDecoder().decode(FleetState.self, from: data)
        } catch {
            print("decode failed: \(error)")
            return false
        }
        // `needs=none`: Avi has answered everyone, so the strip shows its quiet line.
        if option("needs") == "none" {
            for i in state.bots.indices where state.bots[i].status == "waiting_user" {
                state.bots[i].lastAviReplyAt = state.now
            }
        }
        var doc: SessionsDoc?
        if let path = option("sessions") {
            guard let raw = FileManager.default.contents(atPath: path) else {
                print("no sessions sample at \(path)")
                return false
            }
            do {
                doc = try JSONDecoder().decode(SessionsDoc.self, from: raw)
            } catch {
                print("sessions decode failed: \(error)")
                return false
            }
        }
        SClock.fixed = SFmt.date(doc?.server_time) ?? SFmt.date(doc?.received_at) ?? Fmt.date(state.now)

        // `state=offline`: last good data plus the banner. `state=down`: Fleet never answered since launch.
        // `state=notv2`: the server is still the older dashboard (404).
        let down = option("state") == "down" || option("state") == "notv2"
        var problem: FetchProblem? = option("state") == "offline" || down ? .offline("Can't reach the dashboard URL.") : nil
        if option("state") == "notv2" { problem = .notV2 }
        let model = FleetModel(preview: state, problem: problem)
        if down { model.state = nil }
        // `grok=work`: only Avi's Work has pushed Grok usage (today's live data); Grok · Admin says so.
        if option("grok") == "work" { model.state?.grok.removeAll { $0.account == .leaf } }
        // `dismissed=first`: Avi pressed the X on the oldest Needs you row.
        if option("dismissed") == "first", let first = model.allItems.first { model.dismiss(first) }
        var sessionProblem: SessionProblem?
        switch option("sessions-state") {
        case "unset": sessionProblem = .notConfigured; doc = nil
        case "notoken": sessionProblem = .noToken; doc = nil
        case "offline": sessionProblem = .offline("Can't reach the dashboard.")
        default: break
        }
        let store = SessionStore(preview: doc, problem: sessionProblem)
        store.showRecent = options.contains("recent")
        store.showDismissed = false
        store.open = opened(doc, how: option("open") ?? "plan")
        UltraPanel.snapshotOpenFirst = option("open") == "all"
        report(state, model: model, store: store)

        let width = CGFloat(Double(option("width") ?? "") ?? 1440)
        let height = CGFloat(Double(option("height") ?? "") ?? 900)
        let host = NSHostingView(rootView: DashboardView(model: model, sessions: store)
            .overlay(alignment: .bottomTrailing) { SampleLabel() })
        host.appearance = NSAppearance(named: options.contains("dark") ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: NSSize(width: width, height: height)),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            print("no bitmap")
            return false
        }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            print("no png")
            return false
        }
        do {
            try png.write(to: URL(fileURLWithPath: out))
        } catch {
            print("write failed: \(error)")
            return false
        }
        print("WROTE \(out) \(Int(host.bounds.width))x\(Int(host.bounds.height))")
        return true
    }

    /// Which session cards start open: `plan` = the first running one with a plan (one card),
    /// `all` = that plus the first in review and the first ultracode one, `none` = all closed.
    private static func opened(_ doc: SessionsDoc?, how: String) -> Set<String> {
        guard let doc, how != "none" else { return [] }
        let plan = doc.main.first { $0.ultra == nil && $0.isRunning && !($0.plan?.items.isEmpty ?? true) }
        guard how == "all" else { return Set([plan?.id].compactMap { $0 }) }
        let review = doc.main.first { $0.isReview }
        let ultra = doc.main.first { $0.ultra != nil }
        return Set([plan?.id, review?.id, ultra?.id].compactMap { $0 })
    }

    /// Text CI can assert on: Needs you, the menu bar, the accounts strip and the sessions.
    private static func report(_ state: FleetState, model: FleetModel, store: SessionStore) {
        print("STATE version=\(state.version) bots=\(state.bots.count) accounts=\(state.accounts.count) grok=\(state.grok.count) fleet=\(model.state == nil ? "down" : "up")")
        let items = model.items
        print("NEEDS count=\(items.count) | menu=\(model.badge) | dismissed=\(model.dismissedCount) | \(model.status)")
        for item in items {
            let age = item.since.map { Fmt.age($0, now: model.now) } ?? "-"
            let link = Rules.openURL(botId: item.id)?.absoluteString ?? "-"
            print("NEED \(item.account.rawValue) | \(item.name) | \(item.step) | \(age) | \(Rules.openLabel(item.account)) | \(link)")
        }
        let cards = MonitorRules.accounts(state, now: model.now)
        for card in cards {
            let numbers = card.meters.map { m -> String in
                let value = m.noLimit ? "no limit" : m.used.map(MonitorRules.pct) ?? "–"
                return "\(m.label) \(value)"
            }
            let reset = card.resetAt.map { MonitorRules.resetText($0, now: model.now) } ?? "-"
            print("ACCOUNT \(card.name) | \(numbers.joined(separator: ", ")) | \(card.signal.label) | resets \(reset)\(card.useFirst ? " | Use first" : "")")
        }
        print("ACCOUNTS \(MonitorRules.headerText(cards))")
        let active = store.doc?.activeCounts() ?? [:], reviewing = store.doc?.reviewCounts() ?? [:]
        for card in cards {
            guard let key = card.kind.sessionKey else { continue }
            print("BUBBLES \(card.name) | active=\(active[key] ?? 0) | reviewing=\(reviewing[key] ?? 0)")
        }
        let lists = store.lists
        print("SESSIONS main=\(lists.main.count) recent=\(lists.recent.count) hidden=\(lists.hidden.count) running=\(lists.main.filter(\.isRunning).count) review=\(lists.main.filter(\.isReview).count) open=\(store.open.count) problem=\(store.problem?.title ?? "none")")
        for s in lists.main + lists.recent + lists.hidden {
            let step = s.step.map { " | \($0.txt)" } ?? ""
            print("SESSION \(s.statusInfo.label) | \(s.title) | \(s.accountLabel) | \(s.metaLine)\(step)")
            if let rv = s.review { print("REVIEW \(s.title) | \(rv.line)") }
            if let u = s.ultra { print("ULTRA \(s.title) | \(u.summary) | lanes=\(u.lanes.count)") }
        }
    }
}

/// Stamped on every snapshot so sample data is never mistaken for live data.
private struct SampleLabel: View {
    var body: some View {
        Text("SAMPLE DATA · CI fixtures, not live")
            .font(.system(size: 12, weight: .bold)).foregroundStyle(.black)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0xFACC15)))
            .padding(12)
    }
}
