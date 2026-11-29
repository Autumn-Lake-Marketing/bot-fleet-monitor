import AppKit
import SwiftUI

/// One "label  value" line in the details panel. A nil value reads "n/a": the feed does not carry it.
struct DetailField: Hashable {
    let label: String
    let value: String?
    var link: URL?
}

/// What the click-to-open panel says, as plain text so CI can assert on it. Nothing is estimated:
/// a value the feed does not carry is nil ("n/a").
enum DetailRules {
    static let na = "n/a"
    /// Numbers read the same on every Mac (Fmt pins clocks the same way).
    private static let posix = Locale(identifier: "en_US_POSIX")

    static func task(_ s: CodingSession) -> String? { s.details?.task }

    static func plan(_ s: CodingSession) -> [SessionDetails.PlanStep] { s.details?.plan ?? [] }

    /// "3 of 7 done", or the session's own step count when the feed has no step list.
    static func planMeta(_ s: CodingSession) -> String? {
        let steps = plan(s)
        // The collector caps the list at 30 steps; the session's own count is then the whole plan.
        if let total = s.steps, let done = s.step, total > steps.count, !steps.isEmpty {
            return "\(done) of \(total) done · \(steps.count) shown"
        }
        if !steps.isEmpty { return "\(steps.filter { $0.state == "done" }.count) of \(steps.count) done" }
        if let step = s.step, let total = s.steps, total > 0 { return "step \(step) of \(total)" }
        return nil
    }

    static func activity(_ s: CodingSession) -> [SessionDetails.ActivityLine] { s.details?.activity ?? [] }

    static func code(_ s: CodingSession) -> [DetailField] {
        let pr = Sessions.safeURL(s.prUrl)
        let ci = s.ci.map { ci -> DetailField in
            DetailField(label: "CI", value: ci.state, link: Sessions.safeURL(ci.url))
        } ?? DetailField(label: "CI", value: nil)
        return [
            DetailField(label: "Repo", value: s.repo),
            DetailField(label: "Branch", value: s.branch),
            DetailField(label: "Worktree", value: s.details?.worktree),
            DetailField(label: "PR", value: pr.map(prLabel), link: pr),
            ci,
            DetailField(label: "Agent", value: Sessions.safeURL(s.agentUrl).map { $0.host ?? "link" },
                        link: Sessions.safeURL(s.agentUrl)),
        ]
    }

    static func runtime(_ s: CodingSession) -> [DetailField] {
        let d = s.details
        return [
            DetailField(label: "Model", value: s.model),
            DetailField(label: "Effort", value: s.effort),
            DetailField(label: "Account", value: MonitorRules.poolName(s)),
            DetailField(label: "Provider", value: d?.provider),
            DetailField(label: "Runtime mode", value: d?.runtimeMode),
            DetailField(label: "Fast mode", value: d?.fastMode.map { $0 ? "On" : "Off" }),
            DetailField(label: "Context", value: context(d)),
            DetailField(label: "Helpers", value: helpers(s)),
        ]
    }

    static func cost(_ s: CodingSession) -> [DetailField] {
        let t = s.details?.tokens
        return [
            DetailField(label: "Input tokens", value: t?.input.map(compact)),
            DetailField(label: "Output tokens", value: t?.output.map(compact)),
            DetailField(label: "Cache read", value: t?.cacheRead.map(compact)),
            DetailField(label: "Cache write", value: t?.cacheWrite.map(compact)),
            DetailField(label: "Cost so far", value: costText(s.details)),
        ]
    }

    /// "$4.87 · reported" or "$4.87 · est.". Any source other than reported (or none) reads est.
    /// n/a only when there is no number at all.
    static func costText(_ d: SessionDetails?) -> String? {
        guard let usd = d?.costUsd else { return nil }
        return String(format: "$%.2f", locale: posix, usd) + (d?.costSource == "reported" ? " · reported" : " · est.")
    }

