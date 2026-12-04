// Organising courses: a course holds its classes (periods or sections) and
// shares its quizzes and tests between them. Teachers sometimes start with one
// course per class ("PHIL 109-A1", "PHIL 109-A3", …), each with the same module
// added. This file renames courses and classes, moves a class to another
// course, and combines two courses into one.
//
// Combining course S into course T:
// - Every class of S moves to T with everything that hangs off it: roster,
//   cards, teams, attendance, live-quiz history and test submissions (they
//   point at the class, so they simply come along).
// - Quizzes and tests that are duplicates (the same name, ignoring a " (2)"
//   suffix, and the same questions or items, e.g. one module added to both
//   courses) become one: T's copy stays, and S's history is pointed at it —
//   sessions' quiz id and the ids of the questions they asked; submissions'
//   test id, item ids and rubric criterion ids. Curves S's copy had for its
//   classes carry over; a course-wide curve of S's copy becomes a curve for
//   each of S's classes that took the test, so nobody's grade changes.
// - Everything else moves over, renamed "Name (2)" if T already has something
//   by that name with different content.
// - Paper tests carry a test number and a class number as codes on every
//   page. T keeps its numbers; anything of S's whose number is taken in T gets
//   the next free one, and if it had been printed (or scanned) the report says
//   which copies to reprint. When S's copy of a duplicate test had a different
//   number from T's, that number is kept as an alias on T's copy
//   (`PaperTest.formerNumbers`) so S's copies already printed still scan.
// - Then S, now empty, is deleted, and card clashes are fixed (moving whole
//   classes never puts two cards together, but it's cheap to make sure).
//
// Moving one class to another course uses the same rules for just that class:
// the quizzes and tests it has history in are matched to T's duplicates or,
// when T has none, copied into T, so its history stays attached. The source
// course stays (the app offers to combine instead when it's the last class).
//
// Everything here is a plain change to the library: the app makes it through
// `LibraryStore.update`, which stamps changed records and turns removed ones
// into deletions for syncing. A preview is the same change made on a copy.

import Foundation

/// What combining two courses (or moving a class) did, or will do.
public struct CourseMoveReport: Equatable, Sendable {
    public var sourceName: String
    public var targetName: String
    /// Classes that moved, by name, with their student counts.
    public var classes: [(name: String, students: Int)] = []
    /// Quizzes that were the same as one already in the target (by the target's name).
    public var mergedQuizzes: [String] = []
    /// Quizzes that moved over (moving a course) or were copied (moving one class), as they're now named.
    public var movedQuizzes: [String] = []
    public var mergedTests: [String] = []
    public var movedTests: [String] = []
    /// "Quiz 1 → Quiz 1 (2)" for things renamed because the target had a different one by that name.
    public var renamed: [String] = []
    /// Copies to print again, one sentence each ("Reprint Chapter 4 Test for A3: its pages carry the old class number.").
    public var reprints: [String] = []
    /// Anything else worth knowing (curves, grading scales).
    public var notes: [String] = []
    public var cardChanges: [CardChange] = []
    /// The source course was deleted (a combine).
    public var deletedSource = false
    /// One class was moved and the quizzes and tests it used were copied, not moved.
    public var copiedMaterial = false

    public init(sourceName: String, targetName: String) {
        self.sourceName = sourceName
        self.targetName = targetName
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.sourceName == b.sourceName && a.targetName == b.targetName
            && a.classes.map(\.name) == b.classes.map(\.name) && a.classes.map(\.students) == b.classes.map(\.students)
            && a.mergedQuizzes == b.mergedQuizzes && a.movedQuizzes == b.movedQuizzes && a.mergedTests == b.mergedTests
            && a.movedTests == b.movedTests && a.renamed == b.renamed && a.reprints == b.reprints && a.notes == b.notes
            && a.cardChanges == b.cardChanges && a.deletedSource == b.deletedSource && a.copiedMaterial == b.copiedMaterial
    }
}

extension Library {
    // MARK: Renaming

    /// Rename a course. Names can't be empty; surrounding spaces are dropped.
    public mutating func renameCourse(_ id: UUID, to name: String) throws {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { throw LibraryError.emptyName }
        guard let i = courses.firstIndex(where: { $0.id == id }) else { throw LibraryError.unknown }
        if courses[i].name != n { courses[i].name = n }
    }

