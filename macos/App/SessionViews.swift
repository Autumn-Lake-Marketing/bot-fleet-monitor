import AppKit
import SwiftUI

// Session Monitor 3.3 (build 20) Sessions section: rows, the expand card, plan panel, ultracode and
// fan-out lanes, review chips. Ported from claude-sessions-widget App/SessionViews.swift; only names
// that clash with Fleet's changed (T → ST, Fmt → SFmt, the store), and b20's account cards are gone.

// MARK: - Row (collapsed) + expanded card

struct StatusDot: View {
    let tone: Tone; var live = false
    var body: some View {
        Circle().fill(ST.toneFill(tone)).frame(width: 9, height: 9)
            .background(Circle().fill(ST.greenTint).frame(width: 17, height: 17).opacity(live ? 1 : 0))
            .frame(width: 17, height: 17)
    }
}

struct SessionRow: View {
    let s: FullSession
    @ObservedObject var store: SessionStore
    var compact = false
    var wide = true

    var body: some View {
        let isOpen = store.open.contains(s.id)
        let st = s.statusInfo
        let label = st.label + (st.key == "stale" ? " · no update for \(Int(((s.stale_sec ?? 0) / 60).rounded()))m" : "")
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                StatusDot(tone: st.tone, live: s.isLive).help(label).accessibilityLabel(label)
                title
                if !compact {
                    Text(s.accountLabel).font(ST.F.caption).foregroundStyle(ST.text2).lineLimit(1)
                        .padding(.horizontal, 9).padding(.vertical, 2)
                        .background(Capsule().fill(ST.surface2)).overlay(Capsule().stroke(ST.line)).fixedSize()
                    progress
                }
                VStack(alignment: .trailing, spacing: 1) {
                    if s.isRunning || s.isReview, SFmt.date(s.start_time) != nil {
                        TimelineView(.periodic(from: .now, by: 30)) { _ in Text(SFmt.dur(s.liveRuntime())) }
                    } else {
                        Text(SFmt.dur(s.runtime_sec))
                    }
                    if let f = s.finishedLabel() { Text(f).font(.system(size: 11)).foregroundStyle(ST.text2).lineLimit(1) }
                }
                .font(.system(size: 12.5)).foregroundStyle(ST.text3).monospacedDigit().fixedSize().frame(minWidth: 58, alignment: .trailing)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(ST.text3)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                if s.dismissed_at != nil {
                    Button("Restore") { store.dismiss(s, undo: true) }.buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(ST.accent).fixedSize()
                        .disabled(store.sending.contains(s.id))
                } else {
                    Button { store.dismiss(s, undo: false) } label: {
                        Image(systemName: "xmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(ST.text3)
                            .frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Dismiss").accessibilityLabel("Dismiss \(s.title)")
                    .disabled(store.sending.contains(s.id))
                }
            }
            .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 10)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { store.toggle(s.id) } }
            .accessibilityAddTraits(.isButton)
            if isOpen {
                Rectangle().fill(ST.line).frame(height: 1)
                SessionCard(s: s, store: store, wide: wide).padding(.horizontal, compact ? 14 : 20).padding(.vertical, 16)
            }
        }
        .sessionCard()
        .opacity(s.dismissed_at != nil ? 0.72 : 1)
    }

    var title: some View {
        let attn = s.needsAttention && s.attention != nil ? (s.attention ?? "").replacingOccurrences(of: "stopped early: ", with: "Stopped early: ") : ""
        return VStack(alignment: .leading, spacing: 1) {
            Text(s.title).font(ST.F.rowTitle).lineLimit(1).truncationMode(.tail)
            Text(s.metaLine).font(.system(size: 12)).foregroundStyle(ST.text2).lineLimit(1).truncationMode(.tail)
            if !attn.isEmpty {
                Text(attn).font(.system(size: 12)).foregroundStyle(ST.red).lineLimit(1).truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(s.name ?? s.subtitle)
    }

    @ViewBuilder var progress: some View {
        if let rv = s.review, s.isReview || rv.isReport || rv.status == "passed" || rv.status == "stopped" {
            let passed = !s.isReview && !rv.isReport && rv.status == "passed"
            let stopped = !s.isReview && !rv.isReport && rv.status == "stopped"
            let text = s.isReview ? "🔍 In review · r\(Int(rv.round ?? 1))/\(Int(rv.max ?? 3))" : rv.isReport ? "📋 Report ready · \(rv.scores)" : rv.head
            Text(text)
                .font(.system(size: passed || stopped ? 10 : 11.5, weight: .semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, passed || stopped ? 6 : 9).padding(.vertical, passed || stopped ? 0 : 2)
                .background(Capsule().fill(passed ? ST.greenTint : stopped ? ST.amberTint : ST.violetTint))
                .foregroundStyle(passed ? ST.green : stopped ? ST.amber : ST.violet)
                .help(rv.line)
        } else if let u = s.ultra {
            let on = s.isRunning && (u.counts?.running ?? 0) > 0
            Text("⚡ " + u.summary).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 9).padding(.vertical, 2)
                .background(Capsule().fill(on ? ST.accentTint : ST.surface2))
                .foregroundStyle(on ? ST.accent : ST.text2)
        } else if let st = s.step {
            HStack(spacing: 8) {
                Text(st.txt).font(.system(size: 12)).foregroundStyle(ST.text2).fixedSize()
                Meter(value: st.pct, color: s.status == "finished" ? ST.neutral : ST.greenFill, height: 4)
            }
            .frame(width: 112)
        } else {
            Color.clear.frame(width: 112, height: 1)
        }
    }
}

/// Review stack panel: round, reviewer chips with score / ⏳ / ⏭, verdict.
struct ReviewView: View {
    let rv: Review
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(rv.isProject || rv.isReport ? "🔍 Whole-project review · \(rv.head)" : "🔍 Review stack · \(rv.head) · target \(Int(rv.target ?? 9))").font(.system(size: 13, weight: .semibold))
            FlowLayout(spacing: 6) {
                ForEach(rv.reviewers, id: \.self) { r in
                    let tone: Tone = r.status == "running" ? .violet : r.status == "skipped" || rv.isProject || rv.isReport ? .gray : (r.status == "failed" || r.status == "stopped") ? .red
                        : (r.score ?? 0) >= (rv.target ?? 9) ? .green : .amber
                    let acct = (r.name ?? "").hasPrefix("Opus") && r.account != nil && !(r.name ?? "").contains("(") ? " · \(r.account ?? "")" : ""
                    Text("\(r.short)\(acct) \(r.value)").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        .padding(.horizontal, 9).padding(.vertical, 2)
                        .background(Capsule().fill(ST.toneTint(tone))).foregroundStyle(ST.tone(tone))
                        .help([r.model, r.account, r.skipped].compactMap { $0 }.joined(separator: " · "))
                }
            }
            if let v = rv.verdict { Text(v).font(ST.F.small).foregroundStyle(ST.text2) }
        }
    }
}

