import SwiftUI
import DashCardsCore

/// What every grading view needs: the test, the students in grading order, and how to name them.
///
/// While names are hidden, every question has its own shuffled order and numbers (stable while
/// the teacher goes back and forth on that question), so "Student 13" on one question is someone
/// else on the next and nobody's number becomes a reputation. `students` and `label(_:)` are a
/// steady order for lists of whole students (the Students table, Results).
struct GradingContext {
    let test: PaperTest
    let classId: UUID
    let anonymous: Bool
    /// Whole students: shuffled-but-stable while anonymous, by card number once names show.
    let students: [Enrollment]
    /// 1-based position in that steady anonymous order.
    let anonNumber: [UUID: Int]
    /// Per question: the order students are graded in, and their numbers on it.
    private let perItem: [UUID: (order: [Enrollment], number: [UUID: Int])]

    init(test: PaperTest, classId: UUID, roster: [Enrollment], anonymous: Bool) {
        self.test = test
        self.classId = classId
        self.anonymous = anonymous
        let shuffled = AnonymousOrder.order(roster, seed: AnonymousOrder.seed(test: test.id, class: classId)) { $0.id }
        anonNumber = Dictionary(uniqueKeysWithValues: shuffled.enumerated().map { ($1.id, $0 + 1) })
        students = anonymous ? shuffled : roster
        var per = [UUID: (order: [Enrollment], number: [UUID: Int])]()
        if anonymous {
            for item in test.items {
                let order = AnonymousOrder.order(roster, seed: AnonymousOrder.seed(test: test.id, class: classId, item: item.id)) { $0.id }
                per[item.id] = (order, Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1.id, $0 + 1) }))
            }
        }
        perItem = per
    }

    /// A whole student (the Students table, Results).
    func label(_ e: Enrollment) -> String { anonymous ? "Student \(anonNumber[e.id] ?? 0)" : e.name }

    /// Students in the order they're graded on one question.
    func students(on item: UUID) -> [Enrollment] { perItem[item]?.order ?? students }

    /// A student while grading one question: their number on that question.
    func label(_ e: Enrollment, on item: UUID) -> String {
        guard anonymous else { return e.name }
        return "Student \(perItem[item]?.number[e.id] ?? anonNumber[e.id] ?? 0)"
    }

    func position(_ e: Enrollment, on item: UUID) -> String {
        let list = students(on: item)
        return anonymous ? "\(label(e, on: item)) of \(list.count)" : "\(e.name) · \((list.firstIndex(of: e) ?? 0) + 1) of \(list.count)"
    }

    func submission(_ e: UUID, in lib: Library) -> TestSubmission? { lib.submission(test: test.id, enrollment: e) }

    func number(of itemId: UUID) -> Int { (test.items.firstIndex { $0.id == itemId } ?? 0) + 1 }

    /// The student's first written question without a score (or the first written question, or the first question).
    func firstItemToGrade(for s: TestSubmission?) -> UUID? {
        let written = test.items.filter { !$0.kind.isBubbled }
        return (written.first { s?.responses[$0.id]?.points == nil } ?? written.first ?? test.items.first)?.id
    }

    func response(_ e: UUID, _ item: UUID, in lib: Library) -> ItemResponse? { submission(e, in: lib)?.responses[item] }

    /// Whether this answer still needs the teacher: a scanned written answer without a
    /// score, or a bubble the scanner wasn't sure of. (A student with nothing scanned isn't waiting.)
    func waiting(_ e: UUID, on item: TestItem, in lib: Library) -> Bool {
        item.kind.isBubbled ? response(e, item.id, in: lib)?.needsReview == true : needsGrade(e, item, in: lib)
    }

    /// The next student after `current` (wrapping round) still waiting on this question.
    func nextWaiting(after current: UUID?, on item: TestItem, in lib: Library) -> Enrollment? {
        let list = students(on: item.id)
        let start = list.firstIndex { $0.id == current } ?? -1
        let n = list.count
        guard n > 0 else { return nil }
        for k in 1...n {
            let e = list[(start + k + n) % n]
            if e.id != current, waiting(e.id, on: item, in: lib) { return e }
        }
        return nil
    }

    // MARK: Steps

    /// The questions in one step, in test order.
    func items(for step: GradingStep) -> [TestItem] { test.items.filter { GradingStep(for: $0) == step } }

    /// The written questions (steps 2 and 3), in the order they're graded.
    var writtenItems: [TestItem] { items(for: .written) + items(for: .essays) }

    /// A written answer that's waiting: scanned (or typed in) and not scored yet.
    func needsGrade(_ e: UUID, _ item: TestItem, in lib: Library) -> Bool {
        guard let r = response(e, item.id, in: lib) else { return false }
        return r.points == nil && (r.image != nil || r.transcript != nil)
    }

    /// Bubble marks the scanner wasn't sure of, question by question, in each question's own order.
    func unclearBubbles(in lib: Library) -> [(student: Enrollment, item: TestItem)] {
        items(for: .bubbles).flatMap { item in
            students(on: item.id).filter { response($0.id, item.id, in: lib)?.needsReview == true }.map { ($0, item) }
        }
    }

    /// Bubble answers read so far: every bubbled question on every scanned page, blank or not.
    func bubblesRead(in lib: Library) -> Int {
        let bubbled = items(for: .bubbles)
        return students.reduce(0) { n, e in n + bubbled.filter { response(e.id, $0.id, in: lib) != nil }.count }
    }

    /// Written answers in a step: how many are scored, of how many there are to score.
    func progress(_ step: GradingStep, in lib: Library) -> (done: Int, total: Int) {
        var done = 0, total = 0
        for item in items(for: step) {
            for e in students {
                guard let r = response(e.id, item.id, in: lib), r.image != nil || r.transcript != nil || r.points != nil else { continue }
                total += 1
                if r.points != nil { done += 1 }
            }
        }
        return (done, total)
    }

    /// Whether a step has nothing left for the teacher.
    func isDone(_ step: GradingStep, in lib: Library) -> Bool {
        switch step {
        case .bubbles: return unclearBubbles(in: lib).isEmpty
        case .written, .essays:
            let p = progress(step, in: lib)
            return p.done == p.total
        }
    }

    /// The next question in `list` after `item` (wrapping round) that still has answers waiting.
    func nextWaitingQuestion(in list: [TestItem], after item: UUID?, in lib: Library) -> TestItem? {
        guard !list.isEmpty else { return nil }
        let start = list.firstIndex { $0.id == item } ?? -1
        for k in 1...list.count {
            let it = list[(start + k + list.count) % list.count]
            if it.id != item, students.contains(where: { waiting($0.id, on: it, in: lib) }) { return it }
        }
        return nil
    }

    /// The page a question is printed on in a student's copy ("Rescan page 2").
    func page(of item: UUID, for e: Enrollment, in lib: Library) -> Int? {
        TestPDF.layout(test, studentId: e.studentId, in: lib).pages.first { $0.region(for: item) != nil }?.number
    }

    /// Pages in a student's copy.
    func pageCount(for e: Enrollment, in lib: Library) -> Int {
        TestPDF.layout(test, studentId: e.studentId, in: lib).pages.count
    }
}

