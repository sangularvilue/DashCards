import XCTest
@testable import DashCardsCore

final class LessonTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        return try Data(contentsOf: dir.appendingPathComponent(name))
    }

    // MARK: ZIP

    func testZipReadsDeflatedEntries() throws {
        // deck.pptx was written by python-pptx, which deflates every entry.
        let zip = try ZipReader(data: fixture("deck.pptx"))
        XCTAssertTrue(zip.entries.contains { $0.method == 8 })
        let xml = String(decoding: try zip.read("ppt/presentation.xml"), as: UTF8.self)
        XCTAssertTrue(xml.contains("<p:sldIdLst>"))
        let png = try zip.read("ppt/media/image1.png")
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    func testZipRoundTripStored() throws {
        let files: [(path: String, data: Data)] = [("a.txt", Data("hello".utf8)), ("dir/b.bin", Data((0..<300).map { UInt8($0 % 256) })), ("empty", Data())]
        let zip = try ZipReader(data: ZipWriter.archive(files))
        XCTAssertEqual(zip.entries.map(\.path), ["a.txt", "dir/b.bin", "empty"])
        for f in files { XCTAssertEqual(try zip.read(f.path), f.data) }
        XCTAssertThrowsError(try zip.read("nope"))
    }

    func testZipRejectsJunk() {
        XCTAssertThrowsError(try ZipReader(data: Data("not a zip at all, just text that is long enough".utf8)))
        XCTAssertThrowsError(try ZipReader(data: Data()))
    }

    func testInflateMatchesFoundation() throws {
        let text = Data(String(repeating: "DashCards lessons ", count: 500).utf8)
        // NSData's zlib is raw DEFLATE too.
        let raw = try (text as NSData).compressed(using: .zlib) as Data
        XCTAssertEqual(try ZipReader.inflate(raw, size: text.count), text)
        XCTAssertThrowsError(try ZipReader.inflate(raw, size: text.count + 1))
    }

    // MARK: PowerPoint

    func testPPTXOutline() throws {
        let o = try PPTXOutline.read(fixture("deck.pptx"))
        XCTAssertEqual(o.kind, .powerPoint)
        XCTAssertEqual(o.slides.count, 5)
        XCTAssertEqual(o.slides.map(\.title), ["The Roman Republic", "Consuls", "The Senate", "Assemblies", "Recap"])
        XCTAssertEqual(o.slides[0].notes, "Welcome everyone. Cards out.")
        XCTAssertEqual(o.slides[1].notes, "Ask: why two? Stress the veto.")
        XCTAssertNil(o.slides[2].notes)
        XCTAssertEqual(o.slides[3].notes, "Point out the unfairness.\nSecond line of notes.")
        XCTAssertEqual(o.slides[1].media, ["ppt/media/image1.png"])
        XCTAssertTrue(o.slides[1].text.contains("Each could veto the other"))
        XCTAssertEqual(o.aspect ?? 0, 16.0 / 9.0, accuracy: 0.01)
    }

    func testPPTXOrderFollowsPresentationNotFileNames() throws {
        // Slide files are numbered in creation order; the show order is sldIdLst. Build one where they differ.
        func slide(_ title: String) -> Data {
            Data("""
            <p:sld xmlns:a="a" xmlns:p="p" xmlns:r="r"><p:cSld><p:spTree><p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>\
            <p:txBody><a:p><a:r><a:t>\(title)</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>
            """.utf8)
        }
        let pres = Data("""
        <p:presentation xmlns:p="p" xmlns:r="r"><p:sldIdLst><p:sldId id="1" r:id="rB"/><p:sldId id="2" r:id="rA"/></p:sldIdLst><p:sldSz cx="9144000" cy="6858000"/></p:presentation>
        """.utf8)
        let rels = Data("""
        <Relationships><Relationship Id="rA" Target="slides/slide1.xml"/><Relationship Id="rB" Target="/ppt/slides/slide2.xml"/></Relationships>
        """.utf8)
        let zip = ZipWriter.archive([("ppt/presentation.xml", pres), ("ppt/_rels/presentation.xml.rels", rels),
                                     ("ppt/slides/slide1.xml", slide("First made")), ("ppt/slides/slide2.xml", slide("Shown first"))])
        let o = try PPTXOutline.read(zip)
        XCTAssertEqual(o.slides.map(\.title), ["Shown first", "First made"])
        XCTAssertEqual(o.aspect ?? 0, 4.0 / 3.0, accuracy: 0.01)
    }

    func testNotAPresentation() {
        XCTAssertThrowsError(try PPTXOutline.read(ZipWriter.archive([("word/document.xml", Data("<w/>".utf8))])))
        XCTAssertThrowsError(try PPTXOutline.read(Data("%PDF-1.4".utf8)))
    }

    func testResolveTargets() {
        XCTAssertEqual(PPTXOutline.resolve("../media/image1.png", from: "ppt/slides/slide1.xml"), "ppt/media/image1.png")
        XCTAssertEqual(PPTXOutline.resolve("slides/slide1.xml", from: "ppt/presentation.xml"), "ppt/slides/slide1.xml")
        XCTAssertEqual(PPTXOutline.resolve("/ppt/x.xml", from: "ppt/presentation.xml"), "ppt/x.xml")
    }

    func testPairingSkipsHiddenSlidesWhenTheExportDid() {
        var o = DeckOutline(kind: .powerPoint, slides: (1...4).map { DeckSlide(number: $0, title: "S\($0)") })
        o.slides[1].hidden = true
        XCTAssertEqual(o.pair(pageCount: 3).map { $0?.title }, ["S1", "S3", "S4"])
        XCTAssertEqual(o.pair(pageCount: 4).map { $0?.title }, ["S1", "S2", "S3", "S4"])
        XCTAssertEqual(o.pair(pageCount: 5).map { $0?.title }, ["S1", "S2", "S3", "S4", nil])
    }

    // MARK: PDF

    func testPDFDeckRendersAtAnySize() throws {
        let deck = try PDFDeck(data: fixture("deck.pdf"))
        XCTAssertEqual(deck.pageCount, 5)
        XCTAssertEqual(deck.aspect(), 16.0 / 9.0, accuracy: 0.001)
        // A 4K projector: drawn at 3840 × 2160, from the vector page.
        let big = try XCTUnwrap(deck.render(1, fitting: CGSize(width: 3840, height: 2400)))
        XCTAssertEqual(big.width, 3840)
        XCTAssertEqual(big.height, 2160)
        // A thumbnail, letterboxed by size only (no cropping).
        let small = try XCTUnwrap(deck.render(0, fitting: CGSize(width: 200, height: 200)))
        XCTAssertEqual(small.width, 200)
        XCTAssertEqual(small.height, 113)
        XCTAssertEqual(deck.titles().first ?? nil, "The Roman Republic")
    }

    func testPDFRejectsJunk() {
        XCTAssertThrowsError(try PDFDeck(data: Data("hello".utf8)))
    }

    // MARK: Google Slides

    func testGoogleSlidesLinks() {
        let id = "1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-abc"
        let shapes = [
            "https://docs.google.com/presentation/d/\(id)/edit#slide=id.p",
            "https://docs.google.com/presentation/d/\(id)/edit?usp=sharing",
            "https://docs.google.com/presentation/d/\(id)/edit#slide=id.g12ab34_0_5",
            "https://docs.google.com/presentation/d/\(id)/present?slide=id.p",
            "https://docs.google.com/presentation/d/\(id)/pub?start=false",
            "https://docs.google.com/presentation/u/1/d/\(id)/edit",
            "https://docs.google.com/presentation/d/\(id)",
            "  https://docs.google.com/presentation/d/\(id)/view  \n",
            "https://drive.google.com/file/d/\(id)/view",
            "https://drive.google.com/open?id=\(id)",
            id,
        ]
        for s in shapes { XCTAssertEqual(GoogleSlidesLink.deckId(from: s), id, s) }
        XCTAssertEqual(GoogleSlidesLink.deckId(from: "https://docs.google.com/presentation/d/e/2PACX-1vQabcdefghijk/pub?start=false"), "e/2PACX-1vQabcdefghijk")
        for bad in ["https://example.com/presentation/d/\(id)/edit", "https://docs.google.com/document/d/\(id)/edit", "hello", "", "https://docs.google.com/presentation/"] {
            XCTAssertNil(GoogleSlidesLink.deckId(from: bad), bad)
        }
        XCTAssertEqual(GoogleSlidesLink.exportURL(deckId: id, format: "pdf").absoluteString, "https://docs.google.com/presentation/d/\(id)/export/pdf")
        XCTAssertEqual(GoogleSlidesLink.exportURL(deckId: "e/2PACX-1", format: "pdf").absoluteString, "https://docs.google.com/presentation/d/e/2PACX-1/pub?output=pdf")
        XCTAssertTrue(GoogleSlidesLink.looksLike("pdf", data: Data("%PDF-1.7".utf8)))
        XCTAssertFalse(GoogleSlidesLink.looksLike("pdf", data: Data("<!DOCTYPE html><html>Sign in".utf8)))
    }

    // MARK: Model, plan and sync

    private func sampleLesson(_ lib: inout Library) -> (Lesson, QuestionSet) {
        let course = lib.courses[0]
        let quiz = lib.questionSets(in: course.id)[0]
        let poll = Question(text: "Which was fairest?", options: ["Consuls", "Senate", "Assemblies"], correct: nil)
        let keyed = Question(text: "How many consuls?", options: ["1", "2", "3"], correct: 1)
        var lesson = lib.addLesson(to: course.id, name: "Roman Republic")
        lesson.items = [.quiz(id: UUID(), setId: quiz.id), .slide(LessonSlide(title: "One")), .question(poll),
                        .slide(LessonSlide(title: "Two")), .question(keyed)]
        lib.save(lesson)
        return (lesson, quiz)
    }

    func testPlanFlattensQuizBlocks() {
        var lib = Library.sample()
        let (lesson, quiz) = sampleLesson(&lib)
        let plan = LessonPlan(lesson: lesson, library: lib)
        XCTAssertEqual(plan.questions.count, quiz.questions.count + 2)
        XCTAssertEqual(plan.steps.count, quiz.questions.count + 4)
        XCTAssertEqual(plan.steps[0].quizName, quiz.name)
        XCTAssertEqual(plan.steps[0].positionInQuiz, 1)
        XCTAssertEqual(plan.steps[0].quizCount, quiz.questions.count)
        XCTAssertEqual(plan.questions[0].id, quiz.questions[0].id) // asked as the quiz's own questions, so results compare
        XCTAssertEqual(plan.step(forQuestion: quiz.questions.count), quiz.questions.count + 1)
        if case .slide(let s) = plan.steps[quiz.questions.count].kind { XCTAssertEqual(s.title, "One") } else { XCTFail() }
        // A quiz deleted later just drops out.
        lib.deleteQuestionSet(quiz.id)
        XCTAssertEqual(LessonPlan(lesson: lesson, library: lib).questions.count, 2)
    }

    // MARK: Game mode across a lesson

    private func gameLesson(_ items: [LessonItem], quizQuestions: [Question]) -> LessonPlan {
        var lib = Library()
        let (course, _) = lib.addCourse(name: "Logic", firstClassName: "1st", pastedNames: "Ada")
        lib.addQuestionSet(to: course.id, name: "Quiz", questions: quizQuestions)
        let setId = lib.questionSets(in: course.id)[0].id
        let resolved = items.map { item -> LessonItem in
            if case .quiz(let id, _) = item { return .quiz(id: id, setId: setId) }
            return item
        }
        return LessonPlan(lesson: Lesson(courseId: course.id, name: "L", items: resolved), library: lib)
    }

    func testFinalLeaderboardOnlyWhenTheLessonDoesNotEndWithAQuiz() {
        let keyed = Question(text: "K", options: ["a", "b"], correct: 0)
        let opinion = Question(text: "O", options: ["a", "b"], correct: nil)
        var check = Question(text: "C", options: ["a", "b"], correct: 0)
        check.graded = false
        let quiz = [Question(text: "Q1", options: ["a", "b"], correct: 0), Question(text: "Q2", options: ["a", "b"], correct: 1)]
        let slide = LessonItem.slide(LessonSlide(title: "S"))
        let block = LessonItem.quiz(id: UUID(), setId: UUID())

        // Ends with the quiz: its own end is the podium.
        var p = gameLesson([slide, .question(opinion), block], quizQuestions: quiz)
        XCTAssertTrue(p.endsWithQuiz)
        p.addFinalLeaderboardIfNeeded()
        XCTAssertNotEqual(p.steps.last?.kind, .leaderboard)

        // Ends with slides (the teacher's deck): a Leaderboard step at the end.
        p = gameLesson([block, slide, .question(opinion), slide], quizQuestions: quiz)
        XCTAssertTrue(p.needsFinalLeaderboard)
        p.addFinalLeaderboardIfNeeded()
        p.addFinalLeaderboardIfNeeded() // once
        XCTAssertEqual(p.steps.filter { $0.kind == .leaderboard }.count, 1)
        XCTAssertEqual(p.steps.last?.kind, .leaderboard)

        // A standalone scored question after the quiz: the game doesn't end with the quiz.
        p = gameLesson([block, slide, .question(keyed)], quizQuestions: quiz)
        XCTAssertTrue(p.needsFinalLeaderboard)

        // Nothing scores (opinions and quick checks): no leaderboard at all.
        p = gameLesson([slide, .question(opinion), .question(check), slide], quizQuestions: quiz)
        XCTAssertFalse(p.needsFinalLeaderboard)
    }

    func testScoreboardPacing() {
        var check = Question(text: "C", options: ["a", "b"], correct: 0)
        check.graded = false
        let opinion = Question(text: "O", options: ["a", "b"], correct: nil)
        let keyed = Question(text: "K", options: ["a", "b"], correct: 0)
        let quiz = [Question(text: "Q1", options: ["a", "b"], correct: 0), Question(text: "Q2", options: ["a", "b"], correct: 1), check]
        let slide = LessonItem.slide(LessonSlide(title: "S"))
        // Questions: 0 Q1, 1 Q2, 2 check (block one) · 3 opinion · 4 keyed · 5 Q1, 6 Q2, 7 check (block two)
        let p = gameLesson([.quiz(id: UUID(), setId: UUID()), slide, .question(opinion), .question(keyed), .quiz(id: UUID(), setId: UUID())],
                           quizQuestions: quiz)
        XCTAssertEqual(p.questions.count, 8)
        XCTAssertEqual(p.scoreboardAfter(.eachQuestion), [0, 1, 4, 5, 6])
        // The end of each block, even though its last question is a quick check.
        XCTAssertEqual(p.scoreboardAfter(.endOfQuiz), [2, 7])
        XCTAssertEqual(p.scoreboardAfter(.end), [])
    }

    func testScoresAddUpAcrossTheWholeLesson() {
        let a = UUID(), b = UUID()
        var check = Question(text: "C", options: ["x", "y"], correct: 0)
        check.graded = false
        let qs = [Question(text: "Quiz 1", options: ["x", "y"], correct: 0), Question(text: "Opinion", options: ["x", "y"], correct: nil),
                  check, Question(text: "Standalone", options: ["x", "y"], correct: 1)]
        let asked = qs.map { q in
            AskedQuestion(question: q, openedAt: Date(), lockedAt: Date(), timerSec: 0, rosterIds: [a, b],
                          responses: [StudentResponse(enrollmentId: a, answer: 0, rtMs: 100, changes: 0),
                                      StudentResponse(enrollmentId: b, answer: 1, rtMs: 100, changes: 0)])
        }
        // Quiz question and standalone keyed question count; the opinion and the quick check don't.
        XCTAssertEqual(GameScoring.studentScores(asked, speedBonus: false), [a: 1000, b: 1000])
        let x = Team(name: "X"), y = Team(name: "Y")
        let game = TeamGame(rule: .total, teams: [x, y], teamOf: [a: x.id, b: y.id])
        // Gains since the last scoreboard (after question 1), not just the last question.
        let st = GameScoring.teamStandings(asked, game: game, speedBonus: false, since: 1)
        XCTAssertEqual(st.first { $0.team.id == y.id }?.gained, 1000)
        XCTAssertEqual(st.first { $0.team.id == x.id }?.gained, 0)
    }

    func testInsertMoveAndAttachPages() {
        var l = Lesson(courseId: UUID(), name: "L", items: [.slide(LessonSlide(title: "A")), .slide(LessonSlide(title: "B"))])
        let q = Question(text: "Poll", options: ["Yes", "No"], correct: nil)
        l.insert([.question(q)], after: l.items[0].id)
        XCTAssertEqual(l.items.map(\.id)[1], q.id)
        l.insert([.slide(LessonSlide(title: "C"))], after: nil)
        XCTAssertEqual(l.items.count, 4)
        let n = l.attachPages(file: "deck-1.pdf", pageCount: 4, aspect: 16 / 9, titles: [nil, nil, nil, "D"])
        XCTAssertEqual(n, 4)
        let slides = l.items.compactMap(\.slide)
        XCTAssertEqual(slides.map(\.page), [0, 1, 2, 3]) // the question in between is skipped; page 4 is a new slide
        XCTAssertEqual(slides.last?.title, "D")
        XCTAssertEqual(l.slideFiles, ["deck-1.pdf"])
        l.remove(q.id)
        XCTAssertNil(l.items.first { $0.id == q.id })
    }

    func testLessonsSyncAndSurviveJSON() throws {
        var a = Library.sample()
        let before = a
        let (lesson, _) = sampleLesson(&a)
        a.stampChanges(from: before, at: 10)
        var b = Library.sample()
        b.courses = a.courses; b.classes = a.classes; b.questionSets = a.questionSets
        let bundle = a.changes(for: b.manifest())
        XCTAssertEqual(bundle.lessons?.map(\.id), [lesson.id])
        b.merge(bundle)
        XCTAssertEqual(b.lesson(lesson.id)?.items, lesson.items)

        // Delete syncs too.
        let beforeDelete = a
        a.deleteLesson(lesson.id)
        a.stampChanges(from: beforeDelete, at: 20)
        b.merge(a.changes(for: b.manifest()))
        XCTAssertNil(b.lesson(lesson.id))

        // JSON, and older libraries without lessons still load.
        let round = try Library.decode(try a.encoded())
        XCTAssertEqual(round.lessons, a.lessons)
        var withLesson = Library.sample()
        _ = sampleLesson(&withLesson)
        XCTAssertEqual(try Library.decode(try withLesson.encoded()).lessons.map(\.items), withLesson.lessons.map(\.items)) // dates are saved to the second
    }

    // MARK: Resume / start fresh

    private func run(_ lesson: Lesson, classId: UUID, asking qs: [Question], at step: LessonStep?, position: Int?, finished: Bool? = nil,
                     ended: Date = Date()) -> Session {
        var s = Session(classId: classId, setId: lesson.id, setName: lesson.name, game: false, speedBonus: false)
        s.lessonId = lesson.id
        s.asked = qs.map { AskedQuestion(question: $0, openedAt: Date(), lockedAt: Date(), timerSec: 0, rosterIds: [], responses: []) }
        s.lessonStepId = step?.id
        s.lessonPosition = position
        s.lessonFinished = finished
        s.endedAt = ended
        return s
    }

    func testResumeFindsWhereTheClassStopped() {
        var lib = Library.sample()
        let (lesson, quiz) = sampleLesson(&lib)
        let plan = LessonPlan(lesson: lesson, library: lib)
        let cls = lib.classes(in: lesson.courseId)[0].id
        let other = UUID()
        let slideOne = quiz.questions.count // the first slide comes after the quiz block
        let s = run(lesson, classId: cls, asking: Array(quiz.questions), at: plan.steps[slideOne], position: slideOne)
        lib.save(s)
        lib.save(run(lesson, classId: other, asking: [], at: nil, position: 0))
        XCTAssertEqual(lib.runs(ofLesson: lesson.id, classId: cls).map(\.id), [s.id])
        XCTAssertEqual(lib.lastRun(ofLesson: lesson.id, classId: cls)?.id, s.id)

        let r = plan.resume(s)
        XCTAssertEqual(r.position, slideOne)
        XCTAssertEqual(r.answered, quiz.questions.count)
        XCTAssertEqual(r.questionCount, quiz.questions.count + 2)
        XCTAssertEqual(r.whereLabel, "Slide 1 of 2")
        XCTAssertEqual(r.summary, "Slide 1 of 2 · \(quiz.questions.count) of \(quiz.questions.count + 2) questions answered")
        XCTAssertFalse(r.finished)

        // The step id wins over the number, so a slide inserted earlier doesn't move the resume point.
        var edited = lesson
        edited.items.insert(.slide(LessonSlide(title: "New")), at: 0)
        let plan2 = LessonPlan(lesson: edited, library: lib)
        XCTAssertEqual(plan2.resumePosition(of: s), slideOne + 1)
        // Without the step, the number is clamped to the deck.
        var lost = s
        lost.lessonStepId = "gone"
        lost.lessonPosition = 999
        XCTAssertEqual(plan.resumePosition(of: lost), plan.steps.count - 1)
        // A run saved before positions were kept: where its last question was.
        lost.lessonPosition = nil
        XCTAssertEqual(plan.resumePosition(of: lost), quiz.questions.count - 1)
        lost.asked = []
        XCTAssertEqual(plan.resumePosition(of: lost), 0)

        // A finished run resumes from the start, with its answers.
        var done = s
        done.lessonFinished = true
        XCTAssertEqual(plan.resume(done).position, 0)
        XCTAssertEqual(plan.resume(done).stoppedAt, slideOne)
        XCTAssertTrue(plan.resume(done).summary.hasPrefix("Finished"))
        XCTAssertEqual(plan.whereLabel(plan.step(forQuestion: quiz.questions.count + 1)!), "Question \(quiz.questions.count + 2) of \(quiz.questions.count + 2)")
    }

    func testLatestRunIsResumedAndStartFreshClearsOnlyThatClass() throws {
        var lib = Library.sample()
        let (lesson, quiz) = sampleLesson(&lib)
        let cls = lib.classes(in: lesson.courseId)[0].id
        let other = UUID()
        let old = run(lesson, classId: cls, asking: [quiz.questions[0]], at: nil, position: 1, ended: Date(timeIntervalSince1970: 1000))
        let new = run(lesson, classId: cls, asking: [quiz.questions[0]], at: nil, position: 2, ended: Date(timeIntervalSince1970: 5000))
        let elsewhere = run(lesson, classId: other, asking: [], at: nil, position: 3)
        lib.save(new); lib.save(old); lib.save(elsewhere)
        XCTAssertEqual(lib.lastRun(ofLesson: lesson.id, classId: cls)?.id, new.id)

        // Fields survive JSON and sync.
        let before = lib
        var a = lib
        a.stampChanges(from: Library(), at: 5)
        let round = try Library.decode(try a.encoded())
        XCTAssertEqual(round.sessions.first { $0.id == new.id }?.lessonPosition, 2)

        XCTAssertEqual(lib.deleteRuns(ofLesson: lesson.id, classId: cls), 2)
        XCTAssertNil(lib.lastRun(ofLesson: lesson.id, classId: cls))
        XCTAssertEqual(lib.lastRun(ofLesson: lesson.id, classId: other)?.id, elsewhere.id)

        // The deletion syncs to another device.
        var b = before
        b.stampChanges(from: Library(), at: 5)
        var c = b
        let pre = c
        XCTAssertEqual(c.deleteRuns(ofLesson: lesson.id, classId: cls), 2)
        c.stampChanges(from: pre, at: 10)
        b.merge(c.changes(for: b.manifest()))
        XCTAssertNil(b.lastRun(ofLesson: lesson.id, classId: cls))
    }

    func testSlideFilesTravelOnlyWithSafePaths() throws {
        let lesson = UUID(), deck = UUID(), slide = UUID()
        let pdf = SyncMessage.slideFile(path: "\(lesson.uuidString)/deck-\(deck.uuidString).pdf", data: Data("%PDF-1.7 ...".utf8))
        XCTAssertEqual(try SyncMessage(pdf.encoded()), pdf)
        let png = SyncMessage.slideFile(path: "\(lesson.uuidString)/\(slide.uuidString).png", data: Data([0x89, 0x50]))
        XCTAssertEqual(try SyncMessage(png.encoded()), png)
        for bad in ["../etc/passwd", "\(lesson.uuidString)/../x.pdf", "\(lesson.uuidString)/deck-x.pdf", "\(lesson.uuidString)/\(slide.uuidString).exe", "\(lesson.uuidString)"] {
            XCTAssertFalse(SyncMessage.isValidSlidePath(bad), bad)
            XCTAssertThrowsError(try SyncMessage(SyncMessage.slideFile(path: bad, data: Data()).encoded()))
        }
    }

    func testDeletingCourseDeletesLessonsAndCombiningMovesThem() throws {
        var lib = Library.sample()
        let (lesson, _) = sampleLesson(&lib)
        lib.deleteCourse(lesson.courseId)
        XCTAssertTrue(lib.lessons.isEmpty)
    }
}

