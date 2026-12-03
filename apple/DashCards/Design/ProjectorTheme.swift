import CoreText
import SwiftUI
import DashCardsCore

/// A projector theme (DashCardsCore's `ProjectorThemeSpec`) as SwiftUI colours and fonts.
/// ProjectorView puts it in the environment for every projector screen; the lesson stage uses
/// the same one, so what the teacher edits is what the class sees.
struct ProjectorTheme: Equatable {
    let spec: ProjectorThemeSpec

    init(_ spec: ProjectorThemeSpec) { self.spec = spec }
    init(id: String?) { self.init(ProjectorThemeSpec.named(id)) }

    static let classic = ProjectorTheme(.classic)

    var id: String { spec.id }
    private var p: ProjectorPalette { spec.palette }

    var background: Color { Color(p.background) }
    var backgroundEnd: Color { Color(p.backgroundEnd) }
    var text: Color { Color(p.text) }
    var muted: Color { Color(p.muted) }
    var accent: Color { Color(p.accent) }
    var onAccent: Color { Color(p.onAccent) }
    var right: Color { Color(p.right) }
    var onRight: Color { Color(p.onRight) }
    var wrong: Color { Color(p.wrong) }
    var onWrong: Color { Color(p.onWrong) }
    var tile: Color { Color(p.tile) }
    var onTile: Color { Color(p.onTile) }
    var onAnswer: Color { Color(p.onAnswer) }
    var bar: Color { Color(p.bar) }
    var track: Color { Color(p.track) }
    var chip: Color { Color(p.chip) }
    var onChip: Color { Color(p.onChip) }
    var panel: Color { Color(p.panel) }
    var panelLine: Color { Color(p.panelLine) }
    var outline: Color? { p.outline.map { Color($0) } }
    var isDark: Bool { spec.isDark }
    var answerCards: Bool { spec.answerCards }
    /// Around a slide that doesn't fill the screen.
    var letterbox: Color {
        switch spec.id {
        case "chalkboard": Color(hex: 0x15241B)
        case "paper": Color(hex: 0x2A211A)
        case "bold": Color(hex: 0x1A1238)
        default: .black
        }
    }

    /// Answer `i`'s card colour (Bold), or nil when answers aren't coloured cards.
    func answerFill(_ i: Int) -> Color? {
        p.answerFills.isEmpty ? nil : Color(p.answerFills[i % p.answerFills.count])
    }

    /// Labels and answers grow by this much (High contrast is bigger).
    var scale: CGFloat { CGFloat(spec.typeScale) }
    func radius(_ r: CGFloat) -> CGFloat { r * CGFloat(spec.cornerScale) }
    /// The outline drawn around answers and tiles, at screen height `h` (0: none).
    func outlineWidth(_ h: CGFloat) -> CGFloat { p.outline == nil ? 0 : max(1.5, h * CGFloat(spec.outlineWidth)) }
    func tracking(_ size: CGFloat) -> CGFloat { size * CGFloat(spec.displayTracking) }

    // MARK: Type

    /// The question, big numbers and letters on tiles.
    func display(_ size: CGFloat) -> Font { Self.font(spec.display, size: size, atLeast: nil) }

    /// Answers, names and labels: the theme's text face, at least as heavy as `weight`.
    func body(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        Self.font(spec.body, size: size * scale, atLeast: weight)
    }

    private static func font(_ f: ThemeFont, size: CGFloat, atLeast: Font.Weight?) -> Font {
        let w = heavier(f.weight, atLeast)
        switch f.family {
        case .spaceGrotesk: return Theme.display(size, weight: w)
        case .system: return .system(size: size, weight: w)
        case .rounded: return .system(size: size, weight: w, design: .rounded)
        case .serif: return .system(size: size, weight: w, design: .serif)
        case .chalkboard:
            guard hasChalkboard else { return .system(size: size, weight: w, design: .rounded) }
            // Chalkboard SE comes in Light, Regular and Bold.
            return .custom(rank(w) >= rank(.semibold) ? "ChalkboardSE-Bold" : "ChalkboardSE-Regular", fixedSize: size)
        }
    }

    /// Question text with **bold** and *italic* in the theme's display face.
    func richDisplay(_ s: String, size: CGFloat) -> Text {
        Self.rich(s, font: spec.display, size: size, atLeast: nil)
    }

