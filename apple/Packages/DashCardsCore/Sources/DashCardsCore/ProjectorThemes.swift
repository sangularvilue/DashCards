// The projector's looks ("themes"): colours as plain RGB, fonts by family, and shape, so the
// palettes can be checked for contrast without SwiftUI. The app maps them to SwiftUI
// (Design/ProjectorTheme.swift). See docs/design-bible.md, "Projector themes".

import Foundation

/// An sRGB colour, 0xRRGGBB.
public struct RGB: Hashable, Sendable, CustomStringConvertible {
    public var hex: UInt32
    public init(_ hex: UInt32) { self.hex = hex & 0xFFFFFF }

    public var red: Double { Double(hex >> 16 & 0xFF) / 255 }
    public var green: Double { Double(hex >> 8 & 0xFF) / 255 }
    public var blue: Double { Double(hex & 0xFF) / 255 }

    /// WCAG 2 relative luminance.
    public var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(red) + 0.7152 * lin(green) + 0.0722 * lin(blue)
    }

    /// WCAG 2 contrast ratio, 1...21.
    public static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let (x, y) = (a.luminance, b.luminance)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    public var description: String { String(format: "#%06X", hex) }
}

/// A font family the projector can use. All ship with macOS and iOS, or with DashCards.
public enum ThemeFontFamily: String, Sendable, Hashable {
    /// Bundled with DashCards: the wordmark's font.
    case spaceGrotesk
    /// SF Pro.
    case system
    /// SF Pro Rounded.
    case rounded
    /// New York, the system serif.
    case serif
    /// Chalkboard SE (macOS and iOS); SF Rounded where it's missing.
    case chalkboard
}

public enum ThemeFontWeight: String, Sendable, Hashable {
    case regular, medium, semibold, bold, heavy, black
}

public struct ThemeFont: Hashable, Sendable {
    public var family: ThemeFontFamily
    public var weight: ThemeFontWeight
    public init(_ family: ThemeFontFamily, _ weight: ThemeFontWeight) {
        self.family = family
        self.weight = weight
    }
}

/// What's drawn behind everything (in code, so nothing to bundle).
public enum ThemeTexture: String, Sendable, Hashable {
    case none
    /// Faint chalk dust and old smudges on a board, darker at the edges.
    case chalk
    /// Warm paper fibres and a soft vignette.
    case paper
    /// A soft glow in one corner (dark rooms: no hard edges to buzz on a TV).
    case glow
    /// Big soft shapes in the corners, like a game show.
    case shapes
}

/// Every colour on the projector. Text colours are checked against the fills they sit on (`contrastChecks`).
public struct ProjectorPalette: Hashable, Sendable {
    /// The page, top to bottom (the same colour twice for a flat page).
    public var background: RGB
    public var backgroundEnd: RGB
    /// Questions, answers, names.
    public var text: RGB
    /// Labels: "Question 2 of 8", "Still to answer", scores on the podium.
    public var muted: RGB
    /// "This one": first place, "+20", NEW, the call-on card's icon.
    public var accent: RGB
    public var onAccent: RGB
    /// The right answer after Reveal (always with a ✓ or a ▲ too, never colour alone).
    public var right: RGB
    public var onRight: RGB
    /// Time's up, the last five seconds, ▼ on the scoreboard.
    public var wrong: RGB
    public var onWrong: RGB
    /// Letter tiles and podium blocks.
    public var tile: RGB
    public var onTile: RGB
    /// One fill per answer (A, B, C, D) when answers are coloured cards; empty when they aren't.
    public var answerFills: [RGB]
    public var onAnswer: RGB
    /// Result bars and their tracks.
    public var bar: RGB
    public var track: RGB
    /// "Still to answer" chips.
    public var chip: RGB
    public var onChip: RGB
    /// The "Explain your thinking" card.
    public var panel: RGB
    public var panelLine: RGB
    /// A heavy outline around answers and tiles (high contrast), or nil.
    public var outline: RGB?
}

