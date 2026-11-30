import SwiftUI

// The Sessions section of the window: Session Monitor 3.3 (build 20)'s session list with its folds
// "Recent · 7 days" and "Dismissed", banners and the dismiss toast. Ported from
// claude-sessions-widget App/DashboardView.swift (b20's header and account cards are not ported).

struct SessionsSection: View {
    @ObservedObject var store: SessionStore
    /// Window width: rows go compact under 640 points, the card splits in two from 760.
    let width: CGFloat

    private var compact: Bool { width < 640 }
    private var wide: Bool { width >= 760 }

    var body: some View {
        let lists = store.lists
        VStack(alignment: .leading, spacing: 0) {
            SessionsLabel(text: "Sessions", count: store.doc == nil ? nil : lists.main.count, meta: meta)
            SessionBanners(store: store).padding(.bottom, store.problem == nil && !store.noData ? 0 : 8)
            if lists.main.isEmpty {
                if store.doc != nil { EmptyCard(text: "No sessions running.") }
            }
            VStack(spacing: 8) {
                ForEach(lists.main) { s in SessionRow(s: s, store: store, compact: compact, wide: wide).id(s.id) }
            }

            if store.doc != nil {
                FoldHeader(text: "Recent · 7 days", count: lists.recent.count, open: store.showRecent) { store.setShowRecent(!store.showRecent) }
                if store.showRecent {
                    if lists.recent.isEmpty { EmptyCard(text: "Nothing else in the last 7 days.") }
                    VStack(spacing: 8) {
                        ForEach(lists.recent) { s in SessionRow(s: s, store: store, compact: compact, wide: wide).id(s.id) }
                    }
                }

                FoldHeader(text: "Dismissed", count: lists.hidden.count, open: store.showDismissed) { store.showDismissed.toggle() }
                if store.showDismissed {
                    if lists.hidden.isEmpty { EmptyCard(text: "No dismissed sessions.") }
                    VStack(spacing: 8) {
                        ForEach(lists.hidden) { s in SessionRow(s: s, store: store, compact: compact, wide: wide).id(s.id) }
                    }
                }
            }
        }
    }

    /// b20's header line, now on the section: "3 running · 🔍 1 in review · updated 5:48 PM".
    private var meta: String {
        guard let d = store.doc else {
            if store.problem == .notConfigured || store.problem == .noToken { return "Not set up" }
            if store.problem != nil { return "Not connected" }
            return store.noData ? "No data yet" : "Loading…"
        }
        let main = store.lists.main
        let run = main.filter { $0.isRunning }.count, att = main.filter { $0.needsAttention }.count, rev = main.filter { $0.isReview }.count
        return "\(run) running" + (rev > 0 ? " · 🔍 \(rev) in review" : "") + (att > 0 ? " · \(att) need\(att == 1 ? "s" : "") attention" : "")
            + " · updated " + SFmt.stamp(d.received_at ?? d.generated_at)
    }
}

/// Offline / token / setup state for the sessions feed, and "no update from the box".
struct SessionBanners: View {
    @ObservedObject var store: SessionStore

    var body: some View {
        VStack(spacing: 8) {
            if let p = store.problem {
                let from = store.doc.map { "Showing data from \(SFmt.stamp($0.received_at ?? $0.generated_at)). " } ?? ""
                let setup = p == .noToken || p == .notConfigured
                SessionBanner(tone: setup || p == .signIn ? .info : .bad, title: p.title, text: from + p.detail,
                              action: p == .notConfigured ? nil : ("Retry", { store.poke() }))
            } else if let d = store.doc, let s = d.boxSilent(), s > SessionRules.boxSilent {
                SessionBanner(tone: .warn, title: "No update from the box for \(SFmt.ago(s))",
                              text: "Last push \(SFmt.stamp(d.received_at)). Running sessions may have finished since.")
            }
            if store.noData && store.problem == nil {
                SessionBanner(tone: .neutral, title: "No data from the box yet.", text: "The collector pushes every 30 s while anything runs.")
            }
        }
    }
}

struct SessionBanner: View {
    enum Tone { case bad, warn, info, neutral }
    let tone: Tone
    let title: String
    let text: String
    var action: (String, () -> Void)? = nil

    var body: some View {
        let (fg, bg): (Color, Color) = tone == .bad ? (ST.red, ST.redTint) : tone == .warn ? (ST.amber, ST.amberTint) : tone == .info ? (ST.accent, ST.accentTint) : (ST.text2, ST.surface)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(fg).fixedSize(horizontal: false, vertical: true)
            Text(text).font(.system(size: 13)).foregroundStyle(tone == .neutral ? ST.text2 : ST.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let a = action {
                Button(a.0, action: a.1).buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).foregroundStyle(fg)
                    .padding(.horizontal, 10).padding(.vertical, 2).overlay(Capsule().stroke(fg.opacity(0.6)))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: ST.radius).fill(bg))
        .overlay(RoundedRectangle(cornerRadius: ST.radius).stroke(tone == .neutral ? ST.line : .clear))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Small pieces

/// "SESSIONS (4)" with b20's header line on the right.
struct SessionsLabel: View {
    let text: String
    var count: Int? = nil
    var meta: String = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(text.uppercased()).font(ST.F.label).kerning(0.6).foregroundStyle(ST.text2)
            if let count { Text("(\(count))").font(.system(size: 11)).foregroundStyle(ST.text3) }
            Spacer(minLength: 8)
            if !meta.isEmpty {
                Text(meta).font(Theme.F.small).foregroundStyle(ST.text3).lineLimit(1).truncationMode(.tail)
            }
        }
        .padding(.horizontal, 4).padding(.top, 4).padding(.bottom, 8)
        .accessibilityAddTraits(.isHeader)
    }
}

struct FoldHeader: View {
    let text: String
    let count: Int
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0))
                Text(text.uppercased()).font(ST.F.label).kerning(0.6)
                Text("(\(count))").font(.system(size: 11)).foregroundStyle(ST.text3)
            }
            .foregroundStyle(ST.accent).contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, 4).padding(.top, 22).padding(.bottom, 8)
        .accessibilityLabel("\(text), \(count) sessions, \(open ? "expanded" : "collapsed")")
    }
}

struct EmptyCard: View {
    let text: String

    var body: some View {
        Text(text).font(ST.F.body).foregroundStyle(ST.text2)
            .padding(.horizontal, 16).padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: ST.radius).fill(ST.surface))
            .overlay(RoundedRectangle(cornerRadius: ST.radius).stroke(ST.line))
    }
}

/// "Dismissed “…” · Undo", at the bottom of the window.
struct SessionToastView: View {
    let t: SessionToast
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text(t.text).lineLimit(1).foregroundStyle(t.bad ? Color(hex: 0xffb3bc) : .white)
            if t.undo != nil { Button("Undo", action: undo).buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Color(hex: 0x9cc0ff)) }
        }
        .font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: ST.radius).fill(Color(hex: 0x1d1e20)).shadow(color: .black.opacity(0.2), radius: 10, y: 4))
    }
}
