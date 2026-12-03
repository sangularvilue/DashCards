import SwiftUI
import DashCardsCore

/// One student's answer at a time: the answer large (as text the teacher can mark
/// up, or the scan), the score beside it with a reason or feedback.
/// Points: click a score (or type it) and the next ungraded answer comes up.
/// Rubric: a level per criterion, then Next student. Bubbles: the letter they meant.
/// When nobody's left on the question, the main button moves on: the next question, or the results.
struct OneAnswerGrader: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    let item: TestItem
    let mode: GradeByQuestionView.Mode
    let student: Enrollment
    let compact: Bool
    var focus: FocusState<GradeByQuestionView.Focus?>.Binding
    @Binding var studentId: UUID?
    let say: (GradeToast) -> Void
    let finish: FinishAction
    let showPaper: () -> Void
    /// Back to the grid, for questions that can be graded either way.
    let asGrid: (() -> Void)?

    @AppStorage private var halfPoints: Bool
    @State private var zoom: CGFloat = 1
    @State private var pinchStart: CGFloat?
    /// The rubric criterion that number keys score.
    @State private var criterion = 0
    @State private var showModel = false
    /// A first digit that might be the start of a two-digit score.
    @State private var typed: (digit: Int, task: Task<Void, Never>)?

    init(ctx: GradingContext, item: TestItem, mode: GradeByQuestionView.Mode, student: Enrollment, compact: Bool,
         focus: FocusState<GradeByQuestionView.Focus?>.Binding, studentId: Binding<UUID?>, say: @escaping (GradeToast) -> Void,
         finish: FinishAction, showPaper: @escaping () -> Void, asGrid: (() -> Void)?) {
        self.ctx = ctx
        self.item = item
        self.mode = mode
        self.student = student
        self.compact = compact
        self.focus = focus
        _studentId = studentId
        self.say = say
        self.finish = finish
        self.showPaper = showPaper
        self.asGrid = asGrid
        // Half points: a choice per test, remembered on this device.
        _halfPoints = AppStorage(wrappedValue: false, "testHalfPoints.\(ctx.test.id.uuidString)")
    }

    private var response: ItemResponse? { ctx.response(student.id, item.id, in: store.library) }

    var body: some View {
        let r = response
        Group {
            if mode == .bubbles {
                ScrollView {
                    bubblePanel(r).frame(maxWidth: 560, alignment: .leading).padding(compact ? 16 : 24)
                        .frame(maxWidth: .infinity)
                }
            } else if compact {
                ScrollView {
                    VStack(spacing: 0) {
                        answer(r).frame(height: 480)
                        Divider().overlay(Theme.line)
                        panel(r).padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.window)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    answer(r)
                    Divider().overlay(Theme.line)
                    ScrollView { panel(r).padding(20) }
                        .frame(width: 320)
                        .background(Theme.window)
                }
            }
        }
        .focusable()
        .focused(focus, equals: .grader)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { handle($0) }
        .background { if mode != .bubbles { zoomKeys } }
        .onAppear { reset(); focus.wrappedValue = .grader }
        .onChange(of: student.id) { reset() }
    }

    private func reset() {
        criterion = item.rubric.firstIndex { response?.rubricPoints[$0.id] == nil } ?? 0
        typed?.task.cancel()
        typed = nil
    }

    // MARK: The answer

    private func answer(_ r: ItemResponse?) -> some View {
        TranscriptPanel(ctx: ctx, item: item, student: student, compact: compact, zoom: $zoom, focus: focus)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .simultaneousGesture(MagnifyGesture()
                .onChanged { v in
                    if pinchStart == nil { pinchStart = zoom }
                    setZoom((pinchStart ?? 1) * v.magnification)
                }
                .onEnded { _ in pinchStart = nil })
    }

    private var zoomKeys: some View {
        Group {
            Button("") { setZoom(zoom * 1.25) }.keyboardShortcut("=", modifiers: .command)
            Button("") { setZoom(zoom * 1.25) }.keyboardShortcut("+", modifiers: .command)
            Button("") { setZoom(zoom / 1.25) }.keyboardShortcut("-", modifiers: .command)
            Button("") { setZoom(1) }.keyboardShortcut("0", modifiers: .command)
        }
        .hidden()
        .accessibilityHidden(true)
    }

    private func setZoom(_ z: CGFloat) { zoom = min(4, max(1, z)) }

    // MARK: The panel

    @ViewBuilder private func panel(_ r: ItemResponse?) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            if mode == .rubric { rubricPanel(r) } else { pointsPanel(r) }
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("Reason / feedback")
                CommentEditor(ctx: ctx, item: item, studentId: student.id, focus: focus)
                    .id(student.id)
            }
            extras(r)
            moveOn(r)
        }
    }

    private var pointValues: [Double] {
        let top = max(0, item.points)
        var v = Array(stride(from: 0.0, through: top, by: halfPoints ? 0.5 : 1))
        if let last = v.last, top - last > 0.001 { v.append(top) }
        return v
    }

    private func pointsPanel(_ r: ItemResponse?) -> some View {
        let given = r?.points
        let values = pointValues
        let big: CGFloat = compact ? 56 : 52
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SectionLabel("Points out of \(pointsLabel(item.points))").lineLimit(1)
                Spacer(minLength: 8)
                panelIcons
            }
            FlowLayout(spacing: 8) {
                ForEach(values, id: \.self) { p in
                    let on = given.map { abs($0 - p) < 0.001 } ?? false
                    let half = p != p.rounded()
                    Button { give(p) } label: {
                        Text(pointsLabel(p))
                            .font(Theme.display(half ? 16 : 22, weight: half ? .medium : .bold)).monospacedDigit()
                            .frame(width: half ? big * 0.75 : big, height: big)
                            .foregroundStyle(on ? .white : Theme.text)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).fill(on ? Theme.accent : Theme.window))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                .strokeBorder(on ? Theme.accent : Theme.lineStrong))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(pointsPhrase(p))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            if let given, !values.contains(where: { abs($0 - given) < 0.001 }) {
                Text("Scored \(pointsPhrase(given))").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
            }
        }
    }

    private func rubricPanel(_ r: ItemResponse?) -> some View {
        let scored = item.rubric.filter { r?.rubricPoints[$0.id] != nil }.count
        let complete = scored == item.rubric.count
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(pointsLabel(r?.rubricSoFar ?? 0)).font(Theme.display(34)).monospacedDigit()
                Text("/ \(pointsLabel(item.rubricTotal))").font(Theme.display(18, weight: .medium)).foregroundStyle(Theme.textFaint).monospacedDigit()
                Spacer(minLength: 8)
                if !complete {
                    Text("\(item.rubric.count - scored) to go").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                        .monospacedDigit().lineLimit(1).fixedSize()
                }
                panelIcons.alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(item.rubric.enumerated()), id: \.element.id) { ci, c in
                    criterionRow(ci, c, given: r?.rubricPoints[c.id])
                }
            }
        }
    }

    private func criterionRow(_ ci: Int, _ c: RubricCriterion, given: Double?) -> some View {
        let level = c.level(for: given)
        let highlighted = ci == criterion
        return VStack(alignment: .leading, spacing: 6) {
            Text(c.name.isEmpty ? "Criterion \(ci + 1)" : c.name).font(.system(size: 13, weight: .semibold))
            if !c.description.isEmpty {
                Text(c.description).font(.system(size: 12)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            FlowLayout(spacing: 6) {
                ForEach(c.levelPoints.indices, id: \.self) { k in
                    let on = level == k
                    Button { setLevel(ci, k) } label: {
                        HStack(spacing: 5) {
                            if c.levelNames.isEmpty {
                                Text(pointsLabel(c.levelPoints[k])).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                            } else {
                                Text(c.levelLabel(k)).font(.system(size: 13, weight: on ? .semibold : .regular))
                                Text(pointsLabel(c.levelPoints[k])).font(.system(size: 12)).monospacedDigit()
                                    .foregroundStyle(on ? .white.opacity(0.8) : Theme.textFaint)
                            }
                        }
                        .lineLimit(1)
                        .padding(.horizontal, 10).frame(minWidth: compact ? 44 : 36, minHeight: compact ? 44 : 32)
                        .foregroundStyle(on ? .white : Theme.text)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? Theme.accent : Theme.window))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(on ? Theme.accent : Theme.lineStrong))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(c.name), \(c.levelLabel(k))")
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(highlighted ? Theme.accentSoft.opacity(0.7) : .clear))
        .contentShape(Rectangle())
        .onTapGesture { criterion = ci; focus.wrappedValue = .grader }
    }

    /// The main button: the next student while some are waiting (rubric, once this one's scored),
    /// then the next question, or the results after the last one.
    @ViewBuilder private func moveOn(_ r: ItemResponse?) -> some View {
        let others = ctx.nextWaiting(after: student.id, on: item, in: store.library)
        let scored = r?.points != nil
        if others == nil && (scored || !ctx.waiting(student.id, on: item, in: store.library)) {
            Button(finish.label, action: finish.action)
                .buttonStyle(PrimaryButtonStyle())
                .help("Return")
        } else if mode == .rubric, scored, others != nil {
            Button { nextStudent() } label: { Text("Next student →") }
                .buttonStyle(PrimaryButtonStyle())
                .help("Return")
        }
    }

    /// Comment, flag, model answer and the rest: small, out of the way.
    private func extras(_ r: ItemResponse?) -> some View {
        let flagged = r?.flagged == true
        let hasModel = item.modelAnswer?.isEmpty == false
        return VStack(alignment: .leading, spacing: 12) {
            FlowLayout(spacing: 14) {
                Button { edit { $0.flagged.toggle() } } label: {
                    Label(flagged ? "Flagged" : "Flag", systemImage: flagged ? "flag.fill" : "flag")
                }
                .foregroundStyle(flagged ? Theme.wrong : Theme.accentText)
                .help("Flag for a second look (L)")
                if hasModel {
                    Button { showModel.toggle() } label: {
                        Label("Model answer", systemImage: showModel ? "chevron.down" : "chevron.right")
                    }
                    .help("M")
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
            .foregroundStyle(Theme.accentText)
            .lineLimit(1)
            if showModel, let model = item.modelAnswer {
                Text(model).font(.system(size: 13)).foregroundStyle(Theme.text).textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.canvas))
            }
        }
    }

    /// Show the paper and the ⋯ menu, at the top right of the panel.
    private var panelIcons: some View {
        HStack(spacing: 2) {
            ShowPaperButton(action: showPaper)
            moreMenu.foregroundStyle(Theme.textMuted)
        }
        .fixedSize()
    }

    private var moreMenu: some View {
        Menu {
            if mode == .points {
                Toggle("Allow half points", isOn: $halfPoints)
            }
            Button("Show the paper", action: showPaper)
            if let asGrid {
                Button("Show as a grid", action: asGrid)
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 14))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }

    // MARK: Bubbles

    private func bubblePanel(_ r: ItemResponse?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            BubbleMarks(ctx: ctx, item: item, student: student)
            HStack(alignment: .firstTextBaseline) {
                Group {
                    if r == nil {
                        Text("Not scanned yet. Pick the letter they chose.")
                    } else if r?.needsReview == true {
                        Text(BubbleMarks.reading(r)).foregroundStyle(Theme.wrong)
                    } else {
                        Text(r?.choice == nil ? "Read as blank." : "Read from the bubbles.")
                    }
                }
                .font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                ShowPaperButton(action: showPaper)
            }
            ForEach(item.options.indices, id: \.self) { k in
                let chosen = r?.choice == k
                Button { choose(k) } label: {
                    HStack(spacing: 12) {
                        LetterTile(letter: optionLetter(item, k), size: 30)
                        Text(rich: item.options[k]).font(.system(size: 15, weight: chosen ? .semibold : .regular)).lineLimit(2)
                        if item.correct == k {
                            Text("✓ key").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.right).fixedSize()
                        }
                        Spacer(minLength: 8)
                        if chosen {
                            Text("Their answer").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accentText).fixedSize()
                        }
                    }
                    .padding(.horizontal, 10).frame(minHeight: compact ? 52 : 46)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(chosen ? Theme.accentSoft : Theme.window))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(chosen ? Theme.accentLine : Theme.line))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            let blank = r != nil && r?.needsReview == false && r?.choice == nil
            Button { chooseBlank() } label: {
                HStack(spacing: 12) {
                    BlankTile(size: 30)
                    Text("No answer (blank, or more than one marked)").font(.system(size: 15, weight: blank ? .semibold : .regular))
                    Spacer(minLength: 8)
                    if blank { Text("Their answer").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accentText).fixedSize() }
                }
                .padding(.horizontal, 10).frame(minHeight: compact ? 52 : 46)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(blank ? Theme.accentSoft : Theme.window))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(blank ? Theme.accentLine : Theme.line))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if ctx.nextWaiting(after: student.id, on: item, in: store.library) == nil, r?.needsReview != true {
                Button(finish.label, action: finish.action).buttonStyle(PrimaryButtonStyle()).padding(.top, 6)
            }
        }
    }

    // MARK: Keyboard

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        guard focus.wrappedValue == .grader else { return .ignored }
        if press.modifiers.contains(.command) || press.modifiers.contains(.control) { return .ignored }
        let rubric = mode == .rubric
        switch press.key {
        case .leftArrow: step(-1); return .handled
        case .rightArrow: step(1); return .handled
        case .return:
            if rubric, item.rubric.contains(where: { response?.rubricPoints[$0.id] == nil }) {
                say(GradeToast(text: "Give every criterion a level first"))
            } else if ctx.nextWaiting(after: student.id, on: item, in: store.library) == nil {
                finish.action()
            } else {
                nextStudent()
            }
            return .handled
        case .tab where rubric: moveCriterion(press.modifiers.contains(.shift) ? -1 : 1); return .handled
        case .upArrow where rubric: moveCriterion(-1); return .handled
        case .downArrow where rubric: moveCriterion(1); return .handled
        default: break
        }
        if press.characters == "\u{19}", rubric { moveCriterion(-1); return .handled } // ⇧Tab
        let key = press.key.character.lowercased().first ?? " "
        if let d = key.wholeNumberValue {
            switch mode {
            case .bubbles: if d == 0 { chooseBlank() } else if d <= item.options.count { choose(d - 1) }
            case .rubric: rubricKey(d)
            default: pointsKey(d, half: press.modifiers.contains(.option))
            }
            return .handled
        }
        switch key {
        case "l": edit { $0.flagged.toggle() }
        case "c" where mode != .bubbles:
            focus.wrappedValue = .comment
        case "m" where mode != .bubbles && item.modelAnswer?.isEmpty == false: showModel.toggle()
        case "f" where rubric: edit { $0.scoreAll(full: true, on: item) }
        case "z" where rubric: edit { $0.scoreAll(full: false, on: item) }
        default: return .ignored
        }
        return .handled
    }

    /// 0–9 give points; two quick digits make a two-digit score (1 then 2 = 12)
    /// when the question is worth that much, so a first digit waits a moment.
    private func pointsKey(_ d: Int, half: Bool) {
        if let t = typed {
            t.task.cancel()
            typed = nil
            let two = t.digit * 10 + d
            if Double(two) <= item.points { give(Double(two)); return }
            give(Double(t.digit))
        }
        let value = Double(d) + (half ? 0.5 : 0)
        guard value <= item.points else { say(GradeToast(text: "It's out of \(pointsLabel(item.points))")); return }
        if !half, d > 0, Double(d * 10) <= item.points {
            let task = Task {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                typed = nil
                give(value)
            }
            typed = (d, task)
        } else {
            give(value)
        }
    }

    /// Named levels: 1 is the lowest. Without names, the number is the points.
    private func rubricKey(_ d: Int) {
        guard item.rubric.indices.contains(criterion) else { return }
        let c = item.rubric[criterion]
        let k: Int? = c.levelNames.isEmpty ? c.level(for: Double(d)) : (d >= 1 && d <= c.levelPoints.count ? d - 1 : nil)
        guard let k else { say(GradeToast(text: "No level \(d) for this one")); return }
        setLevel(criterion, k)
    }

    private func moveCriterion(_ by: Int) {
        criterion = min(max(0, criterion + by), max(0, item.rubric.count - 1))
    }

    private func step(_ by: Int) {
        let list = ctx.students(on: item.id)
        guard let i = list.firstIndex(of: student), list.indices.contains(i + by) else { return }
        studentId = list[i + by].id
    }

    // MARK: Changes (each saves straight away)

    private func edit(_ change: (inout ItemResponse) -> Void) { store.edit(ctx, student.id, item.id, change) }

    /// Save the score, then on to the next answer still waiting.
    private func give(_ p: Double) {
        edit { $0.points = p }
        advance(saying: "\(ctx.label(student, on: item.id)) · \(pointsPhrase(p))")
    }

    private func choose(_ k: Int) {
        edit { $0.choose(k, on: item) }
        advance(saying: "\(ctx.label(student, on: item.id)) · \(optionLetter(item, k))")
    }

    private func chooseBlank() {
        edit { $0.choose(nil, on: item) }
        advance(saying: "\(ctx.label(student, on: item.id)) · blank")
    }

    private func nextStudent() {
        advance(saying: nil)
    }

    /// On to the next answer still waiting. After the last one it stays put: the main
    /// button now says what's next (the next question, or the results).
    private func advance(saying text: String?) {
        focus.wrappedValue = .grader
        if let next = ctx.nextWaiting(after: student.id, on: item, in: store.library) {
            studentId = next.id
            if let text { say(GradeToast(text: "✓ " + text)) }
        }
    }

    private func setLevel(_ ci: Int, _ k: Int) {
        guard item.rubric.indices.contains(ci) else { return }
        let c = item.rubric[ci]
        // Clicking the chosen level again clears it.
        let value: Double? = c.level(for: response?.rubricPoints[c.id]) == k ? nil : c.levelPoints[k]
        edit { $0.score(c.id, value, on: item) }
        criterion = ci
        if value != nil, let nextOpen = item.rubric.indices.first(where: { $0 > ci && response?.rubricPoints[item.rubric[$0].id] == nil }) {
            criterion = nextOpen
        }
    }
}