public struct ProjectorThemeSpec: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// One line for the picker.
    public var summary: String
    public var palette: ProjectorPalette
    /// The question, big numbers, letters on tiles.
    public var display: ThemeFont
    /// Answers, names, labels.
    public var body: ThemeFont
    /// Corner rounding relative to Classic (1).
    public var cornerScale: Double
    /// Outline width as a fraction of the screen height (0: none).
    public var outlineWidth: Double
    /// Labels, answers and footers relative to Classic (1). The question itself is always as big as fits.
    public var typeScale: Double
    /// Letter spacing of the question, as a fraction of its size (Classic: −0.027).
    public var displayTracking: Double
    public var texture: ThemeTexture
    /// The page is dark (the app keeps dark-mode-only details, like the mark's colours, right).
    public var isDark: Bool { palette.background.luminance < 0.2 }
    /// Answers are coloured cards (one colour per letter) instead of rows beside ink tiles.
    public var answerCards: Bool { !palette.answerFills.isEmpty }

    /// Text and the fills it sits on, with the contrast each needs: 4.5:1 for reading,
    /// 3:1 for big numbers, letters on tiles and shapes (WCAG 2 AA, large text and graphics).
    public var contrastChecks: [(what: String, fg: RGB, bg: RGB, minimum: Double)] {
        let p = palette
        var c = [(what: String, fg: RGB, bg: RGB, minimum: Double)]()
        for (bgName, bg) in [("background", p.background), ("background end", p.backgroundEnd)] {
            c.append(("text on \(bgName)", p.text, bg, 4.5))
            c.append(("muted on \(bgName)", p.muted, bg, 4.5))
            c.append(("accent on \(bgName)", p.accent, bg, 3))
            c.append(("right on \(bgName)", p.right, bg, 3))
            c.append(("wrong on \(bgName)", p.wrong, bg, 3))
            c.append(("tile on \(bgName)", p.tile, bg, 3))
            c.append(("bar on \(bgName)", p.bar, bg, 3))
            for (i, f) in p.answerFills.enumerated() { c.append(("answer \(i) on \(bgName)", f, bg, 3)) }
        }
        c.append(("on accent", p.onAccent, p.accent, 4.5))
        c.append(("on right", p.onRight, p.right, 3))
        c.append(("on wrong", p.onWrong, p.wrong, 3))
        c.append(("on tile", p.onTile, p.tile, 4.5))
        c.append(("on chip", p.onChip, p.chip, 4.5))
        c.append(("text on panel", p.text, p.panel, 4.5))
        c.append(("muted on panel", p.muted, p.panel, 4.5))
        c.append(("bar on track", p.bar, p.track, 3))
        for (i, f) in p.answerFills.enumerated() { c.append(("on answer \(i)", p.onAnswer, f, 4.5)) }
        return c
    }
}

extension ProjectorThemeSpec {
    public static let defaultId = "classic"

    /// Every theme, in the order the pickers show them.
    public static let all: [ProjectorThemeSpec] = [classic, chalkboard, night, paper, bold, highContrast]

    /// The theme with this id; Classic for nil or an id this version doesn't know (a newer device's theme).
    public static func named(_ id: String?) -> ProjectorThemeSpec {
        all.first { $0.id == id } ?? classic
    }

    /// DashCards as it has always looked: white, ink and one teal.
    public static let classic = ProjectorThemeSpec(
        id: "classic", name: "Classic", summary: "White, ink and teal: the DashCards look",
        palette: ProjectorPalette(
            background: RGB(0xFFFFFF), backgroundEnd: RGB(0xFFFFFF), text: RGB(0x141414), muted: RGB(0x4F5A5B),
            accent: RGB(0x0E7C7B), onAccent: RGB(0xFFFFFF), right: RGB(0x1F8F5A), onRight: RGB(0xFFFFFF),
            wrong: RGB(0xC86A2E), onWrong: RGB(0xFFFFFF), tile: RGB(0x141414), onTile: RGB(0xFFFFFF),
            answerFills: [], onAnswer: RGB(0xFFFFFF), bar: RGB(0x141414), track: RGB(0xE6E8E8),
            chip: RGB(0x141414), onChip: RGB(0xFFFFFF), panel: RGB(0xFFFFFF), panelLine: RGB(0x9CCACA), outline: nil),
        display: ThemeFont(.spaceGrotesk, .bold), body: ThemeFont(.system, .medium),
        cornerScale: 1, outlineWidth: 0, typeScale: 1, displayTracking: -0.027, texture: .none)

    /// A green board and chalk: warm, hand-drawn, easy on a dim room.
    public static let chalkboard = ProjectorThemeSpec(
        id: "chalkboard", name: "Chalkboard", summary: "Chalk on a green board, with a hand-drawn letter",
        palette: ProjectorPalette(
            background: RGB(0x2B4636), backgroundEnd: RGB(0x1F3529), text: RGB(0xF5F2E9), muted: RGB(0xC3CEC4),
            accent: RGB(0xF2D16B), onAccent: RGB(0x1F3529), right: RGB(0x9BE0A4), onRight: RGB(0x17291F),
            wrong: RGB(0xF4A877), onWrong: RGB(0x17291F), tile: RGB(0xF5F2E9), onTile: RGB(0x1F3529),
            answerFills: [], onAnswer: RGB(0xF5F2E9), bar: RGB(0xF5F2E9), track: RGB(0x466152),
            chip: RGB(0x41604E), onChip: RGB(0xF5F2E9), panel: RGB(0x23392C), panelLine: RGB(0xF2D16B), outline: nil),
        display: ThemeFont(.chalkboard, .bold), body: ThemeFont(.chalkboard, .regular),
        cornerScale: 1.25, outlineWidth: 0, typeScale: 1, displayTracking: -0.01, texture: .chalk)