struct Chip: View {
    let t: String; var strong = false
    var body: some View {
        Text(t).font(.system(size: 12, weight: strong ? .bold : .regular)).lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 9).padding(.vertical, 2)
            .background(Capsule().fill(strong ? ST.accentTint : ST.surface2))
            .overlay(Capsule().stroke(strong ? .clear : ST.line))
            .foregroundStyle(strong ? ST.accent : ST.text2)
    }
}

struct SessionCard: View {
    let s: FullSession
    @ObservedObject var store: SessionStore
    var wide = true
    @State private var showDetails = false

    var maxEffort: Bool { (s.effort ?? "").range(of: "^(max|xhigh|extra|ultra)", options: [.regularExpression, .caseInsensitive]) != nil }
    var facts: [String] {
        let tk = s.tokens
        let soFar = s.usage_live == true ? " so far" : ""
        let cost = s.cost_usd.map { SFmt.money($0) + soFar } ?? (s.isRunning ? "cost at end" : "cost not reported")
        let list: [String?] = [s.machine ?? "Grok Bot box", s.accountLabel, s.branch.map { "branch \($0)" }, s.folder, s.model,
                               (s.effort != nil && !maxEffort) ? "effort \(s.effort ?? "")" : nil,
                               "tokens\(soFar) in \(SFmt.num(tk?.input)) · out \(SFmt.num(tk?.output)) · cache \(SFmt.num((tk?.cache_read ?? 0) + (tk?.cache_write ?? 0)))",
                               cost]
        return list.compactMap { $0 }.filter { !$0.isEmpty }
    }