    static func review(_ s: CodingSession) -> [DetailField] {
        let r = s.details?.review
        let round = r?.round.map { n in r?.rounds.map { "\(n) of \($0)" } ?? "\(n)" }
        let blockers: String? = r?.blockers.map { $0.isEmpty ? "None" : $0.joined(separator: "\n") }
        return [
            DetailField(label: "Round", value: round),
            DetailField(label: "Target", value: r?.target.map(score)),
            DetailField(label: "Status", value: r?.status),
            DetailField(label: "Scores", value: scores(r)),
            DetailField(label: "Verdict", value: r?.verdict),
            DetailField(label: "Open blockers", value: blockers),
        ]
    }

    static func timing(_ s: CodingSession, owner: String, now: Double) -> [DetailField] {
        let finished: String?
        if let at = s.finishedAt { finished = Fmt.full(at) } else if Sessions.isActive(s) { finished = "Not yet" } else { finished = nil }
        return [
            DetailField(label: "Owner bot", value: owner),
            DetailField(label: "Started", value: Fmt.full(s.startedAt)),
            DetailField(label: "Run time", value: MonitorRules.runtime(s, now: now)),
            DetailField(label: "Finished", value: finished),
            DetailField(label: "Last update", value: Fmt.ago(MonitorRules.activityAt(s), now: now)),
        ]
    }

    /// Latest round only: "Opus 9 · Codex 9 · Grok –".
    static func scores(_ r: SessionDetails.Review?) -> String? {
        guard let r, !r.scores.isEmpty else { return nil }
        let latest = r.scores.compactMap(\.round).max()
        let shown = r.scores.filter { latest == nil || $0.round == latest }
        return shown.map { "\($0.name) \($0.score.map(score) ?? "–")" }.joined(separator: " · ")
    }

    /// "9", "9.5".
    static func score(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", locale: posix, v)
    }

    /// "81k of 200k (41%)", or just the used part when the window size is unknown.
    static func context(_ d: SessionDetails?) -> String? {
        guard let used = d?.contextUsed else { return nil }
        guard let max = d?.contextMax, max > 0 else { return compact(used) }
        return "\(compact(used)) of \(compact(max)) (\(Int((used / max * 100).rounded()))%)"
    }

    /// "4 (2 running)" or "None". The helper list is real data, so an empty one is "None", not n/a.
    static func helpers(_ s: CodingSession) -> String {
        let all = s.helperList
        if all.isEmpty { return "None" }
        let running = all.filter { $0.status == "running" || $0.status == "in_review" }.count
        return running > 0 ? "\(all.count) (\(running) running)" : "\(all.count)"
    }

    /// 950, 12.4k, 18.1M.
    static func compact(_ n: Double) -> String {
        switch n {
        case ..<1000: return String(Int(n.rounded()))
        case ..<1_000_000: return trim(n / 1000) + "k"
        case ..<1_000_000_000: return trim(n / 1_000_000) + "M"
        default: return trim(n / 1_000_000_000) + "B"
        }
    }

    private static func trim(_ v: Double) -> String {
        v >= 100 ? String(Int(v.rounded())) : String(format: "%.1f", locale: posix, v).replacingOccurrences(of: ".0", with: "")
    }

    /// "PR #48", or the link's last path part.
    static func prLabel(_ url: URL) -> String {
        let parts = url.pathComponents
        if let i = parts.firstIndex(of: "pull"), i + 1 < parts.count { return "PR #\(parts[i + 1])" }
        return url.lastPathComponent.isEmpty ? (url.host ?? "link") : url.lastPathComponent
    }