    /// Rename a class. Names can't be empty; surrounding spaces are dropped.
    public mutating func renameClass(_ id: UUID, to name: String) throws {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { throw LibraryError.emptyName }
        guard let i = classes.firstIndex(where: { $0.id == id }) else { throw LibraryError.unknown }
        if classes[i].name != n { classes[i].name = n }
    }

    /// Creates a course with several classes at once (e.g. A1, A3, B1, B3), each with any pasted names.
    /// Classes with an empty name are skipped; a course always gets at least one class ("Class 1").
    @discardableResult
    public mutating func addCourse(name: String, classes list: [(name: String, pastedNames: String)]) -> Course {
        var course = Course(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        course.gradingScale = settingsRecord?.gradingScale
        courses.append(course)
        var made = 0
        for c in list where !c.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            addClass(to: course.id, name: c.name, pastedNames: c.pastedNames)
            made += 1
        }
        if made == 0 { addClass(to: course.id, name: "Class 1", pastedNames: list.first?.pastedNames ?? "") }
        return course
    }

    // MARK: Duplicates

    /// A quiz in `courseId` that's the same as `set`: same name (ignoring a " (2)" suffix and case) and the same questions.
    public func duplicate(of set: QuestionSet, in courseId: UUID) -> QuestionSet? {
        let name = Self.baseName(set.name)
        return questionSets(in: courseId).first { $0.id != set.id && Self.baseName($0.name) == name && Self.sameQuestions($0.questions, set.questions) }
    }

    /// A test in `courseId` that's the same as `test`: same name (ignoring a " (2)" suffix and case), instructions and items.
    public func duplicate(of test: PaperTest, in courseId: UUID) -> PaperTest? {
        let name = Self.baseName(test.name)
        return tests(in: courseId).first {
            $0.id != test.id && Self.baseName($0.name) == name && $0.instructions == test.instructions && Self.sameItems($0.items, test.items)
        }
    }

    /// "Week 3 quiz (2)" → "week 3 quiz".
    static func baseName(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = t.range(of: #"\s\(\d+\)$"#, options: .regularExpression) { t = String(t[..<r.lowerBound]) }
        return t.lowercased()
    }

    static func sameQuestions(_ a: [Question], _ b: [Question]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.text == $1.text && $0.options == $1.options && $0.correct == $1.correct && $0.tags == $1.tags && $0.graded == $1.graded }
    }

    private static let noId = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// An item with its ids blanked, to compare content.
    private static func content(_ item: TestItem) -> TestItem {
        var i = item
        i.id = noId
        i.rubric = i.rubric.map { var c = $0; c.id = noId; return c }
        return i
    }

    static func sameItems(_ a: [TestItem], _ b: [TestItem]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { content($0) == content($1) }
    }

    /// `name`, or "name (2)", "name (3)"… if a different quiz or test in the course already has it.
    private static func unique(_ name: String, taken: [String]) -> String {
        let used = Set(taken.map { $0.lowercased() })
        guard used.contains(name.lowercased()) else { return name }
        var stem = name.trimmingCharacters(in: .whitespaces)
        if let r = stem.range(of: #"\s\(\d+\)$"#, options: .regularExpression) { stem = String(stem[..<r.lowerBound]) }
        return (2...).lazy.map { "\(stem) (\($0))" }.first { !used.contains($0.lowercased()) }!
    }

    private static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        case 2: "\(names[0]) and \(names[1])"
        default: names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }

    private func testName(_ t: PaperTest) -> String { t.name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled test" : t.name }

    // MARK: Previews

    /// What combining would do, without doing it.
    public func previewCombine(_ sourceId: UUID, into targetId: UUID) throws -> CourseMoveReport {
        var copy = self
        return try copy.combineCourses(sourceId, into: targetId)
    }

    /// What moving a class would do, without doing it.
    public func previewMoveClass(_ classId: UUID, to targetId: UUID) throws -> CourseMoveReport {
        var copy = self
        return try copy.moveClass(classId, to: targetId)
    }

    // MARK: Combining

    /// Moves every class, quiz and test of `sourceId` into `targetId`, folds duplicates together, and deletes the
    /// emptied source course. See the top of this file for the rules.
    @discardableResult
    public mutating func combineCourses(_ sourceId: UUID, into targetId: UUID) throws -> CourseMoveReport {
        guard sourceId != targetId else { throw LibraryError.sameCourse }
        guard let source = course(sourceId), let target = course(targetId) else { throw LibraryError.unknown }
        var r = CourseMoveReport(sourceName: source.name, targetName: target.name)
        let movingClasses = classes(in: sourceId)
        let movingIds = Set(movingClasses.map(\.id))
        let sourceTests = tests(in: sourceId)

        // Classes first, so their period numbers are settled before anything else.
        for c in movingClasses {
            let printed = sourceTests.filter { t in t.printSettings != nil || submissions.contains { $0.testId == t.id && $0.classId == c.id } }
            moveClassRecord(c.id, to: targetId, printedTests: printed.map(testName), report: &r)
        }

        // Quizzes.
        var mergedQuiz = [UUID: UUID]()
        for q in questionSets(in: sourceId) {
            if let keep = duplicate(of: q, in: targetId) {
                mergedQuiz[q.id] = keep.id
                pointSessions(from: q, to: keep, onlyClasses: nil)
                questionSets.removeAll { $0.id == q.id }
                r.mergedQuizzes.append(keep.name)
            } else {
                let name = Self.unique(q.name, taken: questionSets(in: targetId).map(\.name))
                guard let i = questionSets.firstIndex(where: { $0.id == q.id }) else { continue }
                questionSets[i].courseId = targetId
                questionSets[i].name = name
                if name != q.name { r.renamed.append("\(q.name) → \(name)") }
                r.movedQuizzes.append(name)
            }
        }

        // Lessons move too, with their quiz blocks pointing at the combined quizzes.
        for i in lessons.indices where lessons[i].courseId == sourceId {
            lessons[i].courseId = targetId
            for k in lessons[i].items.indices {
                if case let .quiz(id, setId) = lessons[i].items[k], let keep = mergedQuiz[setId] { lessons[i].items[k] = .quiz(id: id, setId: keep) }
            }
        }

        // Tests: the ones that move keep their numbers where they can, then duplicates fold in (so a number kept
        // as an alias for old copies is never shadowed by a test moved in afterwards).
        var folds = [(drop: PaperTest, keep: PaperTest)]()
        for t in sourceTests {
            if let keep = duplicate(of: t, in: targetId) { folds.append((t, keep)); continue }
            moveTestRecord(t.id, to: targetId, sourceCourse: sourceId, report: &r)
        }
        for (drop, keep) in folds {
            foldTest(drop.id, into: keep.id, onlyClasses: movingIds, sourceCourse: sourceId, report: &r)
            tests.removeAll { $0.id == drop.id }
            r.mergedTests.append(testName(keep))
        }

        // The plan's units follow the target's, naming the combined quizzes and tests.
        let foldedTest = Dictionary(folds.map { ($0.drop.id, $0.keep.id) }, uniquingKeysWith: { a, _ in a })
        let sourcePlan = plan(for: sourceId)
        if !sourcePlan.isEmpty {
            var units = sourcePlan.units
            for u in units.indices { for s in units[u].sections.indices { for d in units[u].sections[s].days.indices {
                for k in units[u].sections[s].days[d].items.indices {
                    let ref = units[u].sections[s].days[d].items[k].ref
                    units[u].sections[s].days[d].items[k].ref = mergedQuiz[ref] ?? foldedTest[ref] ?? ref
                }
            } } }
            plans.removeAll { $0.courseId == sourceId }
            updatePlan(targetId) { $0.units += units }
        }

        if let scale = source.gradingScale, scale != target.gradingScale {
            r.notes.append("\(source.name) had its own grading scale. The combined course uses \(target.name)'s.")
        }
        courses.removeAll { $0.id == sourceId }
        r.deletedSource = true
        r.cardChanges = fixCardClashes()
        return r
    }

    /// Moves one class to another course. The quizzes and tests it has history in are matched to the target's
    /// duplicates, or copied into the target if it has none. The source course keeps everything else.
    @discardableResult
    public mutating func moveClass(_ classId: UUID, to targetId: UUID) throws -> CourseMoveReport {
        guard let cls = classGroup(classId), let source = course(cls.courseId), let target = course(targetId) else { throw LibraryError.unknown }
        guard cls.courseId != targetId else { throw LibraryError.sameCourse }
        var r = CourseMoveReport(sourceName: source.name, targetName: target.name)
        r.copiedMaterial = true
        let only: Set<UUID> = [classId]

        // Its quizzes (the ones it has played).
        let usedSets = Set(sessions.filter { $0.classId == classId }.map(\.setId))
        for q in questionSets(in: source.id) where usedSets.contains(q.id) {
            if let keep = duplicate(of: q, in: targetId) {
                pointSessions(from: q, to: keep, onlyClasses: only)
                r.mergedQuizzes.append(keep.name)
            } else {
                var copy = q
                copy.id = UUID()
                copy.courseId = targetId
                copy.name = Self.unique(q.name, taken: questionSets(in: targetId).map(\.name))
                copy.questions = q.questions.map { var x = $0; x.id = UUID(); return x }
                questionSets.append(copy)
                pointSessions(from: q, to: copy, onlyClasses: only)
                if copy.name != q.name { r.renamed.append("\(q.name) → \(copy.name)") }
                r.movedQuizzes.append(copy.name)
            }
        }

        // Its tests (the ones it has submissions for, or that were printed for the course).
        let sourceTests = tests(in: source.id)
        let printed = sourceTests.filter { t in t.printSettings != nil || submissions.contains { $0.testId == t.id && $0.classId == classId } }
        moveClassRecord(classId, to: targetId, printedTests: printed.map(testName), report: &r)
        let usedTests = Set(submissions.filter { $0.classId == classId }.map(\.testId))
        var folds = [(drop: PaperTest, keep: PaperTest)]()
        for t in sourceTests where usedTests.contains(t.id) {
            if let keep = duplicate(of: t, in: targetId) { folds.append((t, keep)); continue }
            // A copy with the same items (same ids, so its submissions need only the new test id).
            var copy = t
            copy.id = UUID()
            copy.courseId = targetId
            copy.name = Self.unique(t.name, taken: tests(in: targetId).map(\.name))
            copy.curves = nil
            copy.formerNumbers = nil
            if let c = t.curve(forClass: classId)?.curve { copy.curves = [classId: c] }
            tests.append(copy)
            for i in submissions.indices where submissions[i].testId == t.id && submissions[i].classId == classId { submissions[i].testId = copy.id }
            removeCurve(of: classId, fromTest: t.id)
            if copy.name != t.name { r.renamed.append("\(t.name) → \(copy.name)") }
            renumber(copy.id, in: targetId, classNames: [cls.name], report: &r)
            r.movedTests.append(testName(copy))
        }
        for (drop, keep) in folds {
            foldTest(drop.id, into: keep.id, onlyClasses: only, sourceCourse: source.id, report: &r)
            removeCurve(of: classId, fromTest: drop.id)
            r.mergedTests.append(testName(keep))
        }
        // Its place was in the old course's plan.
        if let i = classes.firstIndex(where: { $0.id == classId }) { classes[i].progress = nil }
        r.cardChanges = fixCardClashes()
        return r
    }

    // MARK: The pieces

    /// Moves a class record to the target, giving it the next free class number there if its own is taken.
    private mutating func moveClassRecord(_ id: UUID, to targetId: UUID, printedTests: [String], report r: inout CourseMoveReport) {
        guard let i = classes.firstIndex(where: { $0.id == id }) else { return }
        let old = classes[i]
        classes[i].courseId = targetId
        if let p = old.period {
            let used = Set(classes.filter { $0.courseId == targetId && $0.id != id }.compactMap(\.period))
            if used.contains(p) {
                classes[i].period = (1...).first { !used.contains($0) }!
                if !printedTests.isEmpty {
                    r.reprints.append("Reprint \(Self.list(printedTests)) for \(old.name): \(printedTests.count == 1 ? "its pages carry" : "their pages carry") the old class number.")
                }
            }
        }
        r.classes.append((old.name, roster(id).count))
    }

    /// Moves a test record to the target course, renaming and renumbering it if needed.
    private mutating func moveTestRecord(_ id: UUID, to targetId: UUID, sourceCourse: UUID, report r: inout CourseMoveReport) {
        guard let i = tests.firstIndex(where: { $0.id == id }) else { return }
        let old = tests[i]
        let name = Self.unique(old.name, taken: tests(in: targetId).map(\.name))
        tests[i].courseId = targetId
        tests[i].name = name
        // A course-wide curve was for the classes that are now moving with it: it stays course-wide.
        if var c = tests[i].curves, let all = c.removeValue(forKey: sourceCourse) {
            c[targetId] = all
            tests[i].curves = c
        }
        if name != old.name { r.renamed.append("\(old.name) → \(name)") }
        let classNames = classes.filter { c in submissions.contains { $0.testId == id && $0.classId == c.id } }.map(\.name).sorted()
        renumber(id, in: targetId, classNames: classNames, report: &r)
        r.movedTests.append(testName(tests[i]))
    }

    /// A test just arrived in a course: if its number is taken there, give it the next free one and say what to reprint.
    private mutating func renumber(_ id: UUID, in courseId: UUID, classNames: [String], report r: inout CourseMoveReport) {
        guard let i = tests.firstIndex(where: { $0.id == id }), let n = tests[i].number else { return }
        let others = tests.filter { $0.courseId == courseId && $0.id != id }
        let used = Set(others.compactMap(\.number))
        guard used.contains(n) else { return }
        let aliases = Set(others.flatMap { $0.formerNumbers ?? [] })
        tests[i].number = (1...).first { !used.contains($0) && !aliases.contains($0) }!
        let wasUsed = tests[i].printSettings != nil || submissions.contains { $0.testId == id }
        if wasUsed {
            let who = classNames.isEmpty ? "" : " for \(Self.list(classNames))"
            r.reprints.append("Reprint \(testName(tests[i]))\(who): its pages carry the old test number.")
        }
    }

    /// Points sessions that played `from` at `to` instead, including the ids of the questions they asked.
    private mutating func pointSessions(from: QuestionSet, to: QuestionSet, onlyClasses: Set<UUID>?) {
        var ids = [UUID: UUID]()
        for (a, b) in zip(from.questions, to.questions) { ids[a.id] = b.id }
        for i in sessions.indices where sessions[i].setId == from.id && (onlyClasses?.contains(sessions[i].classId) ?? true) {
            sessions[i].setId = to.id
            for j in sessions[i].asked.indices {
                let q = sessions[i].asked[j].question
                if let new = ids[q.id] ?? to.questions.first(where: { $0.text == q.text && $0.options == q.options })?.id {
                    sessions[i].asked[j].question.id = new
                }
            }
        }
    }

    /// Points the submissions of `onlyClasses` on test `dropId` at its duplicate `keepId` (item and rubric ids too),
    /// and carries over curves, print settings and the old test number.
    private mutating func foldTest(_ dropId: UUID, into keepId: UUID, onlyClasses: Set<UUID>, sourceCourse: UUID, report r: inout CourseMoveReport) {
        guard let drop = test(dropId), let k = tests.firstIndex(where: { $0.id == keepId }) else { return }
        var keep = tests[k]
        var itemIds = [UUID: UUID](), criteria = [UUID: UUID]()
        for (a, b) in zip(drop.items, keep.items) {
            itemIds[a.id] = b.id
            for (x, y) in zip(a.rubric, b.rubric) { criteria[x.id] = y.id }
        }
        var tookIt = Set<UUID>()
        for i in submissions.indices where submissions[i].testId == dropId && onlyClasses.contains(submissions[i].classId) {
            var s = submissions[i]
            s.testId = keepId
            s.responses = Dictionary(s.responses.map { id, resp -> (UUID, ItemResponse) in
                var resp = resp
                resp.rubricPoints = Dictionary(resp.rubricPoints.map { (criteria[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
                return (itemIds[id] ?? id, resp)
            }, uniquingKeysWith: { a, _ in a })
            submissions[i] = s
            tookIt.insert(s.classId)
        }
        let affected = classes.filter { tookIt.contains($0.id) }.map(\.name).sorted()

        // Curves: each moving class keeps the curve it had (its own, or the course-wide one), unless T's copy has one for it.
        var curves = keep.curves ?? [:]
        var curvedByCourse = [String]()
        for c in onlyClasses where curves[c] == nil {
            if let own = drop.curves?[c] {
                curves[c] = own
            } else if let all = drop.curves?[sourceCourse], tookIt.contains(c) {
                curves[c] = all
                if let name = classGroup(c)?.name { curvedByCourse.append(name) }
            }
        }
        keep.curves = curves.isEmpty ? nil : curves
        if !curvedByCourse.isEmpty {
            r.notes.append("\(testName(drop)) had a curve across \(r.sourceName). It's kept as a curve for \(Self.list(curvedByCourse.sorted())), so their grades don't change.")
        }

        // Print settings: the scanner lays pages out the way they were printed.
        if let dp = drop.printSettings {
            if var kp = keep.printSettings {
                kp.printedStyles.merge(dp.printedStyles) { mine, _ in mine }
                let sameLayout = kp.density == dp.density && kp.writingSpace == dp.writingSpace
                    && kp.sectionPerPage == dp.sectionPerPage && kp.doubleSided == dp.doubleSided
                keep.printSettings = kp
                if !sameLayout {
                    let who = affected.isEmpty ? "" : " for \(Self.list(affected))"
                    r.reprints.append("Reprint \(testName(keep))\(who): it was printed with different page settings.")
                }
            } else {
                keep.printSettings = dp
            }
        }

        // The old test number: printed copies carry it. Keep it as an alias when nothing else in the course uses it.
        let wasUsed = drop.printSettings != nil || !tookIt.isEmpty
        if keep.number == nil, let dn = drop.number,
           !tests.contains(where: { $0.courseId == keep.courseId && $0.id != keepId && $0.id != dropId && ($0.number == dn || ($0.formerNumbers ?? []).contains(dn)) }) {
            keep.number = dn // T's copy was never printed: it takes over the number S's copies carry
        } else if wasUsed, let dn = drop.number, dn != keep.number {
            let others = tests.filter { $0.courseId == keep.courseId && $0.id != keepId && $0.id != dropId }
            let clash = others.contains { $0.number == dn || ($0.formerNumbers ?? []).contains(dn) }
            if clash {
                let who = affected.isEmpty ? "" : " for \(Self.list(affected))"
                r.reprints.append("Reprint \(testName(keep))\(who): its pages carry the old test number.")
            } else if !(keep.formerNumbers ?? []).contains(dn) {
                keep.formerNumbers = (keep.formerNumbers ?? []) + [dn]
            }
        }
        tests[k] = keep
    }

    private mutating func removeCurve(of classId: UUID, fromTest testId: UUID) {
        guard let i = tests.firstIndex(where: { $0.id == testId }), tests[i].curves?[classId] != nil else { return }
        tests[i].curves?[classId] = nil
        if tests[i].curves?.isEmpty == true { tests[i].curves = nil }
    }
}

// MARK: Sorting names

/// Sorting students by surname. Names are written "First Last" (the last word is the surname, ignoring
/// suffixes like Jr. or III) or "Last, First". Particles ("van", "de") count as part of the first name:
/// "Ludwig van Beethoven" sorts under B.
public enum NameOrder {
    private static let suffixes: Set<String> = ["jr", "jr.", "sr", "sr.", "ii", "iii", "iv", "v"]

    /// The surname, then the rest: "Ada Lovelace" → "Lovelace Ada"; "Lovelace, Ada" → "Lovelace Ada".
    public static func key(_ name: String) -> String {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comma = t.firstIndex(of: ",") {
            let last = t[..<comma].trimmingCharacters(in: .whitespaces), first = t[t.index(after: comma)...].trimmingCharacters(in: .whitespaces)
            return last + " " + first
        }
        var words = t.split(separator: " ").map(String.init)
        while words.count > 2, let w = words.last, suffixes.contains(w.lowercased()) { words.removeLast() }
        guard words.count > 1 else { return t }
        return words.last! + " " + words.dropLast().joined(separator: " ")
    }

    /// Surname order, then first name; numbers in names compare as numbers.
    public static func precedes(_ a: String, _ b: String) -> Bool {
        let r = key(a).localizedStandardCompare(key(b))
        return r == .orderedSame ? a.localizedStandardCompare(b) == .orderedAscending : r == .orderedAscending
    }
}
