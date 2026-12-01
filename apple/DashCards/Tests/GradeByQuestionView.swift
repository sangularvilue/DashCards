import SwiftUI
import DashCardsCore

/// The fast path: one question across the whole class. The student's scanned
/// answer fills the middle; scores, rubric, comments and the flag are on the
/// right; the keyboard does the rest (see `handle`).
struct GradeByQuestionView: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    @Binding var itemId: UUID?
    @Binding var studentId: UUID?

    enum Focus: Hashable { case grader, comment }
    @FocusState private var focus: Focus?
    /// The rubric criterion that number keys score.
    @State private var criterion = 0
    @State private var zoom: CGFloat = 1
    @State private var pinchStart: CGFloat?
    @State private var showKey = true
    @State private var lastDigit: (value: Int, at: Date)?
    @State private var bank: [String] = []
    @State private var notice: String?
    @State private var paper: MarkSheetTarget?

    private var item: TestItem? { ctx.test.items.first { $0.id == itemId } ?? ctx.test.items.first }
    private var student: Enrollment? { ctx.students.first { $0.id == studentId } ?? ctx.students.first }

    var body: some View {
        GeometryReader { geo in
            if let item, let student {
                let r = store.library.submission(test: ctx.test.id, enrollment: student.id)?.responses[item.id]
                layout(item: item, student: student, response: r, width: geo.size.width)
            } else {
                ContentUnavailableView(ctx.test.items.isEmpty ? "This test has no questions yet" : "No students in this class yet",
                                       systemImage: "doc.text")
            }
        }
        .focusable()
        .focused($focus, equals: .grader)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { handle($0) }
        .markSheetPresenter($paper)
        .onAppear {
            if itemId == nil { itemId = ctx.firstItemToGrade(for: nil) }
            if studentId == nil { studentId = student?.id }
            loadBank()
            focus = .grader
        }
        .onChange(of: itemId) {
            criterion = 0
            notice = nil
            loadBank()
        }
        .onChange(of: studentId) {
            criterion = 0
            lastDigit = nil
        }
    }

    // MARK: Layout

    @ViewBuilder private func layout(item: TestItem, student: Enrollment, response r: ItemResponse?, width: CGFloat) -> some View {
        if width < 720 {
            // iPhone, or a narrow iPad window: one column.
            ScrollView {
                VStack(spacing: 0) {
                    questionHeader(item, picker: true)
                    studentBar(item: item, student: student, response: r)
                    answerArea(item: item, response: r).frame(height: 380)
                    Divider().overlay(Theme.line)
                    scoringPanel(item: item, student: student, response: r)
                }
            }
        } else {
            HStack(spacing: 0) {
                if width >= 1020 {
                    questionList.frame(width: 220)
                    Divider().overlay(Theme.line)
                }
                VStack(spacing: 0) {
                    questionHeader(item, picker: width < 1020)
                    studentBar(item: item, student: student, response: r)
                    HStack(spacing: 0) {
                        answerArea(item: item, response: r)
                        if showKey, let model = item.modelAnswer, !model.isEmpty, !item.kind.isBubbled {
                            Divider().overlay(Theme.line)
                            modelPanel(model).frame(width: width >= 1200 ? 280 : 220)
                        }
                    }
                }
                Divider().overlay(Theme.line)
                ScrollView { scoringPanel(item: item, student: student, response: r) }
                    .frame(width: 310)
                    .background(Theme.window)
            }
        }
    }

    private var questionList: some View {
        let lib = store.library
        let subs = ctx.students.compactMap { lib.submission(test: ctx.test.id, enrollment: $0.id) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel("Questions").padding(.horizontal, 8).padding(.bottom, 4)
                ForEach(Array(ctx.test.items.enumerated()), id: \.element.id) { i, it in
                    let selected = it.id == item?.id
                    let done = TestResults.gradedCount(it, in: subs)
                    Button { itemId = it.id; focus = .grader } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(i + 1)").font(.system(size: 13, weight: .bold)).monospacedDigit().frame(width: 20, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(it.kind.name).font(.system(size: 13, weight: selected ? .semibold : .regular))
                                Text("\(done) of \(ctx.students.count) graded")
                                    .font(.system(size: 11)).monospacedDigit()
                                    .foregroundStyle(done == ctx.students.count && done > 0 ? Theme.right : Theme.textFaint)
                            }
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(selected ? Theme.accentText : Theme.text)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(selected ? Theme.accentSoft : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Text("[ and ] change question").font(.system(size: 11)).foregroundStyle(Theme.textFaint).padding(8)
            }
            .padding(10)
        }
        .background(Theme.sidebar)
    }

    private func questionHeader(_ item: TestItem, picker: Bool) -> some View {
        let n = ctx.number(of: item.id)
        let accepted = item.acceptedAnswers.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if picker {
                    Menu {
                        ForEach(Array(ctx.test.items.enumerated()), id: \.element.id) { i, it in
                            Button("\(i + 1). \(it.kind.name)") { itemId = it.id }
                        }
                    } label: { Text("Question \(n) of \(ctx.test.items.count)") }
                        .fixedSize()
                } else {
                    Text("Question \(n) of \(ctx.test.items.count)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textMuted)
                }
                Text("· \(item.kind.name) · \(formatPoints(item.points)) point\(item.points == 1 ? "" : "s")")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
                Spacer()
            }
            Text(item.prompt.isEmpty ? "No question text" : item.prompt)
                .font(.system(size: 17, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(5)
            if !accepted.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.kind == .shortAnswer ? "Accept / key points:" : "Accept:").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textMuted)
                    Text(accepted.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(Theme.text)
                }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.window)
    }

    private func studentBar(item: TestItem, student: Enrollment, response r: ItemResponse?) -> some View {
        let subs = ctx.students.compactMap { store.library.submission(test: ctx.test.id, enrollment: $0.id) }
        let done = TestResults.gradedCount(item, in: subs)
        return HStack(spacing: 10) {
            Button { step(-1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(SecondaryButtonStyle()).accessibilityLabel("Previous student").help("Previous student (← or J)")
            if !ctx.anonymous { CardChip(number: student.card) }
            Text(ctx.position(student)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            Button { step(1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(SecondaryButtonStyle()).accessibilityLabel("Next student").help("Next student (→ or K)")
            if r?.points != nil {
                Text("✓ Graded").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.right)
            }
            if r?.flagged == true {
                Text("⚑ Flagged").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.wrong)
            }
            if let notice {
                Text(notice).font(.system(size: 12)).foregroundStyle(Theme.accentText).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text("\(done) of \(ctx.students.count) graded").font(.system(size: 12)).foregroundStyle(Theme.textMuted).monospacedDigit()
            ShowPaperButton { paper = MarkSheetTarget(testId: ctx.test.id, enrollmentId: student.id, label: ctx.anonymous ? ctx.label(student) : nil) }
            if !item.kind.isBubbled, r?.image != nil {
                zoomControls
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Theme.canvas)
        .overlay(alignment: .bottom) { Divider().overlay(Theme.line) }
    }

    private var zoomControls: some View {
        HStack(spacing: 2) {
            Button { setZoom(zoom / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                .accessibilityLabel("Zoom out").help("Zoom out (-)")
            Button { setZoom(1) } label: { Text("\(Int((zoom * 100).rounded()))%").monospacedDigit().frame(minWidth: 40) }
                .help("Fit")
            Button { setZoom(zoom * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                .accessibilityLabel("Zoom in").help("Zoom in (=)")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 12))
        .foregroundStyle(Theme.textMuted)
    }

    private func setZoom(_ z: CGFloat) { zoom = min(4, max(1, z)) }

    // MARK: The answer

    @ViewBuilder private func answerArea(item: TestItem, response r: ItemResponse?) -> some View {
        Group {
            if item.kind.isBubbled {
                bubbleAnswer(item: item, response: r)
            } else if let rel = r?.image {
                let url = TestScanStore.url(for: rel)
                if FileManager.default.fileExists(atPath: url.path) {
                    AnswerImage(url: url, zoom: zoom)
                        .gesture(MagnifyGesture()
                            .onChanged { v in
                                if pinchStart == nil { pinchStart = zoom }
                                setZoom((pinchStart ?? 1) * v.magnification)
                            }
                            .onEnded { _ in pinchStart = nil })
                } else {
                    missing("The scan is on another device",
                            "Scanned answers stay on the device that scanned them. Grade there, or give a score by hand on the right.")
                }
            } else {
                missing("Not scanned yet", "Scan this student's test, or give a score by hand on the right.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
        .contentShape(Rectangle())
        .onTapGesture { focus = .grader }
    }

    private func missing(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.viewfinder").font(.system(size: 30)).foregroundStyle(Theme.textFaint)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(detail).font(.system(size: 13)).foregroundStyle(Theme.textMuted).multilineTextAlignment(.center).frame(maxWidth: 340)
        }
        .padding(24)
    }

    private func bubbleAnswer(item: TestItem, response r: ItemResponse?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if r == nil {
                Text("Not scanned yet. Pick the letter they chose to score it by hand.").font(.system(size: 13)).foregroundStyle(Theme.textMuted)
            } else if r?.needsReview == true {
                Text("The scanner wasn't sure (two filled, or a faint mark). Pick the letter they meant.")
                    .font(.system(size: 13)).foregroundStyle(Theme.wrong)
            } else {
                Text(r?.choice == nil ? "Read as blank." : "Read from the bubbles. Click another letter to change it.")
                    .font(.system(size: 13)).foregroundStyle(Theme.textMuted)
            }
            ForEach(item.options.indices, id: \.self) { k in
                let chosen = r?.choice == k
                Button { choose(k) } label: {
                    HStack(spacing: 12) {
                        LetterTile(letter: optionLetter(item, k), size: 30)
                        Text(item.options[k]).font(.system(size: 15, weight: chosen ? .semibold : .regular))
                        if item.correct == k { Text("✓ key").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.right) }
                        Spacer()
                        if chosen { Text("Their answer").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accentText) }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(chosen ? Theme.accentSoft : Theme.window))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(chosen ? Theme.accentLine : Theme.line))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text("Keys 1–\(item.options.count) pick a letter. Points follow the key.").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
        }
        .padding(24)
        .frame(maxWidth: 560, maxHeight: .infinity, alignment: .top)
    }

    private func modelPanel(_ model: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionLabel("Model answer")
                    Spacer()
                    Button { showKey = false } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).foregroundStyle(Theme.textFaint).accessibilityLabel("Hide model answer").help("Hide (M)")
                }
                Text(model).font(.system(size: 13)).foregroundStyle(Theme.text).textSelection(.enabled)
            }
            .padding(16)
        }
        .background(Theme.window)
    }

    // MARK: Scoring

    private func scoringPanel(item: TestItem, student: Enrollment, response r: ItemResponse?) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            scoreHeader(item: item, response: r)
            if item.kind.isBubbled {
                Text("Bubbles score themselves against the key. Change their letter on the left if the scanner misread it.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            } else if !item.rubric.isEmpty {
                rubricPanel(item: item, response: r)
            } else {
                pointsPanel(item: item, response: r)
            }
            if !item.kind.isBubbled {
                commentBox(item: item, response: r)
            }
            Toggle(isOn: Binding(get: { r?.flagged ?? false }, set: { v in edit { $0.flagged = v } })) {
                Text("Flag for a second look (L)").font(.system(size: 13))
            }
            #if os(macOS)
            .toggleStyle(.checkbox)
            #endif
            if !item.kind.isBubbled, item.modelAnswer?.isEmpty == false, !showKey {
                Button("Show the model answer (M)") { showKey = true }.buttonStyle(.borderless).foregroundStyle(Theme.accentText).font(.system(size: 12))
            }
            VStack(spacing: 6) {
                Button("Save and next") { saveAndNext() }
                    .buttonStyle(PrimaryButtonStyle())
                Text("↩ · scores save as you give them").font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
            shortcutHelp(item)
        }
        .padding(18)
    }

    private func scoreHeader(item: TestItem, response r: ItemResponse?) -> some View {
        let shown: Double? = r?.points ?? (item.rubric.isEmpty || r?.rubricPoints.isEmpty != false ? nil : r?.rubricSoFar)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(shown.map(formatPoints) ?? "–").font(Theme.display(40)).monospacedDigit()
            Text("/ \(formatPoints(item.points))").font(Theme.display(20, weight: .medium)).foregroundStyle(Theme.textFaint).monospacedDigit()
            Spacer()
            Text(r?.points != nil ? "Graded" : (shown != nil ? "In progress" : "Not graded"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(r?.points != nil ? Theme.right : Theme.textFaint)
        }
        .accessibilityElement(children: .combine)
    }

    private func pointsPanel(item: TestItem, response r: ItemResponse?) -> some View {
        let maxWhole = Int(item.points.rounded(.down))
        return VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Points")
            if maxWhole <= 20 {
                FlowLayout(spacing: 6) {
                    ForEach(0...max(0, maxWhole), id: \.self) { p in
                        let selected = r?.points.map { Int($0.rounded(.down)) == p } ?? false
                        Button { setPoints(Double(p)) } label: {
                            Text("\(p)").font(.system(size: 14, weight: .semibold)).monospacedDigit()
                                .frame(width: 36, height: 32)
                                .foregroundStyle(selected ? .white : Theme.text)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Theme.accent : Theme.window))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(selected ? Theme.accent : Theme.lineStrong))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(p) points")
                    }
                }
            }
            HStack(spacing: 8) {
                Stepper(value: Binding(get: { r?.points ?? 0 }, set: { setPoints(min(item.points, max(0, $0))) }), in: 0...max(item.points, 0.5), step: 0.5) {
                    Text("½ steps").font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                }
                .fixedSize()
                Spacer()
                Button("Zero (Z)") { scoreAll(full: false) }.buttonStyle(SecondaryButtonStyle())
                Button("Full (F)") { scoreAll(full: true) }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func rubricPanel(item: TestItem, response r: ItemResponse?) -> some View {
        let scored = item.rubric.filter { r?.rubricPoints[$0.id] != nil }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel("Rubric")
                Spacer()
                Text("\(scored) of \(item.rubric.count) scored").font(.system(size: 11)).foregroundStyle(Theme.textFaint).monospacedDigit()
            }
            ForEach(Array(item.rubric.enumerated()), id: \.element.id) { ci, c in
                let given = r?.rubricPoints[c.id]
                let level = c.level(for: given)
                let focused = ci == criterion
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(c.name.isEmpty ? "Criterion \(ci + 1)" : c.name).font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text("\(given.map(formatPoints) ?? "–") / \(formatPoints(c.maxPoints))").font(.system(size: 12, weight: .medium)).monospacedDigit()
                    }
                    if !c.description.isEmpty {
                        Text(c.description).font(.system(size: 11)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                    }
                    FlowLayout(spacing: 5) {
                        ForEach(c.levelPoints.indices, id: \.self) { k in
                            let on = level == k
                            Button { setLevel(ci, k) } label: {
                                Text(c.levelNames.isEmpty ? formatPoints(c.levelPoints[k]) : "\(k + 1) \(c.levelLabel(k)) · \(formatPoints(c.levelPoints[k]))")
                                    .font(.system(size: 12, weight: on ? .semibold : .regular)).monospacedDigit()
                                    .padding(.horizontal, 8).frame(minWidth: 30, minHeight: 26)
                                    .foregroundStyle(on ? .white : Theme.text)
                                    .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(on ? Theme.accent : Theme.window))
                                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).strokeBorder(on ? Theme.accent : Theme.lineStrong))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(focused ? Theme.accentSoft : Theme.canvas))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(focused ? Theme.accentLine : Theme.line))
                .contentShape(Rectangle())
                .onTapGesture { criterion = ci; focus = .grader }
            }
            HStack {
                Text("Total \(formatPoints(r?.rubricSoFar ?? 0)) / \(formatPoints(item.rubricTotal))")
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                Spacer()
                Button("Zero (Z)") { scoreAll(full: false) }.buttonStyle(SecondaryButtonStyle())
                Button("Full (F)") { scoreAll(full: true) }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func commentBox(item: TestItem, response r: ItemResponse?) -> some View {
        let comment = r?.comment ?? ""
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Comment for the student")
            TextField("Printed on their results sheet (C)", text: Binding(get: { comment }, set: { v in edit { $0.comment = v.isEmpty ? nil : v } }),
                      axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...6)
                .focused($focus, equals: .comment)
                .onSubmit { focus = .grader }
                .onKeyPress(.escape) { focus = .grader; return .handled }
            if !bank.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(bank, id: \.self) { saved in
                        Button { insert(saved, into: comment) } label: {
                            Text(saved).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                                .frame(maxWidth: 260, alignment: .leading)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(Theme.canvas))
                                .overlay(Capsule().strokeBorder(Theme.line))
                        }
                        .buttonStyle(.plain)
                        .help("Add to the comment")
                        .contextMenu { Button("Remove from the comment bank", role: .destructive) { removeFromBank(saved) } }
                    }
                }
            }
            let trimmed = comment.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !bank.contains(trimmed) {
                Button { addToBank(trimmed) } label: { Label("Save to this question's comment bank", systemImage: "plus") }
                    .buttonStyle(.borderless).foregroundStyle(Theme.accentText).font(.system(size: 12))
            } else if bank.isEmpty {
                Text("Comments you save here can be added to any student's answer with one click.")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func shortcutHelp(_ item: TestItem) -> some View {
        let lines: [String] = if item.kind.isBubbled {
            ["1–\(item.options.count) letter", "← → or J K student", "[ ] question", "L flag"]
        } else if !item.rubric.isEmpty {
            ["1–n level of the highlighted criterion", "Tab / ⇧Tab criterion", "F full · Z zero", "← → or J K student", "↩ next",
             "C comment · Esc back", "L flag · M model answer", "= − zoom · [ ] question"]
        } else {
            ["0–9 points (type 1 2 for 12)", "⌥ + number, or . adds ½", "F full · Z zero", "← → or J K student", "↩ next",
             "C comment · Esc back", "L flag · M model answer", "= − zoom · [ ] question"]
        }
        return VStack(alignment: .leading, spacing: 3) {
            SectionLabel("Keys")
            ForEach(lines, id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(Theme.textFaint) }
        }
    }

    // MARK: Keyboard

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        guard focus == .grader, let item else { return .ignored }
        if press.modifiers.contains(.command) || press.modifiers.contains(.control) { return .ignored }
        let hasRubric = !item.rubric.isEmpty && !item.kind.isBubbled
        switch press.key {
        case .leftArrow: step(-1); return .handled
        case .rightArrow: step(1); return .handled
        case .return: saveAndNext(); return .handled
        case .tab where hasRubric:
            moveCriterion(press.modifiers.contains(.shift) ? -1 : 1, in: item); return .handled
        case .upArrow where hasRubric: moveCriterion(-1, in: item); return .handled
        case .downArrow where hasRubric: moveCriterion(1, in: item); return .handled
        default: break
        }
        if press.characters == "\u{19}", hasRubric { moveCriterion(-1, in: item); return .handled } // ⇧Tab
        let key = press.key.character.lowercased().first ?? " "
        if let d = key.wholeNumberValue {
            if item.kind.isBubbled {
                if d >= 1 && d <= item.options.count { choose(d - 1) }
            } else if hasRubric {
                rubricKey(d, in: item)
            } else {
                pointsKey(d, half: press.modifiers.contains(.option), in: item)
            }
            return .handled
        }
        switch key {
        case "j": step(-1)
        case "k": step(1)
        case "f" where !item.kind.isBubbled: scoreAll(full: true)
        case "z" where !item.kind.isBubbled: scoreAll(full: false)
        case "." where !hasRubric && !item.kind.isBubbled: toggleHalf(in: item)
        case "l": edit { $0.flagged.toggle() }
        case "c" where !item.kind.isBubbled: focus = .comment
        case "m": showKey.toggle()
        case "[": moveQuestion(-1)
        case "]": moveQuestion(1)
        case "=", "+": setZoom(zoom * 1.25)
        case "-": setZoom(zoom / 1.25)
        default: return .ignored
        }
        return .handled
    }

    /// 0–9 give points; two quick digits make a two-digit score (1 then 2 = 12) when the question is worth that much.
    private func pointsKey(_ d: Int, half: Bool, in item: TestItem) {
        var value = Double(d)
        if let last = lastDigit, last.value > 0, Date().timeIntervalSince(last.at) < 1, Double(last.value * 10 + d) <= item.points {
            value = Double(last.value * 10 + d)
            lastDigit = nil
        } else {
            lastDigit = (d, Date())
        }
        if half { value += 0.5 }
        guard value <= item.points else { notice = "Out of \(formatPoints(item.points))"; return }
        notice = nil
        setPoints(value)
    }

    private func toggleHalf(in item: TestItem) {
        let p = response?.points ?? 0
        let whole = p.rounded(.down)
        let next = p > whole ? whole : whole + 0.5
        if next <= item.points { setPoints(next) }
    }

    /// Named levels: 1 is the lowest. Without names, the number is the points.
    private func rubricKey(_ d: Int, in item: TestItem) {
        guard item.rubric.indices.contains(criterion) else { return }
        let c = item.rubric[criterion]
        let k: Int? = c.levelNames.isEmpty ? c.level(for: Double(d)) : (d >= 1 && d <= c.levelPoints.count ? d - 1 : nil)
        guard let k else { notice = "No level \(d) for this criterion"; return }
        notice = nil
        setLevel(criterion, k)
    }

    private func moveCriterion(_ by: Int, in item: TestItem) {
        criterion = min(max(0, criterion + by), max(0, item.rubric.count - 1))
    }

    private func moveQuestion(_ by: Int) {
        guard let item, let i = ctx.test.items.firstIndex(of: item) else { return }
        let j = i + by
        if ctx.test.items.indices.contains(j) { itemId = ctx.test.items[j].id }
    }

    private func step(_ by: Int) {
        guard let student, let i = ctx.students.firstIndex(of: student) else { return }
        let j = i + by
        if ctx.students.indices.contains(j) {
            studentId = ctx.students[j].id
            notice = nil
        } else {
            notice = by > 0 ? "That's the last student" : "That's the first student"
        }
    }

    /// Scores save as they're given; this moves on to the next student, or wraps
    /// round to anyone still ungraded on this question.
    private func saveAndNext() {
        guard let item, let student, let i = ctx.students.firstIndex(of: student) else { return }
        focus = .grader
        if i + 1 < ctx.students.count {
            studentId = ctx.students[i + 1].id
            notice = nil
            return
        }
        let lib = store.library
        if let next = ctx.students.first(where: { lib.submission(test: ctx.test.id, enrollment: $0.id)?.responses[item.id]?.points == nil }) {
            studentId = next.id
            notice = "Back to one still ungraded"
        } else {
            notice = "Everyone is graded on question \(ctx.number(of: item.id)). ] for the next question."
        }
    }

    // MARK: Changes (each saves immediately)

    private var response: ItemResponse? {
        guard let item, let student else { return nil }
        return store.library.submission(test: ctx.test.id, enrollment: student.id)?.responses[item.id]
    }

    private func edit(_ change: (inout ItemResponse) -> Void) {
        guard let item, let student else { return }
        store.editResponse(test: ctx.test.id, classId: ctx.classId, enrollment: student.id, item: item.id, change)
    }

    private func setPoints(_ p: Double) { edit { $0.points = p } }

    private func scoreAll(full: Bool) {
        guard let item else { return }
        edit { $0.scoreAll(full: full, on: item) }
    }

    private func choose(_ k: Int) {
        guard let item else { return }
        edit { $0.choose(k, on: item) }
    }

    private func setLevel(_ ci: Int, _ k: Int) {
        guard let item, item.rubric.indices.contains(ci) else { return }
        let c = item.rubric[ci]
        let current = response?.rubricPoints[c.id]
        // Clicking the chosen level again clears it.
        let value: Double? = c.level(for: current) == k ? nil : c.levelPoints[k]
        edit { $0.score(c.id, value, on: item) }
        criterion = ci
        if value != nil && ci + 1 < item.rubric.count { criterion = ci + 1 }
    }

    private func insert(_ saved: String, into comment: String) {
        let joined = comment.isEmpty ? saved : comment + (comment.hasSuffix(" ") || comment.hasSuffix("\n") ? "" : " ") + saved
        edit { $0.comment = joined }
    }

    // MARK: Comment bank (per question, kept on this device)

    private var bankKey: String { "testCommentBank.\(item?.id.uuidString ?? "")" }

    private func loadBank() { bank = UserDefaults.standard.stringArray(forKey: bankKey) ?? [] }

    private func addToBank(_ s: String) {
        bank.append(s)
        UserDefaults.standard.set(bank, forKey: bankKey)
    }

    private func removeFromBank(_ s: String) {
        bank.removeAll { $0 == s }
        UserDefaults.standard.set(bank, forKey: bankKey)
    }
}

/// A scanned answer, loaded off the main thread, fit to the width and zoomable.
private struct AnswerImage: View {
    let url: URL
    let zoom: CGFloat
    @State private var image: Image?

    var body: some View {
        GeometryReader { geo in
            let w = max(100, geo.size.width - 32) * zoom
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
        .task(id: url) {
            image = nil
            let u = url
            guard let data = await Task.detached(priority: .userInitiated, operation: { try? Data(contentsOf: u) }).value else { return }
            #if os(macOS)
            image = NSImage(data: data).map { Image(nsImage: $0) }
            #else
            image = UIImage(data: data).map { Image(uiImage: $0) }
            #endif
        }
        .accessibilityLabel("The student's written answer")
    }
}