    var body: some View {
        let st = s.statusInfo
        let tone: Tone = st.key == "finished" ? .green : st.tone
        let meta = [s.isRunning ? SFmt.dur(s.liveRuntime()) : SFmt.dur(s.runtime_sec), s.ownerName, s.finishedLabel() ?? "",
                    s.isRunning ? s.last_activity.map { "last activity " + SFmt.stamp($0) } ?? "" : "",
                    s.superseded == true ? "replaced by a newer session" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text(s.name ?? s.id).font(ST.F.title).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let u = s.pr_url, u.hasPrefix("https://github.com/"), let url = URL(string: u) {
                    Link("PR #\(s.pr.map { String(Int($0)) } ?? "") ↗", destination: url).font(.system(size: 13))
                }
                Button(s.dismissed_at != nil ? "Undo dismiss" : "Dismiss") { store.dismiss(s, undo: s.dismissed_at != nil) }.controlSize(.small)
                    .disabled(store.sending.contains(s.id))
            }
            .padding(.bottom, 8)
            HStack(spacing: 10) {
                Text(st.label + (s.waiting_note.map { " · " + $0 } ?? "") + (st.key == "stale" ? " · no update for \(Int(((s.stale_sec ?? 0) / 60).rounded()))m" : ""))
                    .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 9).padding(.vertical, 2)
                    .background(Capsule().fill(ST.toneTint(tone))).foregroundStyle(ST.tone(tone)).fixedSize()
                Text(meta).font(ST.F.small).foregroundStyle(ST.text2).lineLimit(2)
            }
            .padding(.bottom, 10)
            FlowLayout(spacing: 6) {
                if maxEffort, let e = s.effort { Chip(t: e.uppercased() + " effort", strong: true) }
                ForEach(facts, id: \.self) { Chip(t: $0) }
            }
            .padding(.bottom, 14)
            if let rv = s.review, !rv.reviewers.isEmpty { ReviewView(rv: rv).padding(.bottom, 12) }
            if !s.fanout.isEmpty { FanoutView(items: s.fanout).padding(.bottom, 12) }
            if let n = s.note, s.attention == nil { Text("ℹ " + n).font(ST.F.body).foregroundStyle(ST.text2).padding(.bottom, 12) }
            if let a = s.attention { warning(a).padding(.bottom, 14) }
            if s.status == "resumed", let by = s.resumed_by {
                Text("Continued in **\(by)**" + (s.status_before_resume == "paused_limit" ? " after the usage limit." : "."))
                    .font(ST.F.body).foregroundStyle(ST.text2).padding(.bottom, 12)
            }
            if let u = s.ultra { UltraPanel(s: s, u: u) } else {
                if wide {
                    HStack(alignment: .top, spacing: 16) { left.frame(maxWidth: .infinity); PlanPanel(s: s).frame(maxWidth: .infinity) }
                } else {
                    VStack(alignment: .leading, spacing: 12) { left; PlanPanel(s: s) }
                }
            }
            Button { showDetails.toggle() } label: { Text(showDetails ? "Hide details" : "Details").font(.system(size: 13)).foregroundStyle(ST.accent) }
                .buttonStyle(.plain).padding(.top, 12)
            if showDetails { details.padding(.top, 4) }
        }
    }

    func warning(_ a: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("⚠ " + a).fontWeight(.semibold).foregroundStyle(ST.amber)
            if s.status == "paused_limit" { Text("It needs a resume after the reset" + (s.limit_reset.map { " (\(SFmt.when($0)))" } ?? "") + ".") }
            else if s.resumed_by != nil { Text("It was resumed afterwards, so nothing to do.") }
            else if let f = s.suggested_fix {
                (Text("Suggested fix: ") + Text(f.replacingOccurrences(of: "Resume with: ", with: "")).font(ST.F.mono)).textSelection(.enabled)
            }
        }
        .font(ST.F.body).foregroundStyle(ST.text)
        .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ST.radius).fill(ST.amberTint))
    }

    var left: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !s.stages.isEmpty { StagesList(s: s) }
            VStack(alignment: .leading, spacing: 4) {
                Text("RIGHT NOW").font(ST.F.label).kerning(0.6).foregroundStyle(ST.text2)
                Text(s.current_step ?? (s.isRunning ? "Starting up…" : "No last step reported.")).font(ST.F.body).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: ST.radius).fill(ST.surface2))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            ActList(title: "Recent activity", rows: s.recent_messages.map { ($0.ts, $0.text ?? "", false) })
            ActList(title: "Recent actions", rows: s.recent_actions.map { ($0.ts, ($0.what ?? $0.tool ?? "") + ($0.ok == false ? " ✗" : ""), $0.ok == false) })
            ActList(title: "Errors (\(Int(s.error_count ?? 0)))", rows: s.errors.map { ($0.ts, ($0.what.map { $0 + " — " } ?? "") + ($0.text ?? ""), true) })
            Text([s.model, "\(Int(s.tool_calls ?? 0)) tool calls", s.start_time.map { "started " + SFmt.stamp($0) }, s.cost_usd.map { SFmt.money($0) }]
                    .compactMap { $0 }.joined(separator: " · ")).font(ST.F.small).foregroundStyle(ST.text2).padding(.top, 10)
            Button("Open on the web dashboard") {
                if let url = store.webURL(row: s.id) { NSWorkspace.shared.open(url) }
            }
            .buttonStyle(.plain).font(ST.F.small).foregroundStyle(ST.accent).padding(.top, 8)
        }
    }
}

