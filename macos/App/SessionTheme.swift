import SwiftUI

// Session Monitor 3.3 (build 20) design tokens for the Sessions section, ported from
// claude-sessions-widget Shared/Theme.swift. `T` is `ST` here (Fleet has `Theme`); surfaces, lines
// and text come from Fleet's Theme so the section sits in this window, the status colours stay b20's.

enum ST {
    static let bg = Theme.bg
    static let surface = Theme.surface
    static let surface2 = Theme.surface2
    static let line = Theme.line
    static let text = Theme.text
    static let text2 = Theme.text2
    static let text3 = Theme.text3
    static let accent = Color(light: 0x2f6fd6, dark: 0x7aa7ff)
    static let accentTint = Color(light: 0xe9f0fd, dark: 0x1b2a45)
    static let green = Color(light: 0x1b7f45, dark: 0x4cc77f)
    static let greenTint = Color(light: 0xe5f4eb, dark: 0x173324)
    static let amber = Color(light: 0x975c00, dark: 0xf0b24a)
    static let amberTint = Color(light: 0xfdf3dc, dark: 0x372c15)
    static let red = Color(light: 0xbf3043, dark: 0xff7d8c)
    static let redTint = Color(light: 0xfbe9eb, dark: 0x3b1d23)
    // Fills that read on light and dark.
    static let greenFill = Color(hex: 0x22995a)
    static let amberFill = Color(hex: 0xd59a1a)
    static let redFill = Color(hex: 0xd0425a)
    static let neutral = Color(hex: 0x8a9097)
    static let accentFill = Color(hex: 0x4a82e6)
    // Review stack (3.3): violet = in review, never counted as a running session.
    static let violet = Color(light: 0x6b3fd4, dark: 0xb9a2ff)
    static let violetTint = Color(light: 0xefe9ff, dark: 0x2a2145)
    static let violetFill = Color(hex: 0x7c4dff)

    static func tone(_ t: Tone) -> Color {
        switch t {
        case .green: return green
        case .amber: return amber
        case .red: return red
        case .violet: return violet
        case .gray: return text2
        default: return Theme.fg(t)
        }
    }

    static func toneFill(_ t: Tone) -> Color {
        switch t {
        case .green: return greenFill
        case .amber: return amberFill
        case .red: return redFill
        case .violet: return violetFill
        case .gray: return neutral
        default: return Theme.fill(t)
        }
    }

    static func toneTint(_ t: Tone) -> Color {
        switch t {
        case .green: return greenTint
        case .amber: return amberTint
        case .red: return redTint
        case .violet: return violetTint
        case .gray: return surface2
        default: return Theme.tint(t)
        }
    }

    /// Usage thresholds: < 70 % accent, 70–89 % amber, ≥ 90 % red.
    static func level(_ x: Double?) -> Int { let p = (x ?? 0) * 100; return p >= 90 ? 2 : p >= 70 ? 1 : 0 }
    static func meter(_ x: Double?) -> Color { [accentFill, amberFill, redFill][level(x)] }

    enum F {
        static let display = Font.system(size: 20, weight: .semibold)
        static let title = Font.system(size: 15, weight: .semibold)
        static let rowTitle = Font.system(size: 14, weight: .semibold)
        static let rowSub = Font.system(size: 13)
        static let body = Font.system(size: 13.5)
        static let small = Font.system(size: 12.5)
        static let smallBold = Font.system(size: 12.5, weight: .semibold)
        static let caption = Font.system(size: 11.5)
        static let label = Font.system(size: 11, weight: .semibold)
        static let mono = Font.system(size: 12, design: .monospaced)
    }

    static let radius: CGFloat = 10
}

/// Thin progress meter (the "step 3/5" bar on a session row).
struct Meter: View {
    let value: Double?
    var color: Color? = nil
    var height: CGFloat = 3
    var indeterminate = false

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(ST.line)
                if indeterminate {
                    HStack(spacing: 3) {
                        ForEach(0..<8, id: \.self) { _ in Capsule().fill(ST.neutral.opacity(0.45)) }
                    }
                    .padding(.horizontal, 1)
                } else {
                    Capsule().fill(color ?? ST.meter(value)).frame(width: g.size.width * CGFloat(min(max(value ?? 0, 0), 1)))
                }
            }
        }
        .frame(height: height)
    }
}

/// b20's card: a white rounded rectangle with a hairline and a faint shadow.
struct SessionCardBG: ViewModifier {
    var stroke: Color = ST.line
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: ST.radius, style: .continuous).fill(ST.surface).shadow(color: .black.opacity(0.04), radius: 1, y: 1))
            .overlay(RoundedRectangle(cornerRadius: ST.radius, style: .continuous).stroke(stroke))
    }
}

extension View {
    func sessionCard(stroke: Color = ST.line) -> some View { modifier(SessionCardBG(stroke: stroke)) }
}