    /// Everything as text, one line per value, for `--snapshot … details=<id>`.
    static func report(_ s: CodingSession, owner: String, now: Double) -> [String] {
        var lines = ["DETAILS \(s.id) | \(Sessions.title(s, helpers: false)) | \(Sessions.statusLabel(s))"]
        lines.append("DTASK \(task(s) ?? na)")
        lines.append("DPLAN \(planMeta(s) ?? na)")
        for step in plan(s) { lines.append("  DSTEP \(step.state) | \(step.text)") }
        lines.append("DACTIVITY \(activity(s).count)")
        for item in activity(s) {
            lines.append("  DACT \(item.at.map { Fmt.pastClock($0, now: now) } ?? na) | \(item.kind) | \(item.tool ?? "-") | \(item.text)")
        }
        let sections: [(String, [DetailField])] = [("Code", code(s)), ("Runtime", runtime(s)), ("Cost", cost(s)),
                                                   ("Review", review(s)), ("Timing", timing(s, owner: owner, now: now))]
        for (name, fields) in sections {
            for f in fields {
                let value = (f.value ?? na).replacingOccurrences(of: "\n", with: " / ")
                lines.append("DFIELD \(name) | \(f.label) | \(value)\(f.link.map { " | \($0.absoluteString)" } ?? "")")
            }
        }
        return lines
    }
}

// MARK: Panel

/// Click-to-open details for one coding session. A side panel over the Monitor view (full width in a
/// narrow window). It reads the session from every poll, so activity refreshes with the window.
struct SessionDetailsPanel: View {
    let session: CodingSession
    let owner: String
    let now: Double
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    DetailSection(title: "Task and plan", meta: DetailRules.planMeta(session)) { taskAndPlan }
                    DetailSection(title: "Live activity", meta: activityMeta) { activity }
                    DetailSection(title: "Code") { DetailFields(fields: DetailRules.code(session)) }
                    DetailSection(title: "Runtime") {
                        DetailFields(fields: DetailRules.runtime(session))
                        helperList
                    }
                    DetailSection(title: "Tokens and cost") { DetailFields(fields: DetailRules.cost(session)) }
                    DetailSection(title: "Review") { DetailFields(fields: DetailRules.review(session)) }
                    DetailSection(title: "Timing", last: true) {
                        DetailFields(fields: DetailRules.timing(session, owner: owner, now: now))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.surface)
        .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
        .shadow(color: .black.opacity(0.12), radius: 16, x: -4, y: 0)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Details for \(session.title)")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            ToolBadge(session: session).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(Sessions.title(session, helpers: false)).font(Theme.F.cardTitle).foregroundStyle(Theme.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                (Text("started by ").foregroundStyle(Theme.text3)
                 + Text(MonitorRules.shortName(owner)).fontWeight(.medium).foregroundStyle(Theme.text2)
                 + Text(" · \(MonitorRules.poolName(session))").foregroundStyle(Theme.text3))
                    .font(Theme.F.small).lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: 6)
            Pill(text: Sessions.statusLabel(session), tone: MonitorRules.sessionTone(session), bold: true)
                .padding(.top, 2)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.text2)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Theme.surface2))
            }
            .buttonStyle(PlainRowButtonStyle())
            .keyboardShortcut(.cancelAction)
            .help("Close (Esc)")
            .accessibilityLabel("Close details")
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    @ViewBuilder private var taskAndPlan: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(DetailRules.task(session) ?? DetailRules.na)
                .font(Theme.F.body).foregroundStyle(DetailRules.task(session) == nil ? Theme.text3 : Theme.text)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            let steps = DetailRules.plan(session)
            if steps.isEmpty {
                DetailFields(fields: [DetailField(label: "Plan", value: nil)])
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, step in PlanStepRow(step: step) }
                }
            }
        }
    }

    private var activityMeta: String {
        let count = DetailRules.activity(session).count
        let live = Sessions.isActive(session) ? " · refreshes every \(Int(FleetModel.pollSeconds))s" : ""
        return count == 0 ? "" : "last \(count), newest first\(live)"
    }

    @ViewBuilder private var activity: some View {
        let items = DetailRules.activity(session)
        if items.isEmpty {
            Text(DetailRules.na).font(Theme.F.small).foregroundStyle(Theme.text3)
        } else {
            // One time column for the whole list: wider when any line is from an earlier day ("Nov 23, 4:40 PM").
            let earlier = items.contains { item in item.at.map { !Fmt.isSameDay($0, now) } ?? false }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    ActivityRow(item: item, now: now, timeWidth: earlier ? 100 : 62)
                }
            }
        }
    }

    @ViewBuilder private var helperList: some View {
        let helpers = session.helperList
        if !helpers.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(helpers.enumerated()), id: \.offset) { _, helper in
                    let (label, tone) = MonitorRules.helperStatus(helper)
                    HStack(spacing: 8) {
                        Dot(tone: tone, size: 6)
                        Text(MonitorRules.helperName(helper)).font(Theme.F.smallBold).foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Text(MonitorRules.helperLine(helper)).font(Theme.F.caption).foregroundStyle(Theme.text3)
                            .lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 4)
                        Text(label).font(Theme.F.caption).foregroundStyle(Theme.fg(tone)).fixedSize()
                    }
                }
            }
            .padding(.leading, 2).padding(.top, 6)
        }
    }
}