    /// Answer text with **bold** and *italic* in the theme's text face.
    func richBody(_ s: String, size: CGFloat, weight: Font.Weight = .regular) -> Text {
        Self.rich(s, font: spec.body, size: size * scale, atLeast: weight)
    }

    /// Each run gets its own font, so emphasis shows even in faces without heavier weights or an
    /// italic: Space Grotesk stops at Bold and Chalkboard at Bold, so there the plain words step
    /// down a little instead, and italics come from the system face at the same weight.
    private static func rich(_ raw: String, font f: ThemeFont, size: CGFloat, atLeast: Font.Weight?) -> Text {
        let s = RichText.curlyQuotes(raw)
        guard RichText.mayHaveMarkup(s) else { return Text(verbatim: s).font(font(f, size: size, atLeast: atLeast)) }
        let runs = RichText.runs(s)
        let w = heavier(f.weight, atLeast)
        // Bold words go three steps heavier; near the face's heaviest weight, the plain words step down instead.
        let weights: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
        let top = rank(f.family == .spaceGrotesk || f.family == .chalkboard ? .bold : .black)
        var plainW = w, boldW = weights[min(top, rank(w) + 3)]
        if rank(w) + 3 > top {
            boldW = weights[top]
            plainW = weights[max(rank(.regular), min(rank(w), top - 3))]
            if f.family == .chalkboard { plainW = .regular }
        }
        func piece(_ r: RichText.Run) -> Text {
            let weight = r.bold ? boldW : (runs.contains { $0.bold } ? plainW : w)
            let t = Text(verbatim: r.text)
            if r.italic {
                switch f.family {
                case .rounded: return t.font(.system(size: size, weight: weight, design: .rounded).italic())
                case .serif: return t.font(.system(size: size, weight: weight, design: .serif).italic())
                default: return t.font(.system(size: size, weight: weight).italic())
                }
            }
            return t.font(font(ThemeFont(f.family, .regular), size: size, atLeast: weight))
        }
        var out = Text(verbatim: "")
        for r in runs { out = Text("\(out)\(piece(r))") }
        return out
    }

    private static func rank(_ w: Font.Weight) -> Int {
        [Font.Weight.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black].firstIndex(of: w) ?? 3
    }

    private static func heavier(_ t: ThemeFontWeight, _ w: Font.Weight?) -> Font.Weight {
        let base: Font.Weight = switch t {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        case .black: .black
        }
        guard let w else { return base }
        return rank(w) > rank(base) ? w : base
    }

    /// Chalkboard SE ships with macOS and iOS; anything else falls back to SF Rounded.
    static let hasChalkboard: Bool = {
        let f = CTFontCreateWithName("ChalkboardSE-Regular" as CFString, 12, nil)
        return (CTFontCopyPostScriptName(f) as String) == "ChalkboardSE-Regular"
    }()
}

extension Color {
    init(_ rgb: RGB) { self.init(hex: rgb.hex) }
}

extension EnvironmentValues {
    /// The look of the projector screens (and the lesson stage that copies them).
    @Entry var projectorTheme = ProjectorTheme.classic
}

// MARK: - Background

/// The theme's page: its colour or gradient and its texture, drawn in code.
struct ProjectorBackground: View, Equatable {
    let theme: ProjectorTheme

