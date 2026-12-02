import SwiftUI
import DashCardsCore

/// The iPhone's pieces (design bible §7, "iPhone (full app)"): the Mac's tokens and components,
/// sized for a thumb and for Dynamic Type. Pages are Panel cards on the soft canvas.
enum Device {
    /// An iPhone (not an iPad): the tabbed app. The offscreen screenshot harness builds with
    /// PHONE_PREVIEW to draw the phone layout on a Mac.
    static var isPhone: Bool {
        #if PHONE_PREVIEW
        true
        #elseif os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
}

extension Theme {
    /// Space Grotesk that grows with Dynamic Type: the phone's page titles and big numbers.
    static func displayScaled(_ size: CGFloat, weight: Font.Weight = .bold, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        _ = display(size) // registers the bundled font
        return .custom("Space Grotesk", size: size, relativeTo: style).weight(weight)
    }

    /// The phone's minimum touch target.
    static let touch: CGFloat = 44
}

// MARK: - Page

/// A scrolling page on the canvas, its sections spaced like the Mac's inspector.
struct PhonePage<Content: View>: View {
    var spacing: CGFloat = 20
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) { content }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas.ignoresSafeArea())
    }
}

/// A page's title in Space Grotesk, its subtitle under it, and round buttons on the right.
struct PhonePageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    /// Small uppercase line above the title ("LATIN II").
    var eyebrow: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                if let eyebrow { SectionLabel(eyebrow) }
                Text(title).font(Theme.displayScaled(30)).tracking(-0.6).foregroundStyle(Theme.text)
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(Theme.textFaint) }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.top, 4)
    }
}

extension PhonePageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, eyebrow: String? = nil) {
        self.init(title: title, subtitle: subtitle, eyebrow: eyebrow) { EmptyView() }
    }
}

/// A round 44 pt button for a page header (+, ⋯).
struct RoundIconLabel: View {
    let systemImage: String
    var prominent = false
    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(prominent ? Color.white : Theme.text)
            .frame(width: Theme.touch, height: Theme.touch)
            .background(Circle().fill(prominent ? Theme.accent : Theme.window))
            .overlay(Circle().strokeBorder(prominent ? Color.clear : Theme.line))
            .contentShape(Circle())
    }
}

// MARK: - Rows

/// One row in a Panel: 44 pt tall at least, a leading view, the text, a trailing view and a chevron.
struct PhoneRow<Leading: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    var chevron = true
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(Theme.text).lineLimit(2)
                if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(Theme.textFaint).lineLimit(2) }
            }
            Spacer(minLength: 6)
            trailing
            if chevron {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.lineStrong)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: Theme.touch)
        .contentShape(Rectangle())
    }
}

/// A rounded square with a symbol, for rows that aren't a student (quiz, test, presentation).
struct SymbolTile: View {
    let systemImage: String
    var size: CGFloat = 30
    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.48, weight: .medium))
            .foregroundStyle(Theme.textMuted)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(Theme.sidebar))
            .accessibilityHidden(true)
    }
}

/// A hairline between rows in a Panel.
struct RowDivider: View {
    var inset: CGFloat = 0
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, inset) }
}

/// A teal "+ Add …" row.
struct AddRow: View {
    let title: String
    var systemImage = "plus"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage).font(.body.weight(.semibold)).frame(width: 30)
                Text(title).font(.body.weight(.medium))
                Spacer()
            }
            .foregroundStyle(Theme.accentText)
            .frame(minHeight: Theme.touch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Buttons

/// The secondary button at phone size: white, quiet border, 44 pt tall.
struct PhoneSecondaryButtonStyle: ButtonStyle {
    var fill = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: Theme.touch)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).fill(Theme.window.opacity(configuration.isPressed ? 0.6 : 1)))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).strokeBorder(Theme.lineStrong))
            .contentShape(Rectangle())
    }
}

/// A whole card that's tappable: it dims a little while pressed.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// A tile in a grid of actions (Take attendance, Check the room…).
struct ActionTile: View {
    let title: String
    let systemImage: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: systemImage).font(.system(size: 19, weight: .medium)).foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                .multilineTextAlignment(.leading).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.line))
        .contentShape(Rectangle())
    }
}

// MARK: - Numbers

/// "3 quizzes": a Space Grotesk number with its noun, in a quiet pill.
struct CountPill: View {
    let count: Int
    let noun: String
    var plural: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(count)").font(Theme.displayScaled(15, relativeTo: .subheadline)).monospacedDigit().foregroundStyle(Theme.text)
            Text(count == 1 ? noun : (plural ?? noun + "s")).font(.footnote).foregroundStyle(Theme.textMuted)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(Theme.sidebar))
        .accessibilityElement(children: .combine)
    }
}

