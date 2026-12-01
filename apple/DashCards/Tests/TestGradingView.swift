import SwiftUI
import DashCardsCore

/// Grading one class's copy of a paper test. Mac first, works on iPad.
/// Three views: Overview (who's scanned, scores, bubbles to check), By question
/// (the fast path: one question across the whole class) and Results.
/// Names stay hidden until the teacher reveals them in Results.
/// Every score saves the moment it's given.
struct TestGradingView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let testId: UUID
    let classId: UUID

    enum Mode: String, CaseIterable, Identifiable {
        case overview = "Overview", byQuestion = "By question", results = "Results"
        var id: String { rawValue }
    }

    @State private var mode = Mode.overview
    /// Anonymous grading is on every time grading opens.
    @State private var anonymous = true
    @State private var itemId: UUID?
    @State private var studentId: UUID?

    var body: some View {
        let lib = store.library
        Group {
            if let test = lib.test(testId), let cls = lib.classGroup(classId) {
                let ctx = GradingContext(test: test, classId: classId, roster: lib.roster(classId), anonymous: anonymous)
                VStack(spacing: 0) {
                    topBar(test: test, cls: cls, ctx: ctx)
                    Divider().overlay(Theme.line)
                    switch mode {
                    case .overview:
                        GradingOverview(ctx: ctx) { item, student in open(item: item, student: student, ctx: ctx) }
                    case .byQuestion:
                        GradeByQuestionView(ctx: ctx, itemId: $itemId, studentId: $studentId)
                    case .results:
                        GradingResultsView(ctx: ctx, className: cls.name, anonymous: $anonymous) { item, student in
                            open(item: item, student: student, ctx: ctx)
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    ContentUnavailableView("This test or class was deleted", systemImage: "doc.text")
                    Button("Done") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        .background(Theme.canvas)
    }

    private func open(item: UUID?, student: UUID?, ctx: GradingContext) {
        itemId = item ?? ctx.firstItemToGrade(for: student.flatMap { ctx.submission($0, in: store.library) })
        studentId = student
        mode = .byQuestion
    }

    private func topBar(test: PaperTest, cls: ClassGroup, ctx: GradingContext) -> some View {
        HStack(spacing: 12) {
            DashCardsMark(size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(test.displayName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text("\(cls.name) · \(ctx.students.count) students · \(formatPoints(test.totalPoints)) points")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(1).monospacedDigit()
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            Picker("View", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            // ⌘1–3 switch views.
            .background {
                ForEach(Array(Mode.allCases.enumerated()), id: \.element) { i, m in
                    Button("") { mode = m }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command).hidden()
                }
            }
            Spacer(minLength: 12)
            Label(anonymous ? "Names hidden" : "Names shown", systemImage: anonymous ? "eye.slash" : "eye")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                .help(anonymous ? "Anonymous grading: reveal names at the end, in Results." : "Names are showing.")
            Button("Done") { dismiss() }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut("w", modifiers: .command)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.window)
    }
}

// MARK: - Shared

/// What every grading view needs: the test, the students in grading order, and how to name them.
struct GradingContext {
    let test: PaperTest
    let classId: UUID
    let anonymous: Bool
    /// In grading order: shuffled-but-stable while anonymous, by card number once names show.
    let students: [Enrollment]
    /// 1-based position in the anonymous order, so "Student 7" means the same student all session.
    let anonNumber: [UUID: Int]

    init(test: PaperTest, classId: UUID, roster: [Enrollment], anonymous: Bool) {
        self.test = test
        self.classId = classId
        self.anonymous = anonymous
        let shuffled = AnonymousOrder.order(roster, seed: AnonymousOrder.seed(test: test.id, class: classId)) { $0.id }
        anonNumber = Dictionary(uniqueKeysWithValues: shuffled.enumerated().map { ($1.id, $0 + 1) })
        students = anonymous ? shuffled : roster
    }

    func label(_ e: Enrollment) -> String { anonymous ? "Student \(anonNumber[e.id] ?? 0)" : e.name }

    func position(_ e: Enrollment) -> String {
        anonymous ? "Student \(anonNumber[e.id] ?? 0) of \(students.count)"
            : "\(e.name) · \((students.firstIndex(of: e) ?? 0) + 1) of \(students.count)"
    }

    func submission(_ e: UUID, in lib: Library) -> TestSubmission? { lib.submission(test: test.id, enrollment: e) }

    func number(of itemId: UUID) -> Int { (test.items.firstIndex { $0.id == itemId } ?? 0) + 1 }

    /// The student's first written question without a score (or the first written question, or the first question).
    func firstItemToGrade(for s: TestSubmission?) -> UUID? {
        let written = test.items.filter { !$0.kind.isBubbled }
        return (written.first { s?.responses[$0.id]?.points == nil } ?? written.first ?? test.items.first)?.id
    }
}

extension LibraryStore {
    /// Change one student's answer to one question, creating their record if it's
    /// their first (a score entered by hand before any scan). Saves straight away.
    func editResponse(test: UUID, classId: UUID, enrollment: UUID, item: UUID, _ change: (inout ItemResponse) -> Void) {
        update { lib in
            var s = lib.submission(test: test, enrollment: enrollment) ?? TestSubmission(testId: test, classId: classId, enrollmentId: enrollment)
            var r = s.responses[item] ?? ItemResponse()
            change(&r)
            s.responses[item] = r
            lib.save(s)
        }
    }
}

/// "A"–"D" for multiple choice, "T"/"F" for true or false.
func optionLetter(_ item: TestItem, _ i: Int) -> String {
    item.kind == .trueFalse ? (i == 0 ? "T" : "F") : String(UnicodeScalar(UInt8(65 + min(i, 25))))
}

// MARK: - Overview

private struct GradingOverview: View {
    @Environment(LibraryStore.self) private var store
    let ctx: GradingContext
    /// Open By question at this question (or the first to grade) and student.
    let open: (UUID?, UUID?) -> Void

    var body: some View {
        let lib = store.library
        let test = ctx.test
        ScrollView {
            HStack(alignment: .top, spacing: 20) {
                roster(lib)
                VStack(alignment: .leading, spacing: 20) {
                    questions(lib)
                    bubblesToCheck(lib)
                    flagged(lib)
                }
                .frame(width: 360)
            }
            .padding(20)
            .frame(maxWidth: 1280)
            .frame(maxWidth: .infinity)
        }
        .overlay {
            if test.items.isEmpty { ContentUnavailableView("This test has no questions yet", systemImage: "doc.text") }
        }
    }

    // Roster: pages scanned, score so far, bubbles, left to grade, flags.
    private func roster(_ lib: Library) -> some View {
        let test = ctx.test
        let bubbled = test.items.filter(\.kind.isBubbled)
        let bubbleMax = bubbled.reduce(0) { $0 + $1.points }
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Students")
            Panel(padding: 0) {
                VStack(spacing: 0) {
                    row(cells: ["Student", "Pages", "Bubbles", "Score", "Left", "Flags"].map { AnyView(Text($0)) }, header: true)
                    ForEach(ctx.students) { e in
                        let s = ctx.submission(e.id, in: lib)
                        let score = s?.score(on: test)
                        let bubblePts = bubbled.compactMap { s?.responses[$0.id]?.points }.reduce(0, +)
                        let left = TestResults.leftToGrade(test, s)
                        let flags = TestResults.flagCount(s)
                        Divider().overlay(Theme.line)
                        Button { open(nil, e.id) } label: {
                            row(cells: [
                                AnyView(studentCell(e)),
                                AnyView(Text(s.map { $0.pagesScanned.isEmpty ? "–" : $0.pagesScanned.sorted().map(String.init).joined(separator: ", ") } ?? "Not scanned")
                                    .foregroundStyle(s?.pagesScanned.isEmpty == false ? Theme.text : Theme.textFaint)),
                                AnyView(Text(bubbled.isEmpty || s == nil ? "–" : "\(formatPoints(bubblePts))/\(formatPoints(bubbleMax))")),
                                AnyView(Text(score.map { "\(formatPoints($0.points)) / \(formatPoints(test.totalPoints))" } ?? "–").fontWeight(.medium)),
                                AnyView(Text(left == 0 ? "✓ Done" : "\(left)").foregroundStyle(left == 0 ? Theme.right : Theme.text)),
                                AnyView(Text(flags == 0 ? "" : "⚑ \(flags)").foregroundStyle(Theme.wrong)),
                            ], header: false)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Grade this student")
                    }
                    if ctx.students.isEmpty {
                        Text("No students in this class yet.").foregroundStyle(Theme.textFaint).padding(16)
                    }
                }
            }
            Text("Bubbles are scored against the key when a page is scanned. Click a student to grade their written answers.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func studentCell(_ e: Enrollment) -> some View {
        if ctx.anonymous {
            Text(ctx.label(e)).fontWeight(.medium)
        } else {
            HStack(spacing: 8) { CardChip(number: e.card); Text(e.name).fontWeight(.medium).lineLimit(1) }
        }
    }

    private func row(cells: [AnyView], header: Bool) -> some View {
        let widths: [CGFloat?] = [nil, 80, 70, 90, 64, 52]
        return HStack(spacing: 8) {
            ForEach(cells.indices, id: \.self) { i in
                cells[i]
                    .font(header ? .system(size: 11, weight: .medium) : .system(size: 13))
                    .foregroundStyle(header ? Theme.textFaint : Theme.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(maxWidth: widths[i] == nil ? .infinity : widths[i], alignment: .leading)
                    .frame(width: widths[i], alignment: .leading)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, header ? 8 : 9)
    }

    private func questions(_ lib: Library) -> some View {
        let subs = ctx.students.compactMap { ctx.submission($0.id, in: lib) }
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Questions")
            Panel(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(ctx.test.items.enumerated()), id: \.element.id) { i, item in
                        if i > 0 { Divider().overlay(Theme.line) }
                        let done = TestResults.gradedCount(item, in: subs)
                        Button { open(item.id, nil) } label: {
                            HStack(spacing: 10) {
                                Text("\(i + 1)").font(.system(size: 13, weight: .bold)).monospacedDigit().frame(width: 22, alignment: .leading)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.prompt.isEmpty ? item.kind.name : item.prompt).font(.system(size: 13)).lineLimit(1)
                                    Text(item.kind.isBubbled ? "\(item.kind.name) · scored from bubbles" : item.kind.name)
                                        .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                                }
                                Spacer(minLength: 6)
                                Text("\(done) of \(ctx.students.count)")
                                    .font(.system(size: 12)).monospacedDigit()
                                    .foregroundStyle(done == ctx.students.count && done > 0 ? Theme.right : Theme.textMuted)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// Bubbles the scanner wasn't sure of: two filled, or a faint mark.
    @ViewBuilder private func bubblesToCheck(_ lib: Library) -> some View {
        let list: [(Enrollment, TestItem, ItemResponse)] = ctx.students.flatMap { e in
            ctx.test.items.compactMap { item in
                guard let r = ctx.submission(e.id, in: lib)?.responses[item.id], r.needsReview else { return nil }
                return (e, item, r)
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Bubbles to check")
            if list.isEmpty {
                Text("None. Bubbles the scanner isn't sure of (two filled, or a faint mark) show here.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(list.enumerated()), id: \.offset) { _, entry in
                let (e, item, r) = entry
                Panel(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("\(ctx.label(e)) · question \(ctx.number(of: item.id))").font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Text(r.choice.map { "Read as \(optionLetter(item, $0))" } ?? "Read as blank")
                                .font(.system(size: 12)).foregroundStyle(Theme.wrong)
                        }
                        HStack(spacing: 6) {
                            ForEach(item.options.indices, id: \.self) { k in
                                Button { choose(k, e: e, item: item) } label: {
                                    LetterTile(letter: optionLetter(item, k), size: 26)
                                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(r.choice == k ? Theme.accent : .clear, lineWidth: 2).padding(-3))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Choose \(optionLetter(item, k))")
                            }
                            Button { choose(nil, e: e, item: item) } label: { Text("Blank").font(.system(size: 12)) }
                                .buttonStyle(.borderless).foregroundStyle(Theme.textMuted)
                            Spacer()
                            Button("Confirm") { choose(r.choice, e: e, item: item) }.buttonStyle(SecondaryButtonStyle())
                        }
                        Text("Key: \(item.correct.map { optionLetter(item, $0) } ?? "none"). Pick the letter they meant; points follow the key.")
                            .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
                    }
                }
            }
        }
    }

    private func choose(_ choice: Int?, e: Enrollment, item: TestItem) {
        store.editResponse(test: ctx.test.id, classId: ctx.classId, enrollment: e.id, item: item.id) { $0.choose(choice, on: item) }
    }

    @ViewBuilder private func flagged(_ lib: Library) -> some View {
        let list: [(Enrollment, TestItem)] = ctx.students.flatMap { e in
            ctx.test.items.compactMap { item in ctx.submission(e.id, in: lib)?.responses[item.id]?.flagged == true ? (e, item) : nil }
        }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Flagged for a second look")
                Panel(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.offset) { i, entry in
                            if i > 0 { Divider().overlay(Theme.line) }
                            Button { open(entry.1.id, entry.0.id) } label: {
                                HStack {
                                    Text("⚑").foregroundStyle(Theme.wrong)
                                    Text("\(ctx.label(entry.0)) · question \(ctx.number(of: entry.1.id))").font(.system(size: 13))
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textFaint)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}
