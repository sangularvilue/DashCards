import SwiftUI
import DashCardsCore

// The Results tab's pictures of a class's grades: the stat cards and the dot plot
// by grade (also the picker for the Curv-o-matic's grade counts). Plain values in,
// no store, so they can be drawn anywhere.

/// One student in the dot plot.
struct GradeDot: Identifiable, Hashable {
    let id: UUID
    /// Their name, or "Student 7" while names are hidden (the dot's tooltip).
    let label: String
    let percent: Double
    /// Their class's place in the course (for colouring by class), if it matters.
    var tint: Int? = nil
}

/// Each class's colour, when a picture is coloured by class, with a key of names beside it.
/// Never colour alone: the key names every colour, and a dot's tooltip names the class.
struct ClassLegend: View {
    let names: [String]

    /// Teal, amber, violet, rose, blue, olive (the first four are the groups' colours).
    static let palette: [Color] = [Color(hex: 0x0E7C7B), Color(hex: 0xB07A12), Color(hex: 0x6E59A5), Color(hex: 0xB8476E),
                                   Color(hex: 0x2F6DB5), Color(hex: 0x5E7A1F)]
    static func color(_ i: Int) -> Color { palette[i % palette.count] }

    var body: some View {
        FlowLayout(spacing: 12) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                HStack(spacing: 5) {
                    Circle().fill(Self.color(i)).frame(width: 9, height: 9)
                    Text(name).font(.system(size: 11)).foregroundStyle(Theme.textMuted).lineLimit(1)
                }
                .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// "84.2%" / "84%": a percent to one decimal, without a trailing ".0".
func percentText(_ p: Double, decimals: Int = 1) -> String {
    let f = pow(10, Double(decimals))
    return formatPoints((p * f).rounded() / f) + "%"
}

/// "+3.2" / "−1.5" / "0": a change in percentage points.
func boostText(_ d: Double) -> String {
    let r = (d * 10).rounded() / 10
    if r == 0 { return "0" }
    return (r > 0 ? "+" : "−") + formatPoints(abs(r))
}

// MARK: - Stat cards

/// Mean, SD, low, quartiles, median, high: a row of small cards, percent big and points under it.
struct GradeStatCards: View {
    let stats: GradeStats?
    let totalPoints: Double

    var body: some View {
        // One row when there's room, else as many per row as fit.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { cards.frame(minWidth: 100) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) { cards }
        }
    }

    @ViewBuilder private var cards: some View {
        card("Mean", stats?.mean)
        card("SD", stats?.sd, spread: true)
        card("Low", stats?.min)
        card("25%", stats?.q1)
        card("Median", stats?.median)
        card("75%", stats?.q3)
        card("High", stats?.max)
    }

    private func card(_ title: String, _ value: Double?, spread: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            SectionLabel(title)
            Text(value.map { (spread ? "±" : "") + percentText($0) } ?? "–")
                .font(Theme.display(24)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(Theme.text)
            Text(value.map { v in "\(spread ? "±" : "")\(formatPoints((v * totalPoints / 100 * 10).rounded() / 10)) pts" } ?? " ")
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.textFaint).lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Dot plot

/// A column per grade, highest on the left; a dot per student stacked up from the baseline;
/// the grade in an ink tile and the count under each column.
///
/// With an `editor` it becomes the grade-count picker: filled dots are the students wanted in
/// that grade, a dashed "+" above the stack adds one, clicking a dot takes one away, and faint
/// rings show how many are there now.
struct GradeDotPlot: View {
    struct Editor {
        var counts: [Int]
        var add: (Int) -> Void
        var remove: (Int) -> Void
    }

    let labels: [String]
    /// Students in each grade, same order as `labels`.
    let columns: [[GradeDot]]
    /// The tallest stack to make room for (so two plots side by side share a scale).
    var stackRoom: Int? = nil
    var height: CGFloat = 190
    var editor: Editor? = nil
    /// Dots that moved up a grade (after a curve) are drawn in the accent; the rest in ink.
    var highlight: Set<UUID> = []
    /// Draw each dot in its class's colour (GradeDot.tint).
    var tinted = false

    private var tallest: Int {
        let now = columns.map(\.count).max() ?? 0
        let wanted = (editor?.counts.max() ?? 0) + (editor == nil ? 0 : 1)
        return max(stackRoom ?? 0, now, wanted, 4)
    }

    var body: some View {
        GeometryReader { geo in
            let n = max(1, labels.count)
            let colW = geo.size.width / CGFloat(n)
            let plotH = plotHeight
            let fit = Self.fit(tallest, width: colW, height: plotH)
            HStack(alignment: .bottom, spacing: 0) {
                // Lowest grade on the left, highest on the right, like any chart of scores.
                ForEach(labels.indices.reversed(), id: \.self) { i in
                    VStack(spacing: 6) {
                        stack(i, dot: fit.dot, gap: fit.gap, across: fit.across)
                            .frame(height: plotH, alignment: .bottom)
                        Rectangle().fill(Theme.lineStrong).frame(height: 1)
                        tile(labels[i], width: colW)
                        Text(countText(i))
                            .font(Theme.display(12)).monospacedDigit()
                            .foregroundStyle(countColor(i))
                            .lineLimit(1)
                    }
                    .frame(width: colW)
                }
            }
        }
        .frame(height: plotHeight + 50)
    }

    static let maxDot: CGFloat = 16

    /// The biggest dot at which the tallest stack fits, and how many dots across each stack is
    /// (one for a class; several side by side when a course puts dozens in one grade).
    static func fit(_ tallest: Int, width colW: CGFloat, height plotH: CGFloat) -> (dot: CGFloat, gap: CGFloat, across: Int) {
        let options = (1...8).map { across -> (dot: CGFloat, gap: CGFloat, across: Int) in
            let gap: CGFloat = across == 1 ? 3 : 2
            let rows = CGFloat(max(1, (tallest + across - 1) / across))
            let d = min(maxDot, (colW * 0.78 - gap * CGFloat(across - 1)) / CGFloat(across), (plotH - gap * rows) / rows)
            return (d, gap, across)
        }
        // One stack while its dots stay a good size; otherwise as many across as gives the biggest dot.
        var best = options[0].dot >= 7 ? options[0] : options.max { $0.dot < $1.dot }!
        best.dot = max(3, best.dot)
        return best
    }

    /// Room for the tallest stack at full size, up to `height`.
    private var plotHeight: CGFloat {
        min(height - 50, CGFloat(tallest) * (Self.maxDot + 3) + 4)
    }

    private func countText(_ i: Int) -> String {
        if let e = editor { return "\(e.counts[safe: i] ?? 0)" }
        return "\(columns[safe: i]?.count ?? 0)"
    }

    private func countColor(_ i: Int) -> Color {
        if editor != nil { return (editor?.counts[safe: i] ?? 0) > 0 ? Theme.text : Theme.textFaint }
        return (columns[safe: i]?.count ?? 0) > 0 ? Theme.text : Theme.textFaint
    }

    private func tile(_ label: String, width: CGFloat) -> some View {
        Text(label)
            .font(Theme.display(label.count > 2 ? 10 : 12))
            .foregroundStyle(.white)
            .lineLimit(1).minimumScaleFactor(0.5)
            .padding(.horizontal, 4)
            .frame(minWidth: 24, maxWidth: max(24, min(width - 4, 56)), minHeight: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.ink))
    }

    /// One thing in a stack, bottom up.
    private enum Cell: Hashable {
        case student(GradeDot)
        /// A student wanted in this grade (the picker); tapping takes one away.
        case wanted(Int)
        /// Where a student is now (the picker's faint ring).
        case now(Int)
    }

    @ViewBuilder
    private func stack(_ i: Int, dot: CGFloat, gap: CGFloat, across: Int) -> some View {
        let cells: [Cell] = {
            if let editor {
                let want = editor.counts[safe: i] ?? 0, now = columns[safe: i]?.count ?? 0
                return (0..<max(want, now)).map { $0 < want ? .wanted($0) : .now($0) }
            }
            return (columns[safe: i] ?? []).sorted { $0.percent < $1.percent }.map(Cell.student)
        }()
        // Rows of `across`, filled from the bottom.
        let rows = stride(from: 0, to: cells.count, by: across).map { Array(cells[$0..<min($0 + across, cells.count)]) }
        VStack(spacing: gap) {
            if let editor {
                Button { editor.add(i) } label: {
                    Circle().strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2]))
                        .overlay(Image(systemName: "plus").font(.system(size: max(6, min(dot, 14) * 0.55), weight: .bold)).foregroundStyle(Theme.accentText))
                        .frame(width: max(dot, 12), height: max(dot, 12))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Add a \(labels[i])")
                .accessibilityLabel("Add a \(labels[i])")
            }
            ForEach(Array(rows.enumerated().reversed()), id: \.offset) { _, row in
                HStack(spacing: gap) {
                    ForEach(row, id: \.self) { cell(i, $0, dot: dot) }
                }
            }
        }
    }

