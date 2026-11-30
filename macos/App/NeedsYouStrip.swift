import SwiftUI

/// The top of the window: bots on either account waiting on Avi's answer, oldest first, each with
/// its account, one line, how long it has waited and Open chat. One quiet grey line when empty.
struct NeedsYouStrip: View {
    let items: [NeedsYouItem]
    let now: Double
    /// Waiting reports Avi dismissed; shown as a quiet "Show again" link.
    var dismissedCount = 0
    var onDismiss: (NeedsYouItem) -> Void = { _ in }
    var onRestore: () -> Void = {}
    @Environment(\.widthClass) private var width

    var body: some View {
        if items.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle").font(.system(size: 12, weight: .semibold))
                Text("Nothing needs you").font(Theme.F.small).lineLimit(1)
                restoreLink
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.text3)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(heading).font(.system(size: 12, weight: .bold)).tracking(0.5)
                        .foregroundStyle(Theme.fg(.amber)).lineLimit(1)
                    Spacer(minLength: 0)
                    restoreLink
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
                ForEach(Array(items.enumerated()), id: \.element.key) { index, item in
                    if index > 0 { Rectangle().fill(Theme.fill(.amber).opacity(0.25)).frame(height: 1).padding(.horizontal, 16) }
                    NeedsYouRow(item: item, now: now, narrow: width == .narrow) { onDismiss(item) }
                }
            }
            .padding(.bottom, 6)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.tint(.amber).opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Theme.fill(.amber).opacity(0.8), lineWidth: 1.5))
        }
    }

    @ViewBuilder private var restoreLink: some View {
        if dismissedCount > 0 {
            Button(action: onRestore) {
                Text("\(dismissedCount) dismissed · Show again").font(Theme.F.caption).foregroundStyle(Theme.text3)
            }
            .buttonStyle(.plain)
            .help("Bring back the rows you dismissed")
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
    let onDismiss: () -> Void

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
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.text3)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss. It comes back when \(item.name) asks you something new.")
            .accessibilityLabel("Dismiss \(item.name)")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .help(help)
    }

    /// "Wants your review of PR #48 · 12m". Only the step truncates; the age always shows.
    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(item.step.isEmpty ? "Waiting on your answer" : item.step)
                .lineLimit(1).truncationMode(.tail)
            if let since = item.since {
                let age = Fmt.age(since, now: now)
                Text("· \(age == "now" ? "just now" : age)").lineLimit(1).fixedSize()
            }
        }
        .font(Theme.F.body).foregroundStyle(Theme.text2)
    }

    private var help: String {
        let since = item.since.map { "Waiting since \(Fmt.full($0))" } ?? "Waiting on your answer"
        return "\(item.name) · \(item.account.label)\n\(item.step)\n\(since)"
    }
}
