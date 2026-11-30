import SwiftUI

// The dark top bar: the app name, Live/Offline with when Fleet last answered, Refresh and Settings.
// No tabs and no account filter: the window is one view.

struct TopBar: View {
    @ObservedObject var model: FleetModel
    var onRefresh: () -> Void = {}
    @Environment(\.widthClass) private var width

    private var narrow: Bool { width == .narrow }

    var body: some View {
        HStack(spacing: narrow ? 10 : 14) {
            Text("Bot Fleet").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.barText)
                .lineLimit(1).fixedSize()
            Spacer(minLength: 8)
            connection
            iconButton("arrow.clockwise", help: "Refresh now (⌘R)") {
                onRefresh()
                Task { await model.refresh() }
            }
            .keyboardShortcut("r", modifiers: .command)
            iconButton("gearshape", help: "Settings (⌘,)") { model.showSettings = true }
                .keyboardShortcut(",", modifiers: .command)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity).frame(height: narrow ? 48 : 52)
        .background(Theme.bar)
        .environment(\.colorScheme, .dark)
    }

    /// "● Live · updated 5:48 PM", or Offline / the problem in amber or red.
    private var connection: some View {
        var label = "Live"
        var tone = Tone.green
        if case .some(.offline) = model.problem {
            label = "Offline"
            tone = .amber
        } else if let other = model.problem {
            label = other.title
            tone = .red
        }
        let updated = model.lastSuccess.map { " · updated \(Fmt.clock($0.timeIntervalSince1970 * 1000))" } ?? ""
        return HStack(spacing: 6) {
            Dot(tone: tone, size: 7)
            Text(label + updated).font(.system(size: 12.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(Theme.barText2).lineLimit(1)
        }
        .fixedSize()
        .help(model.lastSuccess.map { "Fleet last answered \(Fmt.full($0.timeIntervalSince1970 * 1000)) (Hebron)" } ?? "Waiting for the first read")
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.barText2).frame(width: 26, height: 26)
        }
        .buttonStyle(PlainRowButtonStyle()).help(help).accessibilityLabel(help)
    }
}
