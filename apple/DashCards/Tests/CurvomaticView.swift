import SwiftUI
import DashCardsCore

/// The Curv-o-matic: move a class's grades to a target mean and spread, or to a number of
/// each grade, keeping everyone in the same order. A live preview shows where everyone lands;
/// nothing changes until "Apply curve".
struct CurvomaticView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case meanSD, counts
        var id: String { rawValue }
        var title: String { self == .meanSD ? "Mean & SD" : "Grade counts" }
    }

    /// Fully graded students and their own percents (before any curve).
    let students: [GradeDot]
    let scale: GradingScale
    /// Who's being curved: "the whole course", "3rd Period".
    let scopeName: String
    /// What applying does to other curves, if anything.
    let note: String?
    let apply: (TestCurve) -> Void
    let cancel: () -> Void

    @State private var mode: Mode
    @State private var neverDown: Bool
    @State private var mean: Double
    @State private var sd: Double
    @State private var cap: Bool
    @State private var counts: [Int]
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var narrow: Bool { sizeClass == .compact }
    #else
    private var narrow: Bool { false }
    #endif

    init(students: [GradeDot], scale: GradingScale, current: TestCurve?, scopeName: String = "the class", note: String? = nil,
         apply: @escaping (TestCurve) -> Void, cancel: @escaping () -> Void) {
        self.students = students
        self.scale = scale
        self.scopeName = scopeName
        self.note = note
        self.apply = apply
        self.cancel = cancel
        let stats = GradeStats(students.map(\.percent))
        _mode = State(initialValue: current?.method == .counts ? .counts : .meanSD)
        _neverDown = State(initialValue: current?.neverDown ?? true)
        _mean = State(initialValue: current?.targetMean ?? ((stats?.mean ?? 80) * 10).rounded() / 10)
        _sd = State(initialValue: current?.targetSD ?? ((stats?.sd ?? 8) * 10).rounded() / 10)
        _cap = State(initialValue: current?.capAt100 ?? true)
        let now = Curve.counts(students.map(\.percent), scale: scale)
        let saved = current?.scale == scale ? current?.targetCounts : nil
        _counts = State(initialValue: saved.flatMap { $0.reduce(0, +) == students.count && $0.count == now.count ? $0 : nil } ?? now)
    }

    private var inputs: [(id: UUID, percent: Double)] { students.map { ($0.id, $0.percent) } }
    private var placed: Int { counts.reduce(0, +) }
    private var ready: Bool { mode == .meanSD ? sd >= 0 && !students.isEmpty : placed == students.count && !students.isEmpty }

    private var result: CurveResult {
        switch mode {
        case .meanSD: CurveResult.linear(inputs, mean: mean, sd: max(0, sd), cap: cap, neverDown: neverDown, scale: scale)
        case .counts: CurveResult.counts(inputs, counts: counts, neverDown: neverDown, scale: scale)
        }
    }

    var body: some View {
        let r = result
        let stats = r.before
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Curv-o-matic").font(.system(size: 17, weight: .semibold))
                    Text("Curves \(scopeName): moves every grade, keeps everyone in the same order. \(students.count) fully graded students.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                    if let note {
                        Label(note, systemImage: "info.circle").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) {
                            modePicker.frame(maxWidth: 300)
                            Spacer(minLength: 0)
                            neverDownToggle.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            modePicker
                            neverDownToggle
                        }
                    }
                    if mode == .meanSD { meanSDControls(stats) } else { countsPicker }
                    preview(r)
                }
                .padding(20)
            }
            .background(Theme.canvas)
            Divider().overlay(Theme.line)
            HStack(spacing: 10) {
                Text(footnote(r)).font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(2)
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Apply curve") { apply(saved(r)) }
                    .buttonStyle(PrimaryButtonStyle(compact: true))
                    .disabled(!ready)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Theme.window)
    }

    private var modePicker: some View {
        Picker("Curve to", selection: $mode) {
            ForEach(Mode.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private var neverDownToggle: some View {
        Toggle("Never curve anyone down", isOn: $neverDown)
            .toggleStyle(.switch)
            .font(.system(size: 13))
            .help("Everyone keeps the higher of their grade before and after the curve.")
    }

    private func saved(_ r: CurveResult) -> TestCurve {
        switch mode {
        case .meanSD: r.saved(method: .meanSD, targetMean: mean, targetSD: max(0, sd), neverDown: neverDown, capAt100: cap)
        case .counts: r.saved(method: .counts, targetCounts: counts, scale: scale, neverDown: neverDown)
        }
    }

    private func footnote(_ r: CurveResult) -> String {
        if mode == .counts && placed != students.count { return "Place every student to apply." }
        var parts = ["\(r.raised) up", "\(r.lowered) down", "\(r.rows.count - r.raised - r.lowered) unchanged"]
        if neverDown { parts.append("nobody goes down") }
        return parts.joined(separator: " · ")
    }

    // MARK: Mean & SD

    private func meanSDControls(_ stats: GradeStats?) -> some View {
        Panel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 24) {
                    numberField("Target mean", value: $mean, unit: "%", step: 1, range: 0...100,
                                now: stats.map { "now \(percentText($0.mean))" } ?? "")
                    numberField("Target SD", value: $sd, unit: "pts", step: 0.5, range: 0...50,
                                now: stats.map { "now ±\(percentText($0.sd))" } ?? "")
                    Spacer(minLength: 0)
                }
                Toggle("Stop at 100%", isOn: $cap)
                    #if os(macOS)
                    .toggleStyle(.checkbox)
                    #endif
                    .font(.system(size: 12))
                Text("Each grade moves along a straight line: new = target mean + (grade − mean) × target SD ÷ SD. Everyone keeps their place; with no spread (everyone the same) it's just a shift.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func numberField(_ title: String, value: Binding<Double>, unit: String, step: Double, range: ClosedRange<Double>, now: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(title)
            HStack(spacing: 6) {
                TextField(title, value: value, format: .number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.display(18)).monospacedDigit()
                    .frame(width: 84)
                    .labelsHidden()
                Text(unit).font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                Stepper(title, value: value, in: range, step: step).labelsHidden()
            }
            Text(now).font(.system(size: 11)).foregroundStyle(Theme.textFaint)
        }
    }

    // MARK: Grade counts

    private var countsPicker: some View {
        let left = students.count - placed
        return Panel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("How many of each grade?").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Group {
                        if left == 0 {
                            Label("All \(students.count) placed", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.right)
                        } else if left > 0 {
                            Text("\(placed) of \(students.count) placed — \(left) to go").foregroundStyle(Theme.textMuted)
                        } else {
                            Text("\(placed) of \(students.count) placed — \(-left) too many").foregroundStyle(Theme.wrong)
                        }
                    }
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    Button("Reset") { counts = Curve.counts(students.map(\.percent), scale: scale) }
                        .buttonStyle(.borderless).font(.system(size: 12)).foregroundStyle(Theme.accentText)
                }
                GradeDotPlot(labels: scale.grades.map(\.label), columns: GradeDotPlot.columns(students, scale: scale), height: 230,
                             editor: .init(counts: counts, add: { counts[$0] += 1 }, remove: { counts[$0] = max(0, counts[$0] - 1) }))
                Text("Click + above a grade to add one; click a dot to take one away. Rings show where students are now. The best scores fill the top grades, spaced evenly through each grade's range in order; tied students stay together at the higher spot.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                if left == 0, let note = tieNote { Text(note).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textMuted) }
            }
        }
    }

    /// When tied students carry someone above the count asked for, say where.
    private var tieNote: String? {
        let got = Curve.counts(Curve.toCounts(students.map(\.percent), counts: counts, scale: scale), scale: scale)
        let diffs = scale.grades.indices.filter { got[$0] != counts[$0] }
            .map { "\(scale.grades[$0].label) \(got[$0]) (asked \(counts[$0]))" }
        return diffs.isEmpty ? nil : "Ties keep tied students together, so it comes out as " + diffs.joined(separator: ", ") + "."
    }

    // MARK: Preview

    private func preview(_ r: CurveResult) -> some View {
        let labels = scale.grades.map(\.label)
        let before = GradeDotPlot.columns(students, scale: scale)
        let names = Dictionary(uniqueKeysWithValues: students.map { ($0.id, $0.label) })
        let afterDots = r.rows.map { GradeDot(id: $0.id, label: names[$0.id] ?? "", percent: $0.final) }
        let after = GradeDotPlot.columns(afterDots, scale: scale)
        let room = max(before.map(\.count).max() ?? 0, after.map(\.count).max() ?? 0)
        let up = Set(r.rows.filter { $0.after != $0.before && $0.final > $0.original }.map(\.id))
        return VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Preview")
            (narrow ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))) {
                Panel(padding: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Now").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textMuted)
                        GradeDotPlot(labels: labels, columns: before, stackRoom: room, height: 170)
                    }
                }
                Panel(padding: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("After the curve").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textMuted)
                            Spacer()
                            HStack(spacing: 4) {
                                Circle().fill(Theme.accent).frame(width: 7, height: 7)
                                Text("up a grade").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                            }
                        }
                        GradeDotPlot(labels: labels, columns: after, stackRoom: room, height: 170, highlight: up)
                    }
                }
            }
            if ready || mode == .meanSD { CurveSummaryChips(result: r) }
        }
    }
}
