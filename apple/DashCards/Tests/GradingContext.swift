import SwiftUI
import DashCardsCore

/// What every grading view needs: the test, the students in grading order, and how to name them.
///
/// A test is graded across its whole course (every class taking it, up to a hundred or more
/// students) or one class of it. Each student is an enrollment, so someone in two periods
/// appears once per period, and knows their class.
///
/// While names are hidden, every question has its own shuffled order and numbers across the
/// whole course (stable while the teacher goes back and forth on that question), so "Student 13"
/// on one question is someone else on the next and nobody's number becomes a reputation. Grading
/// one class uses the course's order filtered to that class, renumbered. Class names stay hidden
/// with the names (a class can give a student away). `students` and `label(_:)` are a steady
/// order for lists of whole students (the Students table, Results).
///
/// Made afresh from the library on every change (TestGradingView builds it in its body).
struct GradingContext {
    let test: PaperTest
    /// The one class being graded, or nil for every class taking the test.
    let scopeClass: UUID?
    /// Every class in the test's course, in course order (for the scope picker).
    let allClasses: [ClassGroup]
    /// The classes in scope.
    let classes: [ClassGroup]
    let anonymous: Bool
    /// Whole students: shuffled-but-stable while anonymous, by class and card number once names show.
    let students: [Enrollment]
    /// 1-based position in that steady anonymous order.
    let anonNumber: [UUID: Int]
    /// Per question: the order students are graded in, and their numbers on it.
    private let perItem: [UUID: (order: [Enrollment], number: [UUID: Int])]
    private let byId: [UUID: Enrollment]
    private let classNames: [UUID: String]
    /// Where each student's submission sat in `Library.submissions` when this was made (see `submission`).
    private let subIndex: [UUID: Int]
    private let subCount: Int
    private final class Layouts { var byStyle: [StudentPrintStyle: TestLayout] = [:] }
    private let layouts = Layouts()