    /// Near-black with bright text and teal and amber: for TVs and dark rooms.
    public static let night = ProjectorThemeSpec(
        id: "night", name: "Night", summary: "Bright on near-black, for TVs and dim rooms",
        palette: ProjectorPalette(
            background: RGB(0x0D1114), backgroundEnd: RGB(0x141B20), text: RGB(0xF3F5F6), muted: RGB(0xA7B3B8),
            accent: RGB(0x2FD3C4), onAccent: RGB(0x0D1114), right: RGB(0x4ADE80), onRight: RGB(0x0D1114),
            wrong: RGB(0xFFB347), onWrong: RGB(0x0D1114), tile: RGB(0xE9EEF0), onTile: RGB(0x0D1114),
            answerFills: [], onAnswer: RGB(0xF3F5F6), bar: RGB(0x2FD3C4), track: RGB(0x263238),
            chip: RGB(0x263238), onChip: RGB(0xF3F5F6), panel: RGB(0x161E23), panelLine: RGB(0x2FD3C4), outline: nil),
        display: ThemeFont(.spaceGrotesk, .bold), body: ThemeFont(.system, .medium),
        cornerScale: 1, outlineWidth: 0, typeScale: 1, displayTracking: -0.027, texture: .glow)

    /// Warm cream paper, a serif and ink: bookish.
    public static let paper = ProjectorThemeSpec(
        id: "paper", name: "Paper", summary: "Ink on warm cream, set in a book serif",
        palette: ProjectorPalette(
            background: RGB(0xF6EFDF), backgroundEnd: RGB(0xEFE5CF), text: RGB(0x2A211A), muted: RGB(0x5F5245),
            accent: RGB(0x8E2A1C), onAccent: RGB(0xFFF8EC), right: RGB(0x2D6A3E), onRight: RGB(0xFFF8EC),
            wrong: RGB(0xA9480F), onWrong: RGB(0xFFF8EC), tile: RGB(0x2A211A), onTile: RGB(0xF6EFDF),
            answerFills: [], onAnswer: RGB(0xF6EFDF), bar: RGB(0x2A211A), track: RGB(0xE2D6BC),
            chip: RGB(0x2A211A), onChip: RGB(0xF6EFDF), panel: RGB(0xFBF6EA), panelLine: RGB(0xC9B48E), outline: nil),
        display: ThemeFont(.serif, .bold), body: ThemeFont(.serif, .regular),
        cornerScale: 0.45, outlineWidth: 0, typeScale: 1, displayTracking: -0.012, texture: .paper)

    /// A colour for every answer and chunky type: game-like, still readable.
    public static let bold = ProjectorThemeSpec(
        id: "bold", name: "Bold", summary: "A colour for every answer, chunky and game-like",
        palette: ProjectorPalette(
            background: RGB(0xF5F3FF), backgroundEnd: RGB(0xE6E0FF), text: RGB(0x1A1238), muted: RGB(0x4A4270),
            accent: RGB(0x5B2DE0), onAccent: RGB(0xFFFFFF), right: RGB(0x1B7F45), onRight: RGB(0xFFFFFF),
            wrong: RGB(0xC2410C), onWrong: RGB(0xFFFFFF), tile: RGB(0x1A1238), onTile: RGB(0xFFFFFF),
            answerFills: [RGB(0xD62C4A), RGB(0x1F5FD1), RGB(0xA36600), RGB(0x23843A)], onAnswer: RGB(0xFFFFFF),
            bar: RGB(0x1A1238), track: RGB(0xDCD5F5),
            chip: RGB(0x1A1238), onChip: RGB(0xFFFFFF), panel: RGB(0xFFFFFF), panelLine: RGB(0x5B2DE0), outline: nil),
        display: ThemeFont(.spaceGrotesk, .bold), body: ThemeFont(.rounded, .bold),
        cornerScale: 1.5, outlineWidth: 0, typeScale: 1.05, displayTracking: -0.03, texture: .shapes)

    /// Pure black on white, heavy type, thick outlines and bigger labels.
    public static let highContrast = ProjectorThemeSpec(
        id: "high-contrast", name: "High contrast", summary: "Black on white, heavy type and thick outlines",
        palette: ProjectorPalette(
            background: RGB(0xFFFFFF), backgroundEnd: RGB(0xFFFFFF), text: RGB(0x000000), muted: RGB(0x2B2B2B),
            accent: RGB(0x004F4E), onAccent: RGB(0xFFFFFF), right: RGB(0x006B30), onRight: RGB(0xFFFFFF),
            wrong: RGB(0x9E3300), onWrong: RGB(0xFFFFFF), tile: RGB(0x000000), onTile: RGB(0xFFFFFF),
            answerFills: [], onAnswer: RGB(0xFFFFFF), bar: RGB(0x000000), track: RGB(0xD0D0D0),
            chip: RGB(0x000000), onChip: RGB(0xFFFFFF), panel: RGB(0xFFFFFF), panelLine: RGB(0x000000), outline: RGB(0x000000)),
        display: ThemeFont(.system, .heavy), body: ThemeFont(.system, .bold),
        cornerScale: 0.6, outlineWidth: 0.004, typeScale: 1.2, displayTracking: -0.015, texture: .none)
}