// MARK: - Plan, stages, helpers

struct Mark: View {
    let kind: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            switch kind {
            case "completed":
                Circle().fill(ST.greenFill)
                Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
            case "in_progress":
                if reduceMotion {
                    Circle().stroke(ST.accent, lineWidth: 2)
                } else {
                    // Rotation comes from the wall clock, so it keeps spinning however often the data refreshes.
                    TimelineView(.animation) { ctx in
                        Circle().trim(from: 0.12, to: 1).stroke(ST.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9 * 360))
                    }
                }
            case "paused":
                Circle().fill(ST.amberFill)
                Image(systemName: "pause.fill").font(.system(size: 7)).foregroundStyle(.white)
            case "failed":
                Circle().fill(ST.redFill)
                Image(systemName: "xmark").font(.system(size: 7, weight: .bold)).foregroundStyle(.white)
            default:
                Circle().stroke(ST.line, lineWidth: 2)
            }
        }
        .frame(width: 16, height: 16)
    }
}

struct StagesList: View {
    let s: FullSession
    var body: some View {
        let firstOpen = s.stages.firstIndex { $0.done != true }
        VStack(alignment: .leading, spacing: 0) {
            Text("STAGES").font(ST.F.label).kerning(0.6).foregroundStyle(ST.text2).padding(.bottom, 4)
            ForEach(Array(s.stages.enumerated()), id: \.offset) { i, x in
                let kind: String = x.done == true ? "completed" : i != firstOpen ? "pending"
                    : s.isLive ? "in_progress" : ["finished": "completed", "paused_limit": "paused", "resumed": "paused"][s.status ?? ""] ?? "failed"
                HStack(spacing: 10) { Mark(kind: kind); Text(x.name ?? "").font(ST.F.body) }.padding(.vertical, 6)
                if i < s.stages.count - 1 { Rectangle().fill(ST.line).frame(height: 1) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: ST.radius).fill(ST.surface2))
        .overlay(RoundedRectangle(cornerRadius: ST.radius).stroke(ST.line))
    }
}

struct PlanPanel: View {
    let s: FullSession
    var body: some View {
        let running = s.isLive
        let endAs = ["finished": "completed", "paused_limit": "paused", "resumed": "paused", "running": "paused"][s.status ?? ""] ?? "failed"
        let items: [(PlanItem, String)] = (s.plan?.items ?? []).map { i in (i, (!running && i.status == "in_progress") ? endAs : (i.status ?? "pending")) }
        let total = items.count, done = items.filter { $0.1 == "completed" }.count
        let cur = items.firstIndex { $0.1 == "in_progress" }
        let x = cur.map { $0 + 1 } ?? min(done + 1, total)
        let firstNext = items.firstIndex { $0.1 == "pending" }
        let src: String = ["from task": "from task", "subagents": "subagents & workflows", "plan file": "plan file"][s.plan?.source ?? ""] ?? ""
        VStack(alignment: .leading, spacing: 6) {
            (Text(items.isEmpty ? "PLAN" : done == total ? "PLAN · ALL \(total) DONE" : "PLAN · STEP \(x) OF \(total)")
                + Text(src.isEmpty ? "" : "  (\(src))").font(.system(size: 11)).foregroundColor(ST.text3))
                .font(ST.F.label).kerning(0.6).foregroundStyle(ST.text2)
            if items.isEmpty {
                Text("No step-by-step plan from this session." + (s.stages.isEmpty ? "" : " The stage list shows its progress."))
                    .font(ST.F.body).foregroundStyle(ST.text2).padding(.bottom, 8)
            } else {
                Group {
                    if items.count <= 8 {
                        rows(items, firstNext: firstNext)
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView { rows(items, firstNext: firstNext) }
                                .frame(height: 300)
                                .onAppear { if let c = cur { proxy.scrollTo(c, anchor: .center) } }
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ST.radius).fill(ST.surface2))
        .overlay(RoundedRectangle(cornerRadius: ST.radius).stroke(ST.line))
    }

    func rows(_ items: [(PlanItem, String)], firstNext: Int?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, pair in
                if i == firstNext {
                    Text("NEXT STEPS").font(ST.F.label).kerning(0.6).foregroundStyle(ST.text2).padding(.top, 10).padding(.bottom, 2)
                }
                row(pair.0, pair.1).id(i)
                if i < items.count - 1 && pair.1 != "in_progress" && i + 1 != firstNext { Rectangle().fill(ST.line).frame(height: 1) }
            }
        }
    }