    @ViewBuilder private func cell(_ i: Int, _ c: Cell, dot: CGFloat) -> some View {
        switch c {
        case .student(let d):
            let color: Color = highlight.contains(d.id) ? Theme.accent : (tinted ? d.tint.map(ClassLegend.color) ?? Theme.ink : Theme.ink)
            Circle().fill(color)
                .frame(width: dot, height: dot)
                .help("\(d.label): \(percentText(d.percent))")
                .accessibilityLabel("\(d.label), \(labels[i]), \(percentText(d.percent))")
        case .wanted:
            Button { editor?.remove(i) } label: {
                Circle().fill(Theme.accent).frame(width: dot, height: dot).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Remove a \(labels[i])")
            .accessibilityLabel("Remove a \(labels[i])")
        case .now:
            // Where students are now, for reference.
            Circle().strokeBorder(Theme.lineStrong, lineWidth: 1).frame(width: dot, height: dot)
                .accessibilityHidden(true)
        }
    }
}

extension GradeDotPlot {
    /// Students sorted into a scale's grades.
    static func columns(_ dots: [GradeDot], scale: GradingScale) -> [[GradeDot]] {
        var cols = [[GradeDot]](repeating: [], count: scale.grades.count)
        for d in dots where !cols.isEmpty { cols[scale.index(for: d.percent)].append(d) }
        return cols
    }
}

// MARK: - Curve summary

/// What a curve did: the boosts, the new mean and spread, and how many changed grade.
struct CurveSummaryChips: View {
    let result: CurveResult

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 8)], spacing: 8) {
            chip("Mean boost", boostText(result.meanBoost))
            chip("Median boost", boostText(result.medianBoost))
            chip("Biggest", boostText(result.maxBoost))
            chip("Smallest", boostText(result.minBoost))
            chip("New mean", result.after.map { percentText($0.mean) } ?? "–")
            chip("New SD", result.after.map { "±" + percentText($0.sd) } ?? "–")
            chip("Up a grade", "\(result.gradeUp)")
            chip("Down a grade", "\(result.gradeDown)", warn: result.gradeDown > 0)
        }
    }

    private func chip(_ title: String, _ value: String, warn: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textFaint).lineLimit(1)
            Spacer(minLength: 4)
            Text(value).font(Theme.display(15)).monospacedDigit().foregroundStyle(warn ? Theme.wrong : Theme.text).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.canvas))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line))
        .accessibilityElement(children: .combine)
    }
}
