import SwiftUI
import DashCardsCore

/// Steps 2 and 3 of grading: one written question across the whole class.
///
/// - One-point written answers (and every fill in the blank) are a grid of the
///   class's answers: click the wrong ones, then mark the rest right.
/// - Bigger answers go one student at a time, as text to mark up beside the
///   scan: click a score and the next student's answer comes up.
/// - Rubric essays: a level for each criterion, then Next student.
/// - A bubbled question (opened from Results): pick the letter they meant.
///
/// When a question has nothing left, the main button goes to the next question
/// with answers waiting, or to Results after the last. Every score saves as it's given.
struct GradeByQuestionView: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    /// The questions to move between (the written ones, in grading order).
    let questionList: [TestItem]
    @Binding var itemId: UUID?
    @Binding var studentId: UUID?
    let seeResults: () -> Void

    enum Focus: Hashable { case grader, comment }
    enum Mode { case grid, points, rubric, bubbles }

    @FocusState private var focus: Focus?
    @State private var toast: GradeToast?
    @State private var paper: MarkSheetTarget?
    @State private var showKeys = false
    /// Questions switched between the grid and one at a time, this session.
    @State private var gridChoice: [UUID: Bool] = [:]

    private var item: TestItem? { ctx.test.items.first { $0.id == itemId } ?? questionList.first ?? ctx.test.items.first }

    private func mode(_ item: TestItem) -> Mode {
        if item.kind.isBubbled { return .bubbles }
        if !item.rubric.isEmpty { return .rubric }
        return (gridChoice[item.id] ?? Self.gridByDefault(item)) ? .grid : .points
    }

    /// Right-or-wrong answers: fill in the blank, and anything worth a point.
    static func gridByDefault(_ item: TestItem) -> Bool { item.kind == .fillInBlank || item.points <= 1 }

    var body: some View {
        GeometryReader { geo in
            if let item, !ctx.students.isEmpty {
                let m = mode(item)
                VStack(spacing: 0) {
                    header(item, mode: m)
                    Divider().overlay(Theme.line)
                    content(item, mode: m, compact: geo.size.width < 720)
                }
            } else {
                ContentUnavailableView(ctx.test.items.isEmpty ? "This test has no questions yet" : ctx.isCourse ? "No students in this course yet" : "No students in this class yet",
                                       systemImage: "doc.text")
            }
        }
        .background(Theme.canvas)
        .overlay(alignment: .bottom) { toastView }
        .onKeyPress(phases: .down) { press in
            // Reached when the grid or the grader doesn't use the key.
            guard focus == .grader, !press.modifiers.contains(.command) else { return .ignored }
            switch press.characters {
            case "[": moveQuestion(-1)
            case "]": moveQuestion(1)
            case "?", "/": showKeys.toggle()
            default: return .ignored
            }
            return .handled
        }
        .markSheetPresenter($paper)
        .onAppear {
            if itemId == nil { itemId = (ctx.nextWaitingQuestion(in: questionList, after: nil, in: store.library) ?? questionList.first)?.id }
            pickStudent()
            focus = .grader
        }
        .onChange(of: itemId) { pickStudent() }
        .onChange(of: studentId) { if studentId == nil { pickStudent() } }
        .task(id: toast?.id) {
            guard let t = toast else { return }
            try? await Task.sleep(for: .seconds(t.undo == nil ? 1.8 : 6))
            if toast?.id == t.id { withAnimation(.easeOut(duration: 0.2)) { toast = nil } }
        }
    }

    @ViewBuilder private func content(_ item: TestItem, mode m: Mode, compact: Bool) -> some View {
        let next = finish(after: item)
        if m == .grid {
            AnswerGrid(ctx: ctx, item: item, compact: compact, focus: $focus, studentId: $studentId,
                       say: say, finish: next,
                       showPaper: { show(paperOf: $0) },
                       oneAtATime: { gridChoice[item.id] = false })
                .id(item.id)
        } else if let student = ctx.students.first(where: { $0.id == studentId }) ?? ctx.students(on: item.id).first {
            OneAnswerGrader(ctx: ctx, item: item, mode: m, student: student, compact: compact, focus: $focus, studentId: $studentId,
                            say: say, finish: next,
                            showPaper: { show(paperOf: student) },
                            asGrid: m == .points ? { gridChoice[item.id] = true } : nil)
                .id(item.id)
        }
    }

    // MARK: Header

    private func header(_ item: TestItem, mode m: Mode) -> some View {
        let accepted = item.acceptedAnswers.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                questionNav(item)
                ViewThatFits(in: .horizontal) {
                    Text("\(item.kind.name) · \(pointsPhrase(item.points))")
                    Text(pointsPhrase(item.points))
                    Color.clear.frame(width: 0, height: 0)
                }
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit().lineLimit(1)
                Spacer(minLength: 0)
                Button { showKeys.toggle() } label: {
                    Image(systemName: "keyboard").font(.system(size: 14)).frame(width: 28, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.textFaint)
                .help("Keyboard shortcuts (?)")
                .accessibilityLabel("Keyboard shortcuts")
                .popover(isPresented: $showKeys, arrowEdge: .bottom) { KeyHelp(rows: keyRows(m, item)) }
            }
            HStack(alignment: .top, spacing: 12) {
                ExpandablePrompt(text: item.prompt.isEmpty ? "No question text" : item.prompt, lines: 2)
                    .id(item.id)
                if let img = item.image { QuestionImageThumb(image: img, side: 64) }
            }
            if !item.kind.isBubbled, !accepted.isEmpty {
                (Text(item.kind == .shortAnswer ? "Key points  " : "Key  ").fontWeight(.semibold) + Text(accepted.joined(separator: " · ")))
                    .font(.system(size: 13)).foregroundStyle(Theme.textMuted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                progress(item)
                Spacer(minLength: 8)
                if m != .grid, let s = ctx.students.first(where: { $0.id == studentId }) ?? ctx.students(on: item.id).first {
                    studentNav(s, on: item)
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.window)
    }

    private func questionNav(_ item: TestItem) -> some View {
        let lib = store.library
        let list = questions
        return HStack(spacing: 2) {
            Button { moveQuestion(-1) } label: { Image(systemName: "chevron.left").frame(width: 22, height: 24).contentShape(Rectangle()) }
                .disabled(list.first?.id == item.id)
                .help("Previous question ([)").accessibilityLabel("Previous question")
            Menu {
                ForEach(list) { it in
                    let n = ctx.number(of: it.id)
                    let left = ctx.students.filter { ctx.waiting($0.id, on: it, in: lib) }.count
                    let label = it.kind.isBubbled
                        ? "\(n). \(it.kind.name) · bubbles to check"
                        : "\(n). \(it.kind.name) · " + (left == 0 ? "✓ all graded" : "\(left) to grade")
                    Button(label) { go(to: it) }
                }
            } label: {
                Text("Question \(ctx.number(of: item.id)) of \(ctx.test.items.count)")
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Go to a question")
            Button { moveQuestion(1) } label: { Image(systemName: "chevron.right").frame(width: 22, height: 24).contentShape(Rectangle()) }
                .disabled(list.last?.id == item.id)
                .help("Next question (])").accessibilityLabel("Next question")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Theme.text)
        .fixedSize()
    }

    @ViewBuilder private func progress(_ item: TestItem) -> some View {
        let lib = store.library
        let n = ctx.students.count
        if item.kind.isBubbled {
            let left = ctx.students.filter { ctx.waiting($0.id, on: item, in: lib) }.count
            Text(left == 0 ? "✓ Nothing to check" : "\(left) to check")
                .font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(left == 0 ? Theme.right : Theme.textMuted)
        } else {
            let answers = ctx.students.filter { e in
                ctx.response(e.id, item.id, in: lib).map { $0.points != nil || $0.image != nil || $0.transcript != nil } ?? false
            }
            let n = answers.count
            let done = answers.filter { ctx.response($0.id, item.id, in: lib)?.points != nil }.count
            HStack(spacing: 10) {
                Text(done == n ? "✓ All \(n) graded" : "\(done) of \(n) graded")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize()
                    .foregroundStyle(done == n ? Theme.right : Theme.textMuted)
                ViewThatFits(in: .horizontal) {
                    ProgressLine(fraction: n == 0 ? 0 : Double(done) / Double(n), done: done == n).frame(width: 180)
                    ProgressLine(fraction: n == 0 ? 0 : Double(done) / Double(n), done: done == n).frame(width: 80)
                    Color.clear.frame(width: 0, height: 0)
                }
            }
        }
    }

    private func studentNav(_ s: Enrollment, on item: TestItem) -> some View {
        let list = ctx.students(on: item.id)
        let i = (list.firstIndex(of: s) ?? 0) + 1
        return HStack(spacing: 2) {
            Button { stepStudent(-1) } label: { Image(systemName: "chevron.left").frame(width: 22, height: 24).contentShape(Rectangle()) }
                .help("Previous student (←)").accessibilityLabel("Previous student")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    if !ctx.anonymous { CardChip(number: s.card) }
                    Text(ctx.position(s, on: item.id))
                }
                Text(ctx.label(s, on: item.id))
                Text("\(i) of \(list.count)")
                Text("\(i)/\(list.count)")
            }
            .font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1)
            Button { stepStudent(1) } label: { Image(systemName: "chevron.right").frame(width: 22, height: 24).contentShape(Rectangle()) }
                .help("Next student (→)").accessibilityLabel("Next student")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Theme.text)
        .layoutPriority(-1)
    }

    // MARK: Moving around

    /// The questions to move between, plus the one on screen if it isn't one of them (a bubble opened from Results).
    private var questions: [TestItem] {
        let q = questionList
        guard let item, !q.contains(where: { $0.id == item.id }) else { return q }
        return ctx.test.items.filter { it in it.id == item.id || q.contains { $0.id == it.id } }
    }

    /// Once this question has nothing left: the next question with answers waiting, or the results.
    private func finish(after item: TestItem) -> FinishAction {
        if let next = ctx.nextWaitingQuestion(in: questionList, after: item.id, in: store.library) {
            return FinishAction(label: "Next question →") { go(to: next) }
        }
        return FinishAction(label: "See results →", action: seeResults)
    }

    private func pickStudent() {
        guard let item else { return }
        if let id = studentId, ctx.students.contains(where: { $0.id == id }) { return }
        studentId = (ctx.nextWaiting(after: nil, on: item, in: store.library) ?? ctx.students(on: item.id).first)?.id
    }

    private func moveQuestion(_ by: Int) {
        let list = questions
        guard let item, let i = list.firstIndex(where: { $0.id == item.id }) else { return }
        if list.indices.contains(i + by) { go(to: list[i + by]) }
    }

    private func go(to it: TestItem) {
        itemId = it.id
        studentId = (ctx.nextWaiting(after: nil, on: it, in: store.library) ?? ctx.students(on: it.id).first)?.id
        focus = .grader
    }

    private func stepStudent(_ by: Int) {
        guard let item else { return }
        let list = ctx.students(on: item.id)
        guard let i = list.firstIndex(where: { $0.id == studentId }) ?? (list.isEmpty ? nil : 0) else { return }
        if list.indices.contains(i + by) { studentId = list[i + by].id }
        focus = .grader
    }

    private func show(paperOf e: Enrollment) {
        paper = MarkSheetTarget(testId: ctx.test.id, enrollmentId: e.id, label: ctx.anonymous ? item.map { ctx.label(e, on: $0.id) } ?? ctx.label(e) : nil)
    }

    private func say(_ t: GradeToast) { withAnimation(.easeOut(duration: 0.15)) { toast = t } }

    // MARK: Toast

    @ViewBuilder private var toastView: some View {
        if let t = toast {
            HStack(spacing: 12) {
                Text(t.text).font(.system(size: 13, weight: .medium)).lineLimit(1)
                if let undo = t.undo {
                    Button("Undo") { undo(); toast = nil }
                        .buttonStyle(.borderless).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accentText)
                }
            }
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(Capsule().fill(Theme.accentSoft))
            .overlay(Capsule().strokeBorder(Theme.accentLine))
            .padding(.bottom, 16)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .id(t.id)
        }
    }

    // MARK: Keys

    private func keyRows(_ m: Mode, _ item: TestItem) -> [(String, String)] {
        let common = [("[  ]", "Previous / next question"), ("?", "These shortcuts")]
        switch m {
        case .grid:
            return [("← → ↑ ↓", "Move between answers"), ("Space", "Right ↔ wrong"), ("1 / 0", "Right / wrong, then the next"),
                    ("Return", "Mark the rest right"), ("C", "Reason / feedback"), ("L", "Flag for a second look")] + common
        case .points:
            return [("0–9", "Give points and go to the next"), ("⌥ 0–9", "Add a half"), ("← →", "Previous / next student"),
                    ("Return", "Next ungraded student"), ("C", "Reason / feedback"), ("L", "Flag for a second look"), ("M", "Model answer"),
                    ("⌥⌘M", "Comment on the selected words"), ("⌥⌘K", "Correct the selected words"), ("⌘+  ⌘−", "Zoom")] + common
        case .rubric:
            return [("1–\(item.rubric.map(\.levelPoints.count).max() ?? 4)", "Level for the highlighted criterion"),
                    ("↑ ↓  Tab", "Highlight a criterion"), ("F / Z", "Full marks / zero"), ("Return", "Next student"),
                    ("← →", "Previous / next student"), ("C", "Reason / feedback"), ("L", "Flag"), ("M", "Model answer"),
                    ("⌥⌘M", "Comment on the selected words"), ("⌥⌘K", "Correct the selected words"), ("⌘+  ⌘−", "Zoom")] + common
        case .bubbles:
            return [("1–\(item.options.count)", "Pick the letter they meant"), ("0", "Blank"), ("← →", "Previous / next student"), ("L", "Flag")] + common
        }
    }
}