    func row(_ it: PlanItem, _ st: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Mark(kind: st).padding(.top, 1)
            Text(st == "in_progress" ? (it.activeForm ?? it.content ?? "") : (it.content ?? ""))
                .font(.system(size: 13.5, weight: st == "in_progress" ? .semibold : .regular))
                .foregroundStyle(st == "completed" ? ST.text3 : st == "pending" ? ST.text2 : st == "failed" ? ST.red : ST.text)
                .strikethrough(st == "completed", color: ST.text3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6).padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(st == "in_progress" ? ST.accentTint : .clear))
    }
}

struct FanoutView: View {
    let items: [Fanout]
    @State private var open = false
    var body: some View {
        let running = items.filter { $0.status == "running" }.count
        VStack(alignment: .leading, spacing: 6) {
            Button { open.toggle() } label: {
                HStack(spacing: 8) {
                    Text("Split into \(items.count) helper\(items.count == 1 ? "" : "s")").font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 9).padding(.vertical, 2).background(Capsule().fill(ST.accentTint)).foregroundStyle(ST.accent)
                    if running > 0 { Text("\(running) still running").font(ST.F.small).foregroundStyle(ST.accent) }
                }
            }
            .buttonStyle(.plain)
            if open {
                ForEach(Array(items.enumerated()), id: \.offset) { _, f in
                    HStack(spacing: 8) {
                        Mark(kind: ["running": "in_progress", "done": "completed", "failed": "failed", "stopped": "paused"][f.status ?? ""] ?? "pending")
                        (Text(f.desc ?? "Helper") + Text(" · \(f.kind == "agent" ? "agent" : "background task") · \(f.status ?? "")").foregroundColor(ST.text3))
                            .font(ST.F.small).lineLimit(2)
                    }
                }
            }
        }
    }
}