    init(test: PaperTest, classId: UUID?, library lib: Library, anonymous: Bool) {
        self.test = test
        self.anonymous = anonymous
        let all = lib.classes(in: test.courseId)
        allClasses = all
        let scope = classId.flatMap { id in all.contains { $0.id == id } ? id : nil }
        scopeClass = scope
        classes = scope.map { id in all.filter { $0.id == id } } ?? all
        classNames = Dictionary(all.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let roster = classes.flatMap { lib.roster($0.id) }
        byId = Dictionary(roster.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let course = test.courseId
        let shuffled = AnonymousOrder.numbered(roster, seed: AnonymousOrder.seed(test: test.id, course: course)) { $0.id }
        anonNumber = shuffled.number
        students = anonymous ? shuffled.order : roster
        var per = [UUID: (order: [Enrollment], number: [UUID: Int])]()
        if anonymous {
            for item in test.items {
                let n = AnonymousOrder.numbered(roster, seed: AnonymousOrder.seed(test: test.id, course: course, item: item.id)) { $0.id }
                per[item.id] = (n.order, n.number)
            }
        }
        perItem = per
        let subs = lib.submissions
        var index = [UUID: Int]()
        for (i, s) in subs.enumerated() where s.testId == test.id && byId[s.enrollmentId] != nil { index[s.enrollmentId] = i }
        subIndex = index
        subCount = subs.count
    }

    // MARK: Scope

    var isCourse: Bool { scopeClass == nil }
    /// More than one class in scope (class labels and breakdowns are worth showing).
    var multiClass: Bool { classes.count > 1 }
    var curveScope: CurveScope { scopeClass.map { .classGroup($0) } ?? .course }
    /// "All classes", or the class's name.
    var scopeName: String { scopeClass.flatMap { classNames[$0] } ?? "All classes" }

    func enrollment(_ id: UUID) -> Enrollment? { byId[id] }
    func className(_ classId: UUID) -> String { classNames[classId] ?? "Removed class" }

    /// The student's class, only when it's worth saying and names are showing (a class can give a student away).
    func classLabel(_ e: Enrollment) -> String? { !anonymous && multiClass ? className(e.classId) : nil }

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
        if anonymous { return "\(label(e, on: item)) of \(list.count)" }
        let where_ = classLabel(e).map { " · \($0)" } ?? ""
        return "\(e.name)\(where_) · \((list.firstIndex(of: e) ?? 0) + 1) of \(list.count)"
    }

    /// A student's submission as it is in `lib` now. Fast: it checks where the submission was when
    /// this context was made, and only searches if the library has moved things since.
    func submission(_ e: UUID, in lib: Library) -> TestSubmission? {
        let subs = lib.submissions
        if let i = subIndex[e], i < subs.count, subs[i].enrollmentId == e, subs[i].testId == test.id { return subs[i] }
        if subIndex[e] == nil, subs.count >= subCount {
            // New since: appended at the end.
            return subs[subCount...].last { $0.testId == test.id && $0.enrollmentId == e }
        }
        return lib.submission(test: test.id, enrollment: e)
    }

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

    /// Scanned written answers, and how many of them have their handwriting read.
    func handwriting(in lib: Library) -> (read: Int, total: Int) {
        let written = test.items.filter { !$0.kind.isBubbled }
        var read = 0, total = 0
        for e in students {
            guard let s = submission(e.id, in: lib) else { continue }
            for item in written {
                guard let r = s.responses[item.id], r.image != nil else { continue }
                total += 1
                if r.transcript != nil { read += 1 }
            }
        }
        return (read, total)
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
        layout(for: e, in: lib).pages.first { $0.region(for: item) != nil }?.number
    }

    /// Pages in a student's copy.
    func pageCount(for e: Enrollment, in lib: Library) -> Int {
        layout(for: e, in: lib).pages.count
    }

    /// A student's copy's layout. Copies differ only by print style, so there are a few layouts for a whole course.
    private func layout(for e: Enrollment, in lib: Library) -> TestLayout {
        let settings = test.printSettings ?? .standard
        let style = settings.printedStyles[e.studentId] ?? lib.printStyle(ofStudent: e.studentId)
        if let hit = layouts.byStyle[style] { return hit }
        let l = TestPDF.layout(test, studentId: e.studentId, in: lib)
        layouts.byStyle[style] = l
        return l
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
        editResponses(test: test, [(enrollment, classId)], item: item, change)
    }

    /// The same change to several students' answers in one go (one save, one sync stamp), e.g. "Mark the rest right".
    func editResponses(test: UUID, _ who: [(enrollment: UUID, classId: UUID)], item: UUID, _ change: (inout ItemResponse) -> Void) {
        guard !who.isEmpty else { return }
        update { lib in
            for w in who {
                var s = lib.submission(test: test, enrollment: w.enrollment) ?? TestSubmission(testId: test, classId: w.classId, enrollmentId: w.enrollment)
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
}

/// "A"–"D" for multiple choice, "T"/"F" for true or false.
func optionLetter(_ item: TestItem, _ i: Int) -> String {
    item.kind == .trueFalse ? (i == 0 ? "T" : "F") : String(UnicodeScalar(UInt8(65 + min(i, 25))))
}

extension LibraryStore {
    /// `editResponse` for one answer in a grading session.
    func edit(_ ctx: GradingContext, _ enrollment: UUID, _ item: UUID, _ change: (inout ItemResponse) -> Void) {
        edit(ctx, [enrollment], item, change)
    }

    /// `editResponses` for several answers to one question.
    func edit(_ ctx: GradingContext, _ enrollments: [UUID], _ item: UUID, _ change: (inout ItemResponse) -> Void) {
        let who = enrollments.compactMap { id in ctx.enrollment(id).map { (enrollment: id, classId: $0.classId) } }
        editResponses(test: ctx.test.id, who, item: item, change)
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
