import XCTest
@testable import DashCardsCore

final class SharedFileTests: XCTestCase {
    private let pdf = Data((0..<5000).map { UInt8($0 % 251) })
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4])

    /// A course with a quiz, a test and a presentation: the quiz asked twice, PDF slides with notes,
    /// a PNG slide, an opinion question, and a slide whose picture isn't on this device.
    private func sample() -> (Library, Lesson, QuestionSet, PaperTest) {
        var lib = Library()
        let (course, _) = lib.addCourse(name: "English 9", firstClassName: "3rd Period", pastedNames: "Ada\nGrace")
        let set = lib.addQuestionSet(to: course.id, name: "Warm-up", questions: [
            Question(text: "Who wrote the Odyssey?", options: ["Homer", "Virgil"], correct: 0, tags: ["authors"]),
            Question(text: "Odysseus is king of…", options: ["Sparta", "Ithaca", "Troy"], correct: 1, graded: false),
        ])
        let test = PaperTest(courseId: course.id, name: "Odyssey test", instructions: "Pen only.", items: [
            TestItem(kind: .multipleChoice, prompt: "Who is Penelope?", options: ["His wife", "His mother"], correct: 0, points: 2),
        ])
        lib.save(test)
        let lesson = Lesson(courseId: course.id, name: "The Odyssey", items: [
            .quiz(id: UUID(), setId: set.id),
            .slide(LessonSlide(file: "deck-A.pdf", page: 0, title: "Books 1–4", notes: "Ask about Homer", text: "Books 1–4", aspect: 16.0 / 9)),
            .slide(LessonSlide(file: "deck-A.pdf", page: 1, title: "Ithaca")),
            .question(Question(text: "Is Odysseus a hero?", options: ["Yes", "No"], correct: nil)),
            .slide(LessonSlide(file: "slide-B.png", title: "Map", notes: "Point at Troy")),
            .slide(LessonSlide(file: "deck-gone.pdf", page: 3, title: "Elsewhere", text: "Not here")),
            .quiz(id: UUID(), setId: set.id),
        ])
        lib.save(lesson)
        return (lib, lesson, set, lib.tests(in: course.id)[0])
    }

    private func presentation(_ lib: Library, _ lesson: Lesson, notes: Bool = true) -> SharedPresentation {
        SharedPresentation.make(lesson, library: lib, folder: "p1", includeNotes: notes) { ["deck-A.pdf": pdf, "slide-B.png": png][$0] }
    }

    private func pack(_ lib: Library, _ lesson: Lesson, _ set: QuestionSet, _ test: PaperTest) -> SharedFile {
        SharedFile(title: "Odyssey pack", summary: "Books 1–4", subject: "English", author: "Ms Rivera", contents: [
            .quiz(SharedQuiz(name: set.name, questions: set.questions)),
            .test(ModuleTest(name: test.name, instructions: test.instructions, items: test.items)),
            .presentation(presentation(lib, lesson)),
        ])
    }

    func testRoundTrip() throws {
        let (lib, lesson, set, test) = sample()
        let file = pack(lib, lesson, set, test)
        let data = try file.archive()
        let back = try SharedFile.read(data)
        XCTAssertEqual(back, file)
        XCTAssertEqual(back.format, "dashcards")
        XCTAssertEqual(back.license, "CC BY 4.0")
        XCTAssertEqual(back.contentsSummary, "1 quiz, 1 test and 1 presentation")
        let p = try XCTUnwrap(back.presentations.first)
        XCTAssertEqual(p.files["deck-A.pdf"], pdf)
        XCTAssertEqual(p.files["slide-B.png"], png)
        XCTAssertEqual(p.files.count, 2)
        XCTAssertEqual(back.tests.first?.items, test.items)
        // One quiz, asked twice, is carried once.
        XCTAssertEqual(p.quizzes, [SharedQuiz(name: "Warm-up", questions: set.questions)])
        XCTAssertEqual(p.items.filter { $0.type == .quiz }.map(\.quiz), [0, 0])
        XCTAssertEqual(p.slideCount, 4)
        XCTAssertEqual(p.notesCount, 2)
        XCTAssertEqual(p.items.compactMap(\.slide).map(\.notes), lesson.items.compactMap(\.slide).map(\.notes))
        // The slide whose picture isn't here goes as its text.
        let gone = p.items.compactMap(\.slide).first { $0.title == "Elsewhere" }
        XCTAssertNil(gone?.file)
        XCTAssertEqual(gone?.text, "Not here")
        // Plain ZIP: anyone can look inside.
        let zip = try ZipReader(data: data)
        XCTAssertEqual(zip.entries.map(\.path), ["dashcards.json", "files/p1/deck-A.pdf", "files/p1/slide-B.png"])
        XCTAssertEqual(try SharedFile.open(data), file)
    }

    func testWithoutNotes() throws {
        let (lib, lesson, _, _) = sample()
        let file = SharedFile(title: "T", contents: [.presentation(presentation(lib, lesson, notes: false))])
        let p = try XCTUnwrap(SharedFile.read(file.archive()).presentations.first)
        XCTAssertEqual(p.notesCount, 0)
    }

    func testNothingAboutStudents() throws {
        let (lib, lesson, set, test) = sample()
        let json = String(decoding: try ZipReader(data: pack(lib, lesson, set, test).archive()).read("dashcards.json"), as: UTF8.self)
        for s in ["Ada", "Grace", "3rd Period", "English 9"] { XCTAssertFalse(json.contains(s), s) }
    }

    func testAddToAnotherCourse() throws {
        let (lib, lesson, set, test) = sample()
        let file = try SharedFile.read(pack(lib, lesson, set, test).archive())
        var other = Library()
        let (course, _) = other.addCourse(name: "Classics", firstClassName: "A1")
        let lessonId = UUID()
        let r = other.addShared(file, to: course.id, lessonIds: [2: lessonId])
        XCTAssertEqual(r.addedQuizzes, ["Warm-up"])   // the presentation's copy is the same quiz, so it's used
        XCTAssertEqual(r.addedTests, ["Odyssey test"])
        XCTAssertEqual(r.reusedQuizzes, [])
        XCTAssertEqual(r.lessons.map(\.id), [lessonId])
        XCTAssertEqual(r.sentence, "Added Warm-up, Odyssey test and The Odyssey.")
        let sets = other.questionSets(in: course.id)
        XCTAssertEqual(sets.count, 1)
        XCTAssertTrue(Library.sameQuestions(sets[0].questions, set.questions))
        XCTAssertTrue(Set(sets[0].questions.map(\.id)).isDisjoint(with: set.questions.map(\.id)))
        let t = try XCTUnwrap(other.tests(in: course.id).first)
        XCTAssertNotEqual(t.items[0].id, test.items[0].id)
        XCTAssertEqual(t.instructions, "Pen only.")

        // Same items in the same order, every id fresh; both quiz blocks ask the course's quiz.
        let new = try XCTUnwrap(other.lesson(lessonId))
        XCTAssertEqual(new.items.count, lesson.items.count)
        XCTAssertTrue(Set(new.items.map(\.id)).isDisjoint(with: lesson.items.map(\.id)))
        XCTAssertEqual(new.items.compactMap { if case .quiz(_, let s) = $0 { s } else { nil } }, [sets[0].id, sets[0].id])
        XCTAssertEqual(new.items.compactMap(\.slide).map(\.file), ["deck-A.pdf", "deck-A.pdf", "slide-B.png", nil])
        XCTAssertEqual(new.items.compactMap(\.question).map(\.text), ["Is Odysseus a hero?"])
        XCTAssertEqual(LessonPlan(lesson: new, library: other).questions.count, 5)

        // Adding just the presentation again: its quiz is reused, the presentation is a second copy.
        let again = other.addShared(file, to: course.id, only: [2])
        XCTAssertEqual(again.reusedQuizzes, ["Warm-up"])
        XCTAssertEqual(again.addedQuizzes, [])
        XCTAssertEqual(other.questionSets(in: course.id).count, 1)
        XCTAssertEqual(other.lessons(in: course.id).count, 2)
        // And the test again: the course has it.
        XCTAssertEqual(other.addShared(file, to: course.id, only: [1]).reusedTests, ["Odyssey test"])
        XCTAssertEqual(other.tests(in: course.id).count, 1)

        // A different quiz by the same name gets "(2)".
        var changed = file
        changed.contents[0] = .quiz(SharedQuiz(name: "Warm-up", questions: [Question(text: "Who wrote the Iliad?", options: ["Homer", "Ovid"], correct: 0)]))
        XCTAssertEqual(other.addShared(changed, to: course.id, only: [0]).addedQuizzes, ["Warm-up (2)"])
    }

    func testOldModulesOpenTheSameWay() throws {
        let (lib, _, set, _) = sample()
        let m = DashModule.from([set], id: "community/odyssey", title: "Odyssey", summary: "Quiz", subject: "English", level: nil, author: "Me")
        let file = try SharedFile.open(m.encoded())
        XCTAssertEqual(file.title, "Odyssey")
        XCTAssertEqual(file.quizzes.map(\.name), ["Warm-up"])
        XCTAssertEqual(file.quizzes[0].questions.map(\.text), set.questions.map(\.text))
        _ = lib
    }

    func testUnknownKindsAreListedNotFatal() throws {
        let json = """
        {"format":"dashcards","version":1,"title":"Future pack","license":"CC BY 4.0","contents":[
          {"kind":"quiz","name":"Q","questions":[{"id":"\(UUID())","text":"2+2?","options":["4","5"],"correct":0,"tags":[]}]},
          {"kind":"flashcards","name":"Vocab deck","cards":[1,2,3]},
          {"kind":"test","version":7,"name":"Next year's test"}
        ]}
        """
        let file = try SharedFile.read(ZipWriter.archive([("dashcards.json", Data(json.utf8))]))
        XCTAssertEqual(file.contents.count, 3)
        XCTAssertEqual(file.contents[1], .unsupported(kind: "flashcards", name: "Vocab deck"))
        XCTAssertEqual(file.contents[2], .unsupported(kind: "test", name: "Next year's test"))
        XCTAssertEqual(file.contentsSummary, "1 quiz and 2 newer items")
        var lib = Library()
        let (course, _) = lib.addCourse(name: "Maths", firstClassName: "A")
        XCTAssertEqual(lib.addShared(file, to: course.id).addedQuizzes, ["Q"])
        XCTAssertEqual(lib.questionSets.count, 1)
    }

    func testPathsAreChecked() throws {
        for bad in ["../evil.pdf", "a/b.pdf", ".hidden.pdf", "x.sh", "", "deck\\..\\x.pdf", "café.pdf"] {
            XCTAssertFalse(SharedFile.isValidFileName(bad), bad)
        }
        for good in ["deck-0A1B.pdf", "1234.png", "photo.JPG"] { XCTAssertTrue(SharedFile.isValidFileName(good), good) }
        for bad in ["..", "../p", "p/q", "", ".p"] { XCTAssertFalse(SharedFile.isValidFolder(bad), bad) }

        func file(_ p: SharedPresentation, extra: [(String, Data)] = []) throws -> Data {
            let json = try JSONEncoder().encode(SharedFile(title: "T", contents: [.presentation(p)]))
            return ZipWriter.archive([("dashcards.json", json)] + extra)
        }
        // A slide naming a file outside its folder is refused, even if the ZIP has that entry.
        let evil = SharedPresentation(name: "P", folder: "p1", items: [PresentationItem(type: .slide, slide: LessonSlide(file: "../library.json", page: 0))], quizzes: [])
        XCTAssertThrowsError(try SharedFile.read(file(evil, extra: [("files/p1/../library.json", Data("x".utf8))]))) {
            XCTAssertEqual($0 as? SharedFileError, .badPath("../library.json"))
        }
        // A folder that climbs out.
        let climb = SharedPresentation(name: "P", folder: "..", items: [], quizzes: [])
        XCTAssertThrowsError(try SharedFile.read(file(climb))) { XCTAssertEqual($0 as? SharedFileError, .badPath("..")) }
        // A slide file it names but doesn't carry.
        let missing = SharedPresentation(name: "P", folder: "p1", items: [PresentationItem(type: .slide, slide: LessonSlide(file: "deck.pdf", page: 0))], quizzes: [])
        XCTAssertThrowsError(try SharedFile.read(file(missing))) { XCTAssertEqual($0 as? SharedFileError, .missingFile("files/p1/deck.pdf")) }
        // A quiz block pointing past the quizzes.
        let badQuiz = SharedPresentation(name: "P", folder: "p1", items: [PresentationItem(type: .quiz, id: UUID(), quiz: 3)], quizzes: [])
        XCTAssertThrowsError(try SharedFile.read(file(badQuiz)))
        // Writing refuses bad names too.
        XCTAssertThrowsError(try SharedFile(title: "T", contents: [.presentation(SharedPresentation(name: "P", folder: "p1", items: [], quizzes: [], files: ["../x.pdf": Data()]))]).archive())
    }

    func testVersionAndFormat() throws {
        func file(_ json: String) -> Data { ZipWriter.archive([("dashcards.json", Data(json.utf8))]) }
        XCTAssertThrowsError(try SharedFile.read(file(#"{"format":"dashcards","version":2,"title":"T","license":"","contents":[]}"#))) {
            XCTAssertEqual($0 as? SharedFileError, .newerVersion(2))
        }
        XCTAssertThrowsError(try SharedFile.read(file(#"{"format":"dashcards-module","version":1}"#))) {
            XCTAssertEqual($0 as? SharedFileError, .notADashCardsFile)
        }
        XCTAssertThrowsError(try SharedFile.open(Data("not a zip".utf8))) { XCTAssertEqual($0 as? SharedFileError, .notADashCardsFile) }
        let ok = try SharedFile.read(file(#"{"format":"dashcards","version":1,"title":"T","license":"CC BY 4.0","contents":[]}"#))
        XCTAssertEqual(ok.title, "T")
    }
}