// MARK: - Ultracode lanes (main agent + parallel helpers)

struct Pulse: View {
    var color: Color = ST.accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        if reduceMotion {
            Circle().fill(color).frame(width: 9, height: 9).frame(width: 19, height: 19)
        } else {
            TimelineView(.animation) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                ZStack {
                    Circle().fill(color.opacity(0.45 * (1 - t))).frame(width: 9 + 10 * t, height: 9 + 10 * t)
                    Circle().fill(color).frame(width: 9, height: 9)
                }
                .frame(width: 19, height: 19)
            }
        }
    }
}

struct StatusChip: View {
    let st: String
    var body: some View {
        let tone: Tone = st == "done" ? .green : st == "failed" ? .red : st == "running" ? .gray : .amber
        Text(st).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(st == "running" ? ST.accentTint : ST.toneTint(tone)))
            .foregroundStyle(st == "running" ? ST.accent : ST.tone(tone)).fixedSize()
    }
}

struct LaneRow: View {
    let lane: UltraLane; let running: Bool; let key: String
    @State private var open = false
    var st: String { (!running && lane.status == "running") ? "stopped" : (lane.status ?? "running") }
    var subtitle: String {
        let sd = lane.steps.filter { $0.status == "done" }.count
        let base: String = lane.kind == "workflow" ? "workflow · \(sd)/\(lane.steps.count) steps" : "subagent"
        return base + (lane.detail.map { " · " + $0 } ?? "")
    }
    var elapsed: String {
        guard let a = SFmt.date(lane.start) else { return "" }
        return SFmt.dur((SFmt.date(lane.end) ?? SClock.now).timeIntervalSince(a))
    }
    func stepChip(_ x: UltraStep) -> some View {
        let xs: String = (!running && x.status == "running") ? "stopped" : (x.status ?? "")
        let mark: String = xs == "done" ? "✓ " : xs == "failed" ? "✗ " : ""
        let col: Color = xs == "done" ? ST.text3 : xs == "failed" ? ST.red : xs == "running" ? ST.accent : ST.text
        return Text(mark + (x.title ?? "")).font(ST.F.caption).strikethrough(xs == "done", color: ST.text3).foregroundStyle(col)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6).fill(ST.surface))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(ST.line))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if st == "running" { Pulse() } else {
                    Circle().fill(st == "done" ? ST.greenFill : st == "failed" ? ST.redFill : ST.amberFill).frame(width: 9, height: 9).frame(width: 19, height: 19)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(lane.title ?? "Helper").font(ST.F.body).lineLimit(2)
                    Text(subtitle).font(ST.F.caption).foregroundStyle(ST.text3).lineLimit(1)
                }
                Spacer(minLength: 6)
                StatusChip(st: st)
                Text(elapsed).font(ST.F.caption).foregroundStyle(ST.text3).monospacedDigit().frame(width: 52, alignment: .trailing)
                if !lane.steps.isEmpty {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(ST.text3).rotationEffect(.degrees(open ? 90 : 0))
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle())
            .onTapGesture { if !lane.steps.isEmpty { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } }
            if open && !lane.steps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(lane.steps.count) parallel step\(lane.steps.count > 1 ? "s" : "")").font(.system(size: 11, weight: .semibold)).foregroundStyle(ST.accent)
                    FlowLayout(spacing: 6) { ForEach(Array(lane.steps.enumerated()), id: \.offset) { _, x in stepChip(x) } }
                }
                .padding(.leading, 39).padding(.trailing, 10).padding(.bottom, 10)
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(ST.surface2))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ST.line))
        .onAppear { open = UltraPanel.snapshotOpenFirst && key.hasSuffix("#0") }
    }
}