    var body: some View {
        let s = theme.spec
        ZStack {
            LinearGradient(colors: [theme.background, theme.backgroundEnd], startPoint: .top, endPoint: .bottom)
            if s.texture != .none {
                Canvas(opaque: false, rendersAsynchronously: false) { ctx, size in
                    Self.draw(s.texture, theme: theme, in: &ctx, size: size)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// The same speckles every time (a fixed seed), so nothing shimmers when the screen redraws.
    private struct Seeded {
        var state: UInt64
        mutating func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat(state >> 33) / CGFloat(UInt32.max >> 1)
        }
    }

    private static func draw(_ texture: ThemeTexture, theme: ProjectorTheme, in ctx: inout GraphicsContext, size: CGSize) {
        var r = Seeded(state: 0xDA5C)
        let w = size.width, h = size.height, u = max(1, h / 1080)
        switch texture {
        case .none:
            break
        case .chalk:
            // Old smudges where the board was wiped, then fine dust, then darker edges.
            var smudge = ctx
            smudge.addFilter(.blur(radius: 60 * u))
            for _ in 0..<7 {
                let cx = r.next() * w, cy = r.next() * h, rw = (0.18 + r.next() * 0.3) * w, rh = (0.06 + r.next() * 0.12) * h
                smudge.fill(Path(ellipseIn: CGRect(x: cx - rw / 2, y: cy - rh / 2, width: rw, height: rh)),
                            with: .color(.white.opacity(0.035 + r.next() * 0.03)))
            }
            // A couple of long eraser sweeps.
            var sweep = ctx
            sweep.addFilter(.blur(radius: 22 * u))
            for _ in 0..<3 {
                var path = Path()
                let y0 = r.next() * h
                path.move(to: CGPoint(x: -0.05 * w, y: y0))
                path.addCurve(to: CGPoint(x: 1.05 * w, y: y0 + (r.next() - 0.5) * 0.3 * h),
                              control1: CGPoint(x: 0.3 * w, y: y0 - 0.12 * h), control2: CGPoint(x: 0.7 * w, y: y0 + 0.12 * h))
                sweep.stroke(path, with: .color(.white.opacity(0.03)), lineWidth: (40 + r.next() * 50) * u)
            }
            let count = Int(min(2600, w * h / 900))
            for _ in 0..<count {
                let d = (0.6 + r.next() * 1.8) * u
                ctx.fill(Path(ellipseIn: CGRect(x: r.next() * w, y: r.next() * h, width: d, height: d)),
                         with: .color(.white.opacity(0.03 + r.next() * 0.07)))
            }
            vignette(&ctx, size: size, strength: 0.32)
        case .paper:
            // Fibres: short, faint, mostly horizontal strokes, then a soft vignette.
            let count = Int(min(1800, w * h / 1400))
            for _ in 0..<count {
                let x = r.next() * w, y = r.next() * h, len = (4 + r.next() * 14) * u, a = (r.next() - 0.5) * 0.9
                var path = Path()
                path.move(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x + cos(a) * len, y: y + sin(a) * len))
                ctx.stroke(path, with: .color(Color(hex: 0x7A5A2E).opacity(0.035 + r.next() * 0.05)), lineWidth: 0.8 * u)
            }
            vignette(&ctx, size: size, strength: 0.08, color: Color(hex: 0x7A5A2E))
        case .glow:
            let c = CGPoint(x: w * 0.92, y: -h * 0.1)
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .radialGradient(Gradient(colors: [theme.accent.opacity(0.16), theme.accent.opacity(0)]),
                                           center: c, startRadius: 0, endRadius: h * 0.95))
            let c2 = CGPoint(x: w * 0.02, y: h * 1.1)
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .radialGradient(Gradient(colors: [theme.wrong.opacity(0.07), theme.wrong.opacity(0)]),
                                           center: c2, startRadius: 0, endRadius: h * 0.8))
        case .shapes:
            // Big soft shapes in the corners, in the answer colours, kept faint behind the text.
            let fills = theme.spec.palette.answerFills.map { Color($0) }
            let shapes: [(CGRect, CGFloat)] = [
                (CGRect(x: w - h * 0.34, y: -h * 0.16, width: h * 0.5, height: h * 0.5), 0.5),
                (CGRect(x: -h * 0.2, y: h * 0.78, width: h * 0.42, height: h * 0.42), 0.22),
                (CGRect(x: w - h * 0.12, y: h * 0.62, width: h * 0.22, height: h * 0.22), 0.5),
            ]
            for (i, (rect, corner)) in shapes.enumerated() {
                let c = fills.isEmpty ? theme.accent : fills[i % fills.count]
                ctx.fill(Path(roundedRect: rect, cornerRadius: rect.width * corner, style: .continuous), with: .color(c.opacity(0.08)))
            }
        }
    }

    private static func vignette(_ ctx: inout GraphicsContext, size: CGSize, strength: Double, color: Color = .black) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        ctx.fill(Path(CGRect(origin: .zero, size: size)),
                 with: .radialGradient(Gradient(colors: [color.opacity(0), color.opacity(strength)]),
                                       center: c, startRadius: size.height * 0.45, endRadius: hypot(size.width, size.height) * 0.62))
    }
}

// MARK: - Pieces

