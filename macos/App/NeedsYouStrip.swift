import SwiftUI

/// The top of the window: bots on either account waiting on Avi's answer, oldest first, each with
/// its account, one line, how long it has waited and Open chat. One quiet grey line when empty.
struct NeedsYouStrip: View {
    let items: [NeedsYouItem]
    let now: Double
    @Environment(\.widthClass) private var width

    var body: some View {
        if items.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle").font(.system(size: 12, weight: .semibold))
                Text("Nothing needs you").font(Theme.F.small)
                if width != .narrow {
                    Text("· no bot on Avi's Work or Admin is waiting on your answer").font(Theme.F.small).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.text3)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(heading).font(.system(size: 12, weight: .bold)).tracking(0.5)
                    .foregroundStyle(Theme.fg(.amber)).lineLimit(1)
                    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
                ForEach(Array(items.enumerated()), id: \.element.key) { index, item in
                    if index > 0 { Rectangle().fill(Theme.fill(.amber).opacity(0.25)).frame(height: 1).padding(.horizontal, 16) }
                    NeedsYouRow(item: item, now: now, narrow: width == .narrow)
                }
            }
            .padding(.bottom, 6)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.tint(.amber).opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Theme.fill(.amber).opacity(0.8), lineWidth: 1.5))
        }
    }

    private var heading: String {
        let bots = items.count == 1 ? "1 BOT NEEDS YOU" : "\(items.count) BOTS NEED YOU"
        let accounts = Set(items.map(\.account))
        let scope = accounts.count == 1 ? (accounts.first?.label.uppercased() ?? "") : "BOTH ACCOUNTS"
        return "\(bots) · \(scope)"
    }
}

private struct NeedsYouRow: View {
    let item: NeedsYouItem
    let now: Double
    let narrow: Bool

    var body: some View {
        HStack(alignment: narrow ? .top : .center, spacing: 10) {
            AccountTag(account: item.account)
            if narrow {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(Theme.F.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                    line
                }
                .layoutPriority(1)
            } else {
                Text(item.name).font(Theme.F.bodyBold).foregroundStyle(Theme.text).lineLimit(1).fixedSize()
                line.layoutPriority(-1)
            }
            Spacer(minLength: 6)
            OpenChatButton(botId: item.id, name: item.name, account: item.account, compact: true)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .help(help)
    }

    /// "Wants your review of PR #48 · 12m".
    private var line: some View {
        let age = item.since.map { Fmt.age($0, now: now) }
        let parts = [item.step.isEmpty ? "Waiting on your answer" : item.step, age.map { $0 == "now" ? "just now" : $0 }]
        return Text(parts.compactMap { $0 }.joined(separator: " · "))
            .font(Theme.F.body).foregroundStyle(Theme.text2).lineLimit(1).truncationMode(.tail)
    }

    private var help: String {
        let since = item.since.map { "Waiting since \(Fmt.full($0))" } ?? "Waiting on your answer"
        return "\(item.name) · \(item.account.label)\n\(item.step)\n\(since)"
    }
}