/// A short confirmation at the bottom of the grading screen, sometimes with Undo.
struct GradeToast: Identifiable {
    let id = UUID()
    var text: String
    var undo: (() -> Void)?
}

/// A thin progress bar.
struct ProgressLine: View {
    let fraction: Double
    var done = false
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line)
                Capsule().fill(done ? Theme.right : Theme.accent).frame(width: geo.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

private struct KeyHelp: View {
    let rows: [(String, String)]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Keyboard shortcuts").font(.system(size: 13, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(rows.indices, id: \.self) { i in
                    GridRow {
                        Text(rows[i].0).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text)
                            .gridColumnAlignment(.trailing)
                        Text(rows[i].1).font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
    }
}

// MARK: - Comments

/// The comment for one answer, with this question's saved comments as one-click chips.
struct CommentEditor: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    let item: TestItem
    let studentId: UUID
    var focus: FocusState<GradeByQuestionView.Focus?>.Binding
    @State private var bank: [String] = []

    var body: some View {
        let comment = ctx.response(studentId, item.id, in: store.library)?.comment ?? ""
        let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 8) {
            TextField("Why this score, or a note for the student (optional)", text: Binding(get: { comment }, set: { v in edit { $0.comment = v.isEmpty ? nil : v } }),
                      axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...6)
                .focused(focus, equals: .comment)
                .onSubmit { focus.wrappedValue = .grader }
                .onKeyPress(.escape) { focus.wrappedValue = .grader; return .handled }
            if !bank.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(bank, id: \.self) { saved in
                        Button { insert(saved, into: comment) } label: {
                            Text(saved).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                                .frame(maxWidth: 240, alignment: .leading)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(Theme.canvas))
                                .overlay(Capsule().strokeBorder(Theme.line))
                        }
                        .buttonStyle(.plain)
                        .help("Add to the comment")
                        .contextMenu { Button("Remove from saved comments", role: .destructive) { removeFromBank(saved) } }
                    }
                }
            }
            if !trimmed.isEmpty && !bank.contains(trimmed) {
                Button { addToBank(trimmed) } label: { Label("Save for other students", systemImage: "plus") }
                    .buttonStyle(.borderless).foregroundStyle(Theme.accentText).font(.system(size: 12))
            }
        }
        .onAppear { bank = UserDefaults.standard.stringArray(forKey: bankKey) ?? [] }
    }

    private func edit(_ change: (inout ItemResponse) -> Void) { store.edit(ctx, studentId, item.id, change) }

    private func insert(_ saved: String, into comment: String) {
        let joined = comment.isEmpty ? saved : comment + (comment.hasSuffix(" ") || comment.hasSuffix("\n") ? "" : " ") + saved
        edit { $0.comment = joined }
    }

    // Saved comments: per question, kept on this device.
    private var bankKey: String { "testCommentBank.\(item.id.uuidString)" }

    private func addToBank(_ s: String) {
        bank.append(s)
        UserDefaults.standard.set(bank, forKey: bankKey)
    }

    private func removeFromBank(_ s: String) {
        bank.removeAll { $0 == s }
        UserDefaults.standard.set(bank, forKey: bankKey)
    }
}

