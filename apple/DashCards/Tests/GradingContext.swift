import SwiftUI
import DashCardsCore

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

    func response(_ e: UUID, _ item: UUID, in lib: Library) -> ItemResponse? { submission(e, in: lib)?.responses[item] }

    /// Whether this answer still needs the teacher: a written answer without a
    /// score, or a bubble the scanner wasn't sure of.
    func waiting(_ e: UUID, on item: TestItem, in lib: Library) -> Bool {
        let r = response(e, item.id, in: lib)
        return item.kind.isBubbled ? r?.needsReview == true : r?.points == nil
    }

    /// The questions that need the teacher, in test order: every written one, and
    /// bubbled ones with a mark the scanner wasn't sure of.
    func queue(in lib: Library) -> [TestItem] {
        test.items.filter { item in
            !item.kind.isBubbled || students.contains { response($0.id, item.id, in: lib)?.needsReview == true }
        }
    }

    /// The next student after `current` (wrapping round) still waiting on this question.
    func nextWaiting(after current: UUID?, on item: TestItem, in lib: Library) -> Enrollment? {
        let start = students.firstIndex { $0.id == current } ?? -1
        let n = students.count
        guard n > 0 else { return nil }
        for k in 1...n {
            let e = students[(start + k + n) % n]
            if e.id != current, waiting(e.id, on: item, in: lib) { return e }
        }
        return nil
    }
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