struct UltraWave: Identifiable { let id: Int; var lanes: [(Int, UltraLane)] }

struct UltraPanel: View {
    static var snapshotOpenFirst = false
    let s: FullSession; let u: Ultra
    var running: Bool { s.isLive }
    var waves: [UltraWave] {
        var out: [UltraWave] = []
        for (i, l) in u.lanes.enumerated() {
            let w = l.wave.map { Int($0) } ?? i
            if let k = out.firstIndex(where: { $0.id == w }) { out[k].lanes.append((i, l)) } else { out.append(UltraWave(id: w, lanes: [(i, l)])) }
        }
        return out
    }
    var mainRow: some View {
        let head: String = "Main agent · " + (running ? "now" : "last update") + (u.main?.at.map { " · " + SFmt.stamp($0) } ?? "")
        let txt: String = u.main?.text ?? s.current_step ?? "Working…"
        return HStack(alignment: .top, spacing: 10) {
            if running { Pulse() } else { Circle().fill(ST.greenFill).frame(width: 9, height: 9).frame(width: 19, height: 19) }
            VStack(alignment: .leading, spacing: 2) {
                Text(head).font(.system(size: 12, weight: .semibold)).foregroundStyle(ST.accent)
                Text(txt).font(ST.F.body).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8).fill(ST.accentTint))
    }
    func lanesView(_ w: UltraWave) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(w.lanes, id: \.0) { pair in LaneRow(lane: pair.1, running: running, key: "\(s.id)#\(pair.0)") }
        }
    }
    @ViewBuilder func waveView(_ w: UltraWave) -> some View {
        if w.lanes.count > 1 {
            VStack(alignment: .leading, spacing: 4) {
                Text("∥ \(w.lanes.count) in parallel").font(.system(size: 11, weight: .semibold)).foregroundStyle(ST.accent)
                HStack(alignment: .top, spacing: 10) {
                    Rectangle().fill(ST.accent.opacity(0.35)).frame(width: 3)
                    lanesView(w)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2)
        } else {
            lanesView(w)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ULTRACODE · " + u.summary.uppercased()).font(ST.F.label).kerning(0.6).foregroundStyle(ST.text2)
            mainRow
            if u.lanes.isEmpty { Text("No helpers started yet.").font(ST.F.body).foregroundStyle(ST.text2) }
            ForEach(waves) { w in waveView(w) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: ST.radius).stroke(ST.line))
    }
}

// MARK: - Details

struct ActList: View {
    let title: String; let rows: [(String?, String, Bool)]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title.uppercased()).font(ST.F.label).kerning(0.6).foregroundStyle(ST.text2).padding(.top, 14).padding(.bottom, 4)
            if rows.isEmpty { Text("None.").font(ST.F.small).foregroundStyle(ST.text2).padding(.vertical, 4) }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack(alignment: .top, spacing: 10) {
                    Text(SFmt.stamp(r.0)).font(.system(size: 12)).foregroundStyle(ST.text3).monospacedDigit().frame(width: 64, alignment: .leading)
                    Text(r.1).font(ST.F.small).foregroundStyle(r.2 ? ST.red : ST.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 5)
                Rectangle().fill(ST.line).frame(height: 1)
            }
        }
    }
}
