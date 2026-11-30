import SwiftUI

// The accounts strip, unchanged from the Monitor view on main (moved here when Monitor went away).

/// White card with an uppercase title, a right-aligned note, and its rows.
private struct MonitorPanel<Content: View>: View {
    let title: String
    let meta: Text
    var fills = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SectionLabel(text: title).layoutPriority(1)
                Spacer(minLength: 8)
                meta.font(Theme.F.small).foregroundStyle(Theme.text3).lineLimit(1)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Rectangle().fill(Theme.line).frame(height: 1)
            content()
            if fills { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, maxHeight: fills ? CGFloat.infinity : nil, alignment: .top)
        .card()
    }
}

// MARK: Accounts

/// Main Claude, Admin Claude, Cursor, Codex and Grok, each with a signal chip and its reset.
struct AccountsPanel: View {
    let cards: [AccountCard]
    let now: Double
    @Environment(\.widthClass) private var width

    var body: some View {
        MonitorPanel(title: "Accounts", meta: meta) {
            if cards.isEmpty {
                Text("No usage pushed yet.").font(Theme.F.small).foregroundStyle(Theme.text3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 14)
            } else if width == .narrow {
                VStack(spacing: 0) {
                    ForEach(Array(cards.enumerated()), id: \.element.kind) { index, card in
                        if index > 0 { Rectangle().fill(Theme.line).frame(height: 1) }
                        AccountTile(card: card, now: now, row: true)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(cards.enumerated()), id: \.element.kind) { index, card in
                        if index > 0 { Rectangle().fill(Theme.line).frame(width: 1) }
                        AccountTile(card: card, now: now, row: false)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var meta: Text {
        let text = MonitorRules.headerText(cards)
        let worst = cards.map(\.signal).max() ?? .ok
        return worst == .ok ? Text(text) : Text(text).fontWeight(.semibold).foregroundStyle(Theme.fg(worst.tone))
    }
}

/// One account. `row` lays it out as a full-width row (narrow windows) with the bars on the right.
private struct AccountTile: View {
    let card: AccountCard
    let now: Double
    let row: Bool

    var body: some View {
        Group {
            if row {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) { title; useFirst }
                        numbers
                        details
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 8) {
                        SignalChip(signal: card.signal)
                        labelledBars.frame(width: 150)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    // Use first drops under the name when the tile is too narrow for both.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            title.fixedSize()
                            useFirst
                            Spacer(minLength: 4)
                            SignalChip(signal: card.signal)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                title
                                Spacer(minLength: 4)
                                SignalChip(signal: card.signal)
                            }
                            useFirst
                        }
                    }
                    numbers
                    details
                    Spacer(minLength: 8)
                    bars
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .help(tooltip)
    }

    private var title: some View {
        Text(card.name.uppercased()).font(.system(size: 12, weight: .semibold)).tracking(0.4)
            .foregroundStyle(Theme.text).lineLimit(1)
    }

    @ViewBuilder private var useFirst: some View {
        if card.useFirst { Pill(text: "Use first", tone: .indigo, uppercase: true) }
    }

    /// "6% weekly", or Cursor's "3.9% Models   22.9% Other". Numbers at Session Monitor 3.3 b20's size (12.5 pt semibold).
    private var numbers: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            ForEach(Array(card.headline.enumerated()), id: \.offset) { _, meter in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(meter.used.map(MonitorRules.pct) ?? (meter.noLimit ? "No limit" : "–"))
                        .font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(meter.signal == .ok ? Theme.text : Theme.fg(meter.signal.tone))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(meter.label == "Weekly" ? "weekly" : meter.label).font(Theme.F.small)
                        .foregroundStyle(Theme.text3).lineLimit(1)
                }
            }
        }
    }

    /// "Weekly 37%", "5-hour no limit", then "Resets Fri 6:00 PM".
    @ViewBuilder private var details: some View {
        ForEach(Array(card.others.enumerated()), id: \.offset) { _, meter in
            (Text(meter.label).fontWeight(.medium).foregroundStyle(Theme.text2)
             + Text(" " + (meter.noLimit ? "no limit" : meter.used.map(MonitorRules.pct) ?? "–"))
                .foregroundStyle(meter.signal == .ok ? Theme.text3 : Theme.fg(meter.signal.tone)))
                .font(Theme.F.small).lineLimit(1)
        }
        if let reset = card.resetAt {
            (Text("Resets").fontWeight(.medium).foregroundStyle(Theme.text2)
             + Text(" " + MonitorRules.resetText(reset, now: now)).foregroundStyle(Theme.text3))
                .font(Theme.F.small).lineLimit(1)
        }
    }

    /// One thin bar per meter with a number.
    private var bars: some View {
        VStack(spacing: 4) {
            ForEach(Array(barMeters.enumerated()), id: \.offset) { _, meter in
                Bar(fraction: (meter.used ?? 0) / 100, tone: barTone(meter), height: 4)
            }
        }
    }

    private var labelledBars: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ForEach(Array(barMeters.enumerated()), id: \.offset) { _, meter in
                HStack(spacing: 8) {
                    Text(meter.label == "used" ? "Used" : meter.label).font(Theme.F.caption)
                        .foregroundStyle(Theme.text3).lineLimit(1).frame(width: 52, alignment: .leading)
                    Bar(fraction: (meter.used ?? 0) / 100, tone: barTone(meter), height: 4)
                }
            }
        }
    }

    private var barMeters: [MonitorMeter] { card.meters.filter { !$0.noLimit && $0.used != nil } }

    private func barTone(_ meter: MonitorMeter) -> Tone { meter.signal == .ok ? .indigo : meter.signal.tone }

    private var tooltip: String {
        let lines = card.meters.map { m -> String in
            let value = m.noLimit ? "no limit" : m.used.map { "\(MonitorRules.pct($0)) used" } ?? "–"
            let reset = m.resetAt.map { " · resets \(Fmt.full($0))" } ?? ""
            return "\(m.label == "used" ? "Used" : m.label): \(value)\(reset)"
        }
        return ([card.name + " · " + card.signal.label] + lines).joined(separator: "\n")
    }
}

/// OK, Near limit or Switch now.
struct SignalChip: View {
    let signal: UsageSignal
    var body: some View { Pill(text: signal.label, tone: signal.tone, uppercase: true) }
}

