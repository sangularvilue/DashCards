// Modules: shareable packs of quizzes (later, tests) that teachers add to a
// course. Official ones come from DashCards; community ones are contributed
// on GitHub and reviewed before they're published. A module is one JSON file:
//
//   {
//     "format": "dashcards-module", "version": 1,
//     "id": "official/world-capitals", "title": "World capitals",
//     "summary": "…", "subject": "Geography", "level": "Grades 6–8",
//     "author": "DashCards", "license": "CC BY 4.0",
//     "quizzes": [ { "name": "Europe", "questions": [ { "question": "…", "answers": [...], "correct": "…", "topics": [...] } ] } ]
//   }
//
// Questions use the same shape as QuestionImport (what the chatbot prompt asks for).

import Foundation

public struct ModuleQuestion: Codable, Hashable, Sendable {
    public var question: String
    public var answers: [String]
    /// The right answer's text; nil for an opinion question.
    public var correct: String?
    public var topics: [String]?
    /// false: has a right answer but doesn't count toward scores.
    public var graded: Bool?

    public init(_ q: Question) {
        question = q.text
        answers = q.options
        correct = q.correct.map { q.options[$0] }
        topics = q.tags.isEmpty ? nil : q.tags
        graded = q.isUngradedCheck ? false : nil
    }
}

public struct ModuleQuiz: Codable, Hashable, Sendable {
    public var name: String
    public var questions: [ModuleQuestion]
}

public struct DashModule: Codable, Hashable, Identifiable, Sendable {
    public var format = "dashcards-module"
    public var version = 1
    /// "official/…" or "community/…"; stable across updates.
    public var id: String
    public var title: String
    public var summary: String
    public var subject: String
    public var level: String?
    public var author: String
    public var license: String
    public var quizzes: [ModuleQuiz]
    /// Paper tests (optional; older modules have none).
    public var tests: [ModuleTest]?

    public init(id: String, title: String, summary: String, subject: String, level: String?, author: String, license: String, quizzes: [ModuleQuiz], tests: [ModuleTest]? = nil) {
        self.id = id
        self.title = title
        self.summary = summary
        self.subject = subject
        self.level = level
        self.author = author
        self.license = license
        self.quizzes = quizzes
        self.tests = tests
    }

    public var isOfficial: Bool { id.hasPrefix("official/") }
    public var questionCount: Int { quizzes.reduce(0) { $0 + $1.questions.count } }

    public static func decode(_ data: Data) throws -> DashModule {
        let m = try JSONDecoder().decode(DashModule.self, from: data)
        guard m.format == "dashcards-module" else { throw ModuleError.notAModule }
        return m
    }

    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(self)
    }

    /// Each quiz as app questions, with any problems found (same checks as importing).
    public func parsedQuizzes() -> [(name: String, questions: [Question], problems: [String])] {
        quizzes.map { quiz in
            let json = (try? JSONEncoder().encode(quiz.questions)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
            let r = QuestionImport.parse(json)
            return (quiz.name, r.questions, r.problems)
        }
    }

    /// A module made from some of a course's quizzes, for sharing.
    public static func from(_ sets: [QuestionSet], id: String, title: String, summary: String, subject: String,
                            level: String?, author: String, license: String = "CC BY 4.0") -> DashModule {
        DashModule(id: id, title: title, summary: summary, subject: subject, level: level, author: author, license: license,
                   quizzes: sets.map { ModuleQuiz(name: $0.name, questions: $0.questions.map(ModuleQuestion.init)) })
    }
}

public enum ModuleError: LocalizedError, Equatable {
    case notAModule
    public var errorDescription: String? { "That file isn't a DashCards module." }
}

/// One entry in the published catalog (modules/index.json on the website).
public struct ModuleListing: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var summary: String
    public var subject: String
    public var level: String?
    public var author: String
    public var license: String
    public var quizzes: Int
    public var questions: Int
    /// Where the module file is, relative to the catalog.
    public var path: String
    public var isOfficial: Bool { id.hasPrefix("official/") }
}

public struct ModuleCatalog: Codable, Sendable {
    public var modules: [ModuleListing]
    public static let url = URL(string: "https://dashcards.grannis.xyz/modules/index.json")!
    public static func fileURL(_ listing: ModuleListing) -> URL { URL(string: listing.path, relativeTo: url)!.absoluteURL }
}

extension Library {
    /// Add a module's quizzes to a course. Returns the new quizzes' names.
    @discardableResult
    public mutating func addModule(_ module: DashModule, to courseId: UUID, only names: Set<String>? = nil) -> [String] {
        let existing = Set(questionSets(in: courseId).map(\.name))
        var added = [String]()
        for quiz in module.parsedQuizzes() where !quiz.questions.isEmpty && (names?.contains(quiz.name) ?? true) {
            var name = quiz.name
            var n = 2
            while existing.contains(name) || added.contains(name) { name = "\(quiz.name) (\(n))"; n += 1 }
            addQuestionSet(to: courseId, name: name, questions: quiz.questions)
            added.append(name)
        }
        for t in module.tests ?? [] where names?.contains(t.name) ?? true {
            // Fresh ids, so adding a module twice gives two independent tests.
            let items = t.items.map { item -> TestItem in
                var i = item
                i.id = UUID()
                i.rubric = item.rubric.map { var c = $0; c.id = UUID(); return c }
                return i
            }
            save(PaperTest(courseId: courseId, name: t.name, instructions: t.instructions ?? "", items: items))
            added.append(t.name)
        }
        return added
    }
}