/// The comment editor in a sheet, for an answer in the grid.
struct CommentSheet: View {
    @Environment(\.dismiss) private var dismiss
    let ctx: GradingContext
    let item: TestItem
    let student: Enrollment
    @FocusState private var focus: GradeByQuestionView.Focus?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reason / feedback · \(ctx.label(student, on: item.id))").font(.system(size: 15, weight: .semibold))
            CommentEditor(ctx: ctx, item: item, studentId: student.id, focus: $focus)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 380, idealWidth: 440)
        .onAppear { focus = .comment }
    }
}

// MARK: - Images

/// A scanned answer, fit to the width and zoomable (pinch, or ⌘+ ⌘− in the grader).
struct AnswerImage: View {
    let url: URL
    let zoom: CGFloat
    @State private var image: Image?
    private var naturalWidth: CGFloat { ScanImageCache.pixelWidth(url).map { CGFloat($0) / 2 } ?? 600 }

    init(url: URL, zoom: CGFloat) {
        self.url = url
        self.zoom = zoom
        _image = State(initialValue: ScanImageCache.cached(url))
    }

    var body: some View {
        GeometryReader { geo in
            // Fit the width, but no more than about four times the scan's own size (a one-word answer stays sane).
            let w = min(max(100, geo.size.width - 32), naturalWidth * 4) * zoom
            ScrollView([.horizontal, .vertical]) {
                Group {
                    if let image {
                        image.resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            .background(Color.white)
                            .overlay(Rectangle().strokeBorder(Theme.line))
                    } else {
                        ProgressView().frame(height: 120)
                    }
                }
                .frame(width: w)
                .padding(16)
                .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .top)
            }
        }
        .task(id: url) { image = await ScanImageCache.load(url) }
        .accessibilityLabel("The student's written answer")
    }
}

/// A small scanned answer for the grid: the whole cut-out, on white, decoded small (and only once it scrolls into view).
struct AnswerThumb: View {
    let url: URL
    @State private var image: Image?

    init(url: URL) {
        self.url = url
        _image = State(initialValue: ScanImageCache.cachedThumbnail(url))
    }

    var body: some View {
        ZStack {
            Color.white
            if let image {
                image.resizable().interpolation(.high).aspectRatio(contentMode: .fit).padding(4)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: url) { if image == nil { image = await ScanImageCache.thumbnail(url) } }
        .accessibilityHidden(true)
    }
}
