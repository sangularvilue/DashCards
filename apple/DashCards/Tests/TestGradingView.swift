import SwiftUI
import DashCardsCore

/// Grading a paper test across its course: every class taking it (the default), or one class.
/// Mac first, works on iPad.
/// Four views: Grade (a start screen, then three steps: unclear bubbles, short
/// answers, essays), Students (everyone at a glance), Results and Analyses (how each question did).
/// Names (and classes, which can give a student away) stay hidden until the teacher shows them
/// with the one names switch in the header; while hidden, each question numbers the students
/// afresh across the course. Every score saves the moment it's given.
struct TestGradingView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let testId: UUID

    enum Mode: String, CaseIterable, Identifiable {
        case grade = "Grade", students = "Students", results = "Results", analyses = "Analyses"
        var id: String { rawValue }
    }

    /// The one class being graded, or nil for the whole course.
    @State private var scopeClass: UUID?
    @State private var mode = Mode.grade
    @State private var screen = GradingScreen.start
    /// Anonymous grading is on every time grading opens (unless Settings ▸ Grading says names show).
    @State private var anonymous = AppSettings.shared.teaching.namesHidden
    @State private var itemId: UUID?
    @State private var studentId: UUID?

    /// Opens on the whole course, or on one class (`classId`).
    init(testId: UUID, classId: UUID? = nil) {
        self.testId = testId
        _scopeClass = State(initialValue: classId)
    }

    var body: some View {
        let lib = store.library
        Group {
            if let test = lib.test(testId) {
                let ctx = GradingContext(test: test, classId: scopeClass, library: lib, anonymous: anonymous)
                VStack(spacing: 0) {
                    topBar(test: test, ctx: ctx)
                    Divider().overlay(Theme.line)
                    switch mode {
                    case .grade:
                        GradingFlowView(ctx: ctx, screen: $screen, itemId: $itemId, studentId: $studentId) { mode = .results }
                    case .students:
                        GradingStudentsView(ctx: ctx) { student in open(item: nil, student: student, ctx: ctx) }
                    case .results:
                        GradingResultsView(ctx: ctx) { item, student in open(item: item, student: student, ctx: ctx) }
                    case .analyses:
                        TestAnalysesView(ctx: ctx)
                    }
                }
            } else {
                VStack(spacing: 12) {
                    ContentUnavailableView("This test was deleted", systemImage: "doc.text")
                    Button("Done") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        .background(Theme.canvas)
        .task(id: testId) {
            // Handwriting not read yet (pages scanned before this version, or on a sync) is read in the background.
            Transcriber.shared.enqueue(tests: [testId], store: store)
        }
        .onChange(of: scopeClass) {
            // The student on screen may not be in the new scope.
            studentId = nil
        }
    }

    /// Grade one answer (or a student's first answer still to grade): the written step, at that question.
    private func open(item: UUID?, student: UUID?, ctx: GradingContext) {
        itemId = item ?? ctx.firstItemToGrade(for: student.flatMap { ctx.submission($0, in: store.library) })
        studentId = student
        screen = .written
        mode = .grade
    }

    private func topBar(test: PaperTest, ctx: GradingContext) -> some View {
        HStack(spacing: 12) {
            DashCardsMark(size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(test.displayName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                HStack(spacing: 4) {
                    if ctx.allClasses.count > 1 { scopeMenu(ctx) } else { Text(ctx.scopeName) }
                    Text("· \(ctx.students.count) students · \(formatPoints(test.totalPoints)) points").lineLimit(1)
                }
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).monospacedDigit()
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            Picker("View", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            // ⌘1–4 switch views.
            .background {
                ForEach(Array(Mode.allCases.enumerated()), id: \.element) { i, m in
                    Button("") { mode = m }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command).hidden()
                }
            }
            Spacer(minLength: 12)
            NamesToggle(anonymous: $anonymous)
            Button("Done") { dismiss() }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut("w", modifiers: .command)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.window)
    }

    /// "All classes ⌄": grade the whole course, or one class of it.
    private func scopeMenu(_ ctx: GradingContext) -> some View {
        Menu {
            Picker("Grade", selection: $scopeClass) {
                Text("All classes").tag(UUID?.none)
                Divider()
                ForEach(ctx.allClasses) { c in Text("\(c.name) only").tag(Optional(c.id)) }
            }
            .pickerStyle(.inline)
        } label: {
            (Text(ctx.scopeName).fontWeight(.medium) + Text(" ") + Text(Image(systemName: "chevron.down")).font(.system(size: 8, weight: .bold)))
                .foregroundStyle(Theme.accentText)
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        #endif
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Grade every class taking this test together, or one class")
    }
}

/// The one switch for names: "Names hidden" (and classes, which can give a student away) or
/// "Names shown". Grading starts hidden. A chip that reads as a control, with the eye.
struct NamesToggle: View {
    @Binding var anonymous: Bool

    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { anonymous.toggle() } } label: {
            ViewThatFits(in: .horizontal) {
                chip(text: true)
                chip(text: false)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut("n", modifiers: [.command, .shift])
        .help(anonymous
              ? "Names and classes are hidden, and each question numbers the students in a new order. Click to show names (⇧⌘N)."
              : "Names and classes are showing. Click to hide them again (⇧⌘N).")
        .accessibilityLabel(anonymous ? "Names hidden" : "Names shown")
        .accessibilityHint("Shows or hides students' names")
        .accessibilityAddTraits(.isToggle)
    }

    private func chip(text: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: anonymous ? "eye.slash" : "eye").font(.system(size: 12, weight: .semibold))
            if text { Text(anonymous ? "Names hidden" : "Names shown").font(.system(size: 12, weight: .medium)).lineLimit(1) }
        }
        .foregroundStyle(anonymous ? Theme.textMuted : Theme.accentText)
        .padding(.horizontal, text ? 10 : 8).frame(height: 26)
        .background(Capsule().fill(anonymous ? Theme.sidebar : Theme.accentSoft))
        .overlay(Capsule().strokeBorder(anonymous ? Theme.lineStrong : Theme.accentLine))
        .contentShape(Capsule())
        .fixedSize()
    }
}