/// Uppercase label, an optional note on the right, then the content. Hairline between sections.
private struct DetailSection<Content: View>: View {
    let title: String
    var meta: String?
    var last = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SectionLabel(text: title)
                Spacer(minLength: 8)
                if let meta, !meta.isEmpty {
                    Text(meta).font(Theme.F.caption).foregroundStyle(Theme.text3).lineLimit(1)
                }
            }
            content()
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.line).frame(height: 1) } }
    }
}

/// Two columns: grey label, value (or a grey "n/a"). A value with a link opens it.
private struct DetailFields: View {
    let fields: [DetailField]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(fields, id: \.label) { field in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(field.label).font(Theme.F.small).foregroundStyle(Theme.text3)
                        .frame(width: 104, alignment: .leading)
                    value(field)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    @ViewBuilder private func value(_ field: DetailField) -> some View {
        if let text = field.value, let url = field.link {
            Button { NSWorkspace.shared.open(url) } label: {
                Text("\(text) ↗").font(Theme.F.smallBold).foregroundStyle(Theme.fg(.indigo)).lineLimit(1)
            }
            .buttonStyle(PlainRowButtonStyle())
            .help(url.absoluteString)
        } else if let text = field.value {
            Text(text).font(Theme.F.small).foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } else {
            Text(DetailRules.na).font(Theme.F.small).foregroundStyle(Theme.text3)
        }
    }
}

private struct PlanStepRow: View {
    let step: SessionDetails.PlanStep

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(tone)
                .frame(width: 14)
            Text(step.text).font(step.state == "current" ? Theme.F.smallBold : Theme.F.small)
                .foregroundStyle(step.state == "pending" ? Theme.text2 : Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(stateLabel): \(step.text)")
    }

    private var icon: String {
        switch step.state {
        case "done": return "checkmark.circle.fill"
        case "current": return "arrow.right.circle.fill"
        case "failed": return "xmark.circle.fill"
        default: return "circle"
        }
    }

    private var tone: Color {
        switch step.state {
        case "done": return Theme.fg(.green)
        case "current": return Theme.fg(.indigo)
        case "failed": return Theme.fg(.red)
        default: return Theme.text3
        }
    }

    private var stateLabel: String {
        switch step.state {
        case "done": return "Done"
        case "current": return "Current"
        case "failed": return "Failed"
        default: return "Pending"
        }
    }
}

private struct ActivityRow: View {
    let item: SessionDetails.ActivityLine
    let now: Double
    let timeWidth: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(item.at.map { Fmt.pastClock($0, now: now) } ?? DetailRules.na).font(Theme.F.caption).monospacedDigit()
                .foregroundStyle(Theme.text3).lineLimit(1).minimumScaleFactor(0.85)
                .frame(width: timeWidth, alignment: .leading)
            Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(item.kind == "error" ? Theme.fg(.red) : Theme.text3).frame(width: 12)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.text).font(Theme.F.small)
                    .foregroundStyle(item.kind == "error" ? Theme.fg(.red) : Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let tool = item.tool, item.kind != "message" {
                    Text(tool).font(Theme.F.caption).foregroundStyle(Theme.text3).lineLimit(1)
                }
            }
        }
    }

    private var icon: String {
        switch item.kind {
        case "message": return "text.bubble"
        case "error": return "exclamationmark.triangle.fill"
        default: return "wrench.and.screwdriver"
        }
    }
}
