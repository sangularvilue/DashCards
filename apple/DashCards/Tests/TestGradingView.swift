import SwiftUI
import DashCardsCore

/// Grading one class's copy of a paper test. Mac first, works on iPad.
/// Four views: Grade (a start screen, then three steps: unclear bubbles, short
/// answers, essays), Students (everyone at a glance), Results and Analyses (how each question did).
/// Names stay hidden until the teacher reveals them in Results; while hidden,
/// each question numbers the students afresh. Every score saves the moment it's given.
struct TestGradingView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let testId: UUID
    let classId: UUID

    enum Mode: String, CaseIterable, Identifiable {
        case grade = "Grade", students = "Students", results = "Results", analyses = "Analyses"
        var id: String { rawValue }
    }

    @State private var mode = Mode.grade
    @State private var screen = GradingScreen.start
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
                    case .grade:
                        GradingFlowView(ctx: ctx, screen: $screen, itemId: $itemId, studentId: $studentId) { mode = .results }
                    case .students:
                        GradingStudentsView(ctx: ctx) { student in open(item: nil, student: student, ctx: ctx) }
                    case .results:
                        GradingResultsView(ctx: ctx, className: cls.name, anonymous: $anonymous) { item, student in
                            open(item: item, student: student, ctx: ctx)
                        }
                    case .analyses:
                        TestAnalysesView(ctx: ctx, className: cls.name)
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

    /// Grade one answer (or a student's first answer still to grade): the written step, at that question.
    private func open(item: UUID?, student: UUID?, ctx: GradingContext) {
        itemId = item ?? ctx.firstItemToGrade(for: student.flatMap { ctx.submission($0, in: store.library) })
        studentId = student
        screen = .written
        mode = .grade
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
            // ⌘1–4 switch views.
            .background {
                ForEach(Array(Mode.allCases.enumerated()), id: \.element) { i, m in
                    Button("") { mode = m }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command).hidden()
                }
            }
            Spacer(minLength: 12)
            ViewThatFits(in: .horizontal) {
                Label(anonymous ? "Names hidden" : "Names shown", systemImage: anonymous ? "eye.slash" : "eye")
                Image(systemName: anonymous ? "eye.slash" : "eye")
            }
            .font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(1)
            .help(anonymous ? "Names are hidden, and each question numbers the students in a new order. Reveal names in Results." : "Names are showing.")
            Button("Done") { dismiss() }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut("w", modifiers: .command)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.window)
    }
}