/// A share right, e.g. "82%": teal on soft teal. Never coloured by how good it is: the number says that.
struct ScoreChip: View {
    let fraction: Double?
    var body: some View {
        Text(fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "–")
            .font(.footnote.weight(.semibold).monospacedDigit())
            .foregroundStyle(fraction == nil ? Theme.textFaint : Theme.accentText)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .frame(minWidth: 48)
            .background(Capsule().fill(fraction == nil ? Theme.sidebar : Theme.accentSoft))
            .overlay(Capsule().strokeBorder(fraction == nil ? Color.clear : Theme.accentLine.opacity(0.6)))
            .accessibilityLabel(fraction.map { "\(Int(($0 * 100).rounded())) percent right" } ?? "no answers yet")
    }
}

/// A tiny line of shares over time (oldest first), with a dot on the latest.
struct Sparkline: View {
    let values: [Double]
    var width: CGFloat = 56
    var height: CGFloat = 20

    var body: some View {
        Canvas { ctx, size in
            guard values.count > 1 else {
                if let v = values.first {
                    let p = CGPoint(x: size.width - 3, y: 3 + (size.height - 6) * (1 - v))
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(Theme.accent))
                }
                return
            }
            let pts = values.enumerated().map { i, v in
                CGPoint(x: 3 + (size.width - 6) * CGFloat(i) / CGFloat(values.count - 1), y: 3 + (size.height - 6) * (1 - CGFloat(min(1, max(0, v)))))
            }
            var base = Path()
            base.move(to: CGPoint(x: 3, y: size.height - 3)); base.addLine(to: CGPoint(x: size.width - 3, y: size.height - 3))
            ctx.stroke(base, with: .color(Theme.line), lineWidth: 1)
            var line = Path()
            line.addLines(pts)
            ctx.stroke(line, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            let last = pts[pts.count - 1]
            ctx.fill(Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)), with: .color(Theme.accent))
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

/// Shares right per session, for sparklines.
enum Trends {
    /// For each key (an enrollment, or the student it belongs to), the share right in each session it
    /// had graded answers in, oldest first. Quick checks that don't count are left out, as in Stats.
    static func perSession(_ sessions: [Session], key: (UUID) -> UUID? = { $0 }) -> [UUID: [Double]] {
        var out = [UUID: [Double]]()
        for s in sessions.sorted(by: { $0.startedAt < $1.startedAt }) {
            var tally = [UUID: (right: Int, n: Int)]()
            for a in s.asked {
                guard let correct = a.question.correct, a.question.countsTowardScores else { continue }
                for r in a.responses {
                    guard let k = key(r.enrollmentId) else { continue }
                    tally[k, default: (0, 0)].n += 1
                    if r.answer == correct { tally[k, default: (0, 0)].right += 1 }
                }
            }
            for (k, t) in tally where t.n > 0 { out[k, default: []].append(Double(t.right) / Double(t.n)) }
        }
        return out
    }

    /// The class's share right in one session, or nil when nothing in it was graded.
    static func share(of session: Session) -> Double? {
        var right = 0, n = 0
        for a in session.asked {
            guard let correct = a.question.correct, a.question.countsTowardScores else { continue }
            n += a.responses.count
            right += a.responses.filter { $0.answer == correct }.count
        }
        return n == 0 ? nil : Double(right) / Double(n)
    }
}

/// A phone search field, on the canvas (the tab pages hide the navigation bar).
struct PhoneSearchField: View {
    let prompt: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.textFaint).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textFaint) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: Theme.touch)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).fill(Theme.sidebar))
    }
}

extension View {
    /// Tab pages draw their own header, so the navigation bar hides at the root (pushed pages keep theirs).
    func phoneRootPage() -> some View {
        #if os(iOS)
        self.toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }

    /// A pushed page that draws its own big title: a small inline bar with just the back button.
    func phonePushedPage() -> some View {
        #if os(iOS)
        self.navigationTitle("").navigationBarTitleDisplayMode(.inline).toolbarBackground(Theme.canvas, for: .navigationBar)
        #else
        self
        #endif
    }

    /// A Menu whose label is drawn as is (a row, a round button), with no button chrome or arrow.
    func plainMenu() -> some View {
        self.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }

    /// A change made only on an iPhone (shared views keep their Mac and iPad look).
    @ViewBuilder func onPhone<V: View>(_ transform: (Self) -> V) -> some View {
        if Device.isPhone { transform(self) } else { self }
    }

    /// A Form or List on the soft canvas, with white rows, like Panels.
    func phoneFormStyle() -> some View {
        self.scrollContentBackground(.hidden).background(Theme.canvas.ignoresSafeArea())
    }
}

#if os(iOS)
import UIKit

enum PhoneAppearance {
    /// Navigation titles in Space Grotesk and the canvas behind the tab bar, once at launch.
    static let apply: Void = {
        _ = Theme.display(17)
        func grotesk(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let d = UIFontDescriptor(fontAttributes: [.family: "Space Grotesk", .traits: [UIFontDescriptor.TraitKey.weight: weight]])
            return UIFontMetrics(forTextStyle: size > 20 ? .largeTitle : .headline).scaledFont(for: UIFont(descriptor: d, size: size))
        }
        let ink = UIColor(Theme.text)
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: grotesk(32, .bold), .foregroundColor: ink]
        UINavigationBar.appearance().titleTextAttributes = [.font: grotesk(17, .bold), .foregroundColor: ink]
    }()
}
#endif