/// The three steps of grading a stack of tests.
enum GradingStep: Int, CaseIterable, Identifiable {
    case bubbles, written, essays
    var id: Int { rawValue }

    init(for item: TestItem) {
        switch item.kind {
        case .multipleChoice, .trueFalse: self = .bubbles
        case .fillInBlank, .shortAnswer: self = .written
        case .essay: self = .essays
        }
    }

    var title: String {
        switch self {
        case .bubbles: "Bubbles"
        case .written: "Short answers"
        case .essays: "Essays"
        }
    }
}

/// What the main button does once a question has nothing left: the next question, or the results.
struct FinishAction {
    var label: String
    var action: () -> Void
}

extension LibraryStore {
    /// Change one student's answer to one question, creating their record if it's
    /// their first (a score entered by hand before any scan). Saves straight away.
    func editResponse(test: UUID, classId: UUID, enrollment: UUID, item: UUID, _ change: (inout ItemResponse) -> Void) {
        update { lib in
            var s = lib.submission(test: test, enrollment: enrollment) ?? TestSubmission(testId: test, classId: classId, enrollmentId: enrollment)
            var r = s.responses[item] ?? ItemResponse()
            let before = r.points
            change(&r)
            // The teacher's own score replaces an automatic one.
            if r.points != before { r.autoGraded = nil }
            s.responses[item] = r
            lib.save(s)
        }
    }
}

/// "A"–"D" for multiple choice, "T"/"F" for true or false.
func optionLetter(_ item: TestItem, _ i: Int) -> String {
    item.kind == .trueFalse ? (i == 0 ? "T" : "F") : String(UnicodeScalar(UInt8(65 + min(i, 25))))
}

extension LibraryStore {
    /// `editResponse` for one answer in a grading session.
    func edit(_ ctx: GradingContext, _ enrollment: UUID, _ item: UUID, _ change: (inout ItemResponse) -> Void) {
        editResponse(test: ctx.test.id, classId: ctx.classId, enrollment: enrollment, item: item, change)
    }
}

/// "3", "½", "2½": points on a grading button.
func pointsLabel(_ p: Double) -> String {
    let whole = p.rounded(.down)
    guard p - whole > 0.001 else { return formatPoints(p) }
    if abs(p - whole - 0.5) < 0.001 { return whole == 0 ? "½" : "\(Int(whole))½" }
    return formatPoints(p)
}

/// "1 point", "2½ points".
func pointsPhrase(_ p: Double) -> String { "\(pointsLabel(p)) point\(abs(p - 1) < 0.001 ? "" : "s")" }

/// A question's text, a few lines at most until the teacher expands it.
struct ExpandablePrompt: View {
    let text: String
    var size: CGFloat = 16
    var weight: Font.Weight = .semibold
    var lines = 3
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var shownHeight: CGFloat = 0

    private var truncated: Bool { fullHeight > shownHeight + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .font(.system(size: size, weight: weight))
                .lineLimit(expanded ? nil : lines)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shownHeight = $0 }
                .background(alignment: .topLeading) {
                    // The whole text, unseen, to tell whether the shown one is cut short.
                    Text(text).font(.system(size: size, weight: weight)).fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                        .accessibilityHidden(true)
                }
            if truncated || expanded {
                Button { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } } label: {
                    Label(expanded ? "Show less" : "Show the whole question", systemImage: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.accentText)
            }
        }
    }
}