/// A letter tile in the theme: its fill, its letter colour and font, its corners and outline.
struct ThemedLetterTile: View {
    let letter: String
    var size: CGFloat
    var fill: Color? = nil
    var letterColor: Color? = nil
    @Environment(\.projectorTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(size / 2, theme.radius(size * 0.26)), style: .continuous)
        Text(letter)
            .font(theme.display(size * 0.55))
            .foregroundStyle(letterColor ?? theme.onTile)
            .frame(width: size, height: size)
            .background(shape.fill(fill ?? theme.tile))
            .overlay {
                if let o = theme.outline {
                    shape.strokeBorder(o, lineWidth: max(1.5, size * 0.04))
                }
            }
    }
}

/// A small picture of a theme for pickers: its page, a question line and four answer tiles.
struct ProjectorThemeSwatch: View {
    let theme: ProjectorTheme
    var width: CGFloat = 120
    var selected = false

    var body: some View {
        let h = width * 9 / 16
        ZStack(alignment: .topLeading) {
            ProjectorBackground(theme: theme)
            VStack(alignment: .leading, spacing: h * 0.08) {
                Text("Aa").font(theme.display(h * 0.26)).foregroundStyle(theme.text).lineLimit(1)
                HStack(spacing: h * 0.06) {
                    ForEach(0..<4, id: \.self) { i in
                        let card = theme.answerFill(i)
                        RoundedRectangle(cornerRadius: theme.radius(h * 0.04), style: .continuous)
                            .fill(card ?? (i == 0 ? theme.right : theme.tile))
                            .frame(width: h * 0.17, height: h * 0.17)
                            .overlay {
                                if let o = theme.outline { RoundedRectangle(cornerRadius: theme.radius(h * 0.04), style: .continuous).strokeBorder(o, lineWidth: 1) }
                            }
                    }
                }
                Capsule().fill(theme.track).frame(height: h * 0.05)
                    .overlay(alignment: .leading) { Capsule().fill(theme.bar).frame(width: width * 0.45, height: h * 0.05) }
            }
            .padding(h * 0.12)
        }
        .frame(width: width, height: h)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 2.5 : 1))
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
        .accessibilityHidden(true)
    }
}

/// Choose a theme: a grid of swatches with names. `allowDefault` adds "Default (…)", which stores nil.
struct ProjectorThemePicker: View {
    @Binding var themeId: String?
    /// The theme "Default" stands for, shown in its label; nil hides the Default choice.
    var defaultId: String?
    var swatchWidth: CGFloat = 112

    var body: some View {
        let choices: [(id: String?, spec: ProjectorThemeSpec, label: String)] =
            (defaultId.map { [(nil, ProjectorThemeSpec.named($0), "Default · \(ProjectorThemeSpec.named($0).name)")] } ?? [])
            + ProjectorThemeSpec.all.map { ($0.id, $0, $0.name) }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: swatchWidth, maximum: swatchWidth + 30), spacing: 12, alignment: .top)],
                  alignment: .leading, spacing: 12) {
            ForEach(choices, id: \.label) { c in
                let selected = themeId == c.id
                Button { themeId = c.id } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        ProjectorThemeSwatch(theme: ProjectorTheme(c.spec), width: swatchWidth, selected: selected)
                        HStack(spacing: 4) {
                            if selected { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accentText) }
                            Text(c.label).font(.system(size: 12, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Theme.text : Theme.textMuted).lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(c.label + ", " + c.spec.summary)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// A compact menu of themes (for toolbars and setup rows), each with a little swatch.
struct ProjectorThemeMenu: View {
    @Binding var themeId: String?
    var defaultId: String?

    var body: some View {
        let current = ProjectorThemeSpec.named(themeId ?? defaultId)
        Menu {
            // Plain items: an inline Picker inside a Menu shows up empty on the Mac.
            if let d = defaultId {
                item("Default (\(ProjectorThemeSpec.named(d).name))", selected: themeId == nil) { themeId = nil }
                Divider()
            }
            ForEach(ProjectorThemeSpec.all) { t in
                item(t.name, selected: themeId == t.id || (themeId == nil && defaultId == nil && t.id == current.id)) { themeId = t.id }
            }
        } label: {
            HStack(spacing: 6) {
                ProjectorThemeSwatch(theme: ProjectorTheme(current), width: 30)
                Text(current.name)
            }
        }
        .accessibilityLabel("Projector theme: \(current.name)")
    }

    private func item(_ name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected { Label(name, systemImage: "checkmark") } else { Text(name) }
        }
    }
}