final class BreakUpQuizTests: XCTestCase {
    private func lesson(slides: Int, quizAt: Int) -> (Lesson, UUID) {
        var items = (0..<slides).map { LessonItem.slide(LessonSlide(title: "S\($0 + 1)")) }
        let block = UUID()
        items.insert(.quiz(id: block, setId: UUID()), at: quizAt)
        return (Lesson(courseId: UUID(), name: "L", items: items), block)
    }
    private let qs = (1...3).map { Question(text: "Q\($0)", options: ["a", "b"], correct: 0) }

    private func shape(_ l: Lesson) -> [String] {
        l.items.map { $0.slide?.title ?? $0.question?.text ?? "quiz" }
    }

    func testBreakUpInPlace() {
        var (l, block) = lesson(slides: 2, quizAt: 1)
        let ids = l.breakUpQuiz(block, questions: qs)
        XCTAssertEqual(shape(l), ["S1", "Q1", "Q2", "Q3", "S2"])
        XCTAssertEqual(ids.count, 3)
        XCTAssertTrue(Set(ids).isDisjoint(with: qs.map(\.id))) // fresh ids
    }

    func testMoveAfterSlideKeepsPlacementOrder() {
        var (l, block) = lesson(slides: 4, quizAt: 0)
        let ids = l.breakUpQuiz(block, questions: qs)
        let slide3 = l.items.first { $0.slide?.title == "S3" }!.id
        let slide1 = l.items.first { $0.slide?.title == "S1" }!.id
        l.move(ids[0], afterSlide: slide3)
        l.move(ids[1], afterSlide: slide3)
        l.move(ids[2], afterSlide: slide1)
        XCTAssertEqual(shape(l), ["S1", "Q3", "S2", "S3", "Q1", "Q2", "S4"])
    }

    func testNudge() {
        var (l, block) = lesson(slides: 2, quizAt: 2)
        let ids = l.breakUpQuiz(block, questions: Array(qs.prefix(1)))
        l.nudge(ids[0], by: -1)
        XCTAssertEqual(shape(l), ["S1", "Q1", "S2"])
        l.nudge(ids[0], by: -5)
        XCTAssertEqual(shape(l), ["Q1", "S1", "S2"])
    }

    /// Insert ▸ Question from a quiz: a copy of everything but the id.
    func testLessonCopyKeepsEverythingButTheId() {
        let q = Question(text: "Q", options: ["a", "b", "c"], correct: 2)
        var c = q.lessonCopy
        XCTAssertNotEqual(c.id, q.id)
        c.id = q.id
        XCTAssertEqual(c, q)
    }
}
