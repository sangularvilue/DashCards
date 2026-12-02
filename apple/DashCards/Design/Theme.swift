import CoreText
import SwiftUI

/// The DashCards design tokens. See docs/design-bible.md. Views use these,
/// never raw colors or sizes.
enum Theme {
    // MARK: Color

    static let ink = Color(hex: 0x141414)
    static let inkMuted = Color(hex: 0x8E8B84)
    static let inkLine = Color(hex: 0xC9C7C1)

    static let accent = Color(hex: 0x0E7C7B)
    static let accentText = Color(light: 0x0E6B6A, dark: 0x5FC4C2)
    static let accentSoft = Color(light: 0xE9F3F3, dark: 0x16302F)
    static let accentLine = Color(light: 0x9CCACA, dark: 0x2E6362)

    static let text = Color(light: 0x1B1F1F, dark: 0xECEFEF)
    static let textMuted = Color(light: 0x4F5A5B, dark: 0xB4BDBE)
    static let textFaint = Color(light: 0x5B6566, dark: 0x9CA6A7)

    static let window = Color(light: 0xFFFFFF, dark: 0x1C1E1F)
    static let canvas = Color(light: 0xF6F7F7, dark: 0x151718)
    static let sidebar = Color(light: 0xEEF1F1, dark: 0x232627)
    static let line = Color(light: 0xE3E7E7, dark: 0x34393A)
    static let lineStrong = Color(light: 0xCBD2D2, dark: 0x4A5152)

    static let right = Color(hex: 0x1F8F5A)
    static let wrong = Color(hex: 0xC86A2E)

    // MARK: Type

    /// Space Grotesk: the wordmark, letter tiles, big numbers and the projector question only.
    static func display(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        Fonts.registerOnce
        return .custom("Space Grotesk", fixedSize: size).weight(weight)
    }

    static let sectionLabel = Font.system(size: 11, weight: .semibold)

    // MARK: Shape

    enum Radius {
        static let row: CGFloat = 6
        static let tile: CGFloat = 9
        static let button: CGFloat = 10
        static let card: CGFloat = 12
        static let answered: CGFloat = 18
    }
}

private enum Fonts {
    /// Registers the bundled fonts the first time a display font is asked for: Space Grotesk, and
    /// OpenDyslexic for students whose copies print in it (TestPDF registers the same set).
    static let registerOnce: Void = TestPDF.registerFonts
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// A color with separate light and dark appearance values.
    init(light: UInt32, dark: UInt32) {
        #if os(macOS)
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(Color(hex: isDark ? dark : light))
        })
        #else
        self.init(uiColor: UIColor { traits in UIColor(Color(hex: traits.userInterfaceStyle == .dark ? dark : light)) })
        #endif
    }
}

// MARK: - Components

/// The DashCards mark: a black rounded card with four white bars (not a readable code).
struct DashCardsMark: View {
    var size: CGFloat = 24
    /// White card with ink bars, for dark backgrounds.
    var inverted = false

    var body: some View {
        let u = size / 70
        let card = inverted ? Color.white : Theme.ink
        let bars = inverted ? Theme.ink : Color.white
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14 * u, style: .continuous).fill(card)
            ForEach(Self.bars.indices, id: \.self) { i in
                let b = Self.bars[i]
                RoundedRectangle(cornerRadius: 6 * u, style: .continuous).fill(bars)
                    .frame(width: b.width * u, height: b.height * u)
                    .offset(x: b.minX * u, y: b.minY * u)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    static let bars: [CGRect] = [
        CGRect(x: 12, y: 12, width: 28, height: 12),
        CGRect(x: 46, y: 12, width: 12, height: 30),
        CGRect(x: 12, y: 34, width: 12, height: 12),
        CGRect(x: 28, y: 46, width: 30, height: 12),
    ]
}

struct Wordmark: View {
    var size: CGFloat = 18
    /// On dark, the mark is a white card with ink bars (design bible §2).
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        HStack(spacing: size * 0.45) {
            DashCardsMark(size: size * 1.4, inverted: colorScheme == .dark)
            Text("DashCards").font(Theme.display(size)).tracking(-0.02 * size).foregroundStyle(Theme.text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("DashCards")
    }
}

/// Which card edge goes up for an option: an ink tile with the letter.
struct LetterTile: View {
    let letter: String
    var size: CGFloat = 30
    var fill: Color = Theme.ink

    var body: some View {
        Text(letter)
            .font(Theme.display(size * 0.55))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(fill))
    }
}

/// A student's card number, drawn like a little card.
struct CardChip: View {
    let number: Int
    var body: some View {
        Text("\(number)")
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(minWidth: 24, minHeight: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.ink))
            .accessibilityLabel("card \(number)")
    }
}

/// Small uppercase label above a section ("NEXT UP").
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(Theme.sectionLabel).tracking(0.44).foregroundStyle(Theme.textFaint)
    }
}

/// Teal fill, white text: the one main action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    var large = false
    /// Sized to its label, for a toolbar row, instead of filling the width.
    var compact = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: large ? 17 : compact ? 13 : 15, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(.white)
            .frame(maxWidth: compact ? nil : .infinity)
            .padding(.vertical, large ? 14 : compact ? 7 : 12)
            .padding(.horizontal, compact ? 14 : 16)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .fill(Theme.accent.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)))
            .contentShape(Rectangle())
    }
}

/// White fill, quiet border.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.window.opacity(configuration.isPressed ? 0.7 : 1)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.lineStrong))
            .contentShape(Rectangle())
    }
}

/// A white card with a hairline border.
struct Panel<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.window))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.line))
    }
}

/// Wraps its children onto as many rows as needed.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        rows(for: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (i, p) in rows(for: bounds.width, subviews: subviews).points.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }

    private func rows(for width: CGFloat, subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points = [CGPoint]()
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowH = max(rowH, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (points, CGSize(width: maxX, height: y + rowH))
    }
}
