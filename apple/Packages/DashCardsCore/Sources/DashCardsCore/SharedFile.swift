// The one file DashCards shares things in: a `.dashcards` file holds any mix of
// quizzes, paper tests and presentations (and, later, whatever else gets built),
// with a title, summary, author and licence like a module. Opening one in DashCards
// shows what's inside and adds what the teacher picks to a course. A course pack
// ("Logic chapter 4: quizzes, the test and the presentation") is one file.
//
// The file is a ZIP archive (stored entries: PDFs are compressed already), so anyone
// can unzip it and look:
//
//   dashcards.json            the manifest (below)
//   files/<folder>/<name>     files an item carries: a presentation's slide PDF(s)
//                             and pictures, in that presentation's own folder
//   media/<sha256>.jpg|png    question pictures, named by their content; a question's
//                             "image": { "name": "<sha256>.png", "width": …, "height": … }
//                             refers to one (checked against its bytes when read)
//
//   {
//     "format": "dashcards", "version": 1,
//     "title": "Logic chapter 4", "summary": "…", "subject": "Philosophy", "level": "Year 12",
//     "author": "Ms Rivera", "license": "CC BY 4.0",
//     "contents": [
//       { "kind": "quiz", "name": "Warm-up", "questions": [ { "id": "…", "text": "…", "options": [...], "correct": 0 } ] },
//       { "kind": "test", "name": "Chapter 4 test", "instructions": "…", "items": [ … ] },
//       { "kind": "presentation", "name": "Validity", "folder": "p1",
//         "items": [ { "type": "quiz", "id": "…", "quiz": 0 },
//                    { "type": "slide", "slide": { "id": "…", "file": "deck-….pdf", "page": 0, "notes": "…" } },
//                    { "type": "question", "question": { … } } ],
//         "quizzes": [ { "name": "Warm-up", "questions": [ … ] } ] }
//     ]
//   }
//
// Growing it: a new kind of thing is a new "kind". A DashCards that doesn't know a kind
// (or a newer "version" of one) still opens the file and lists that item as needing a newer
// DashCards; everything else in the file still works. "version" at the top changes only if
// the container itself changes in a way older apps can't read.
//
// A presentation's quiz blocks point into its own "quizzes", so a presentation is complete
// on its own. Every id is replaced when something is added to a course, and quizzes and
// tests the course already has (same name and content) are reused, not copied again.
// Nothing about students (names, answers, results, history) is ever in the file.

import Foundation

// MARK: - Contents

/// A quiz as it travels: its name and questions.
public struct SharedQuiz: Codable, Hashable, Sendable {
    public var name: String
    public var questions: [Question]
    /// A review set (`QuestionSet.review`).
    public var review: Bool?

    public init(name: String, questions: [Question], review: Bool? = nil) {
        self.review = review
        self.name = name
        self.questions = questions
    }
}

/// One item of a shared presentation (the file's own shape, independent of `LessonItem`'s).
public struct PresentationItem: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case slide, question, quiz }
    public var type: Kind
    public var slide: LessonSlide?
    public var question: Question?
    /// For a quiz block: its id in the presentation, and which of the presentation's `quizzes` it asks.
    public var id: UUID?
    public var quiz: Int?

    public init(type: Kind, slide: LessonSlide? = nil, question: Question? = nil, id: UUID? = nil, quiz: Int? = nil) {
        self.type = type
        self.slide = slide
        self.question = question
        self.id = id
        self.quiz = quiz
    }
}

/// A presentation as it travels: its items, copies of the quizzes it asks, and its slide files.
public struct SharedPresentation: Codable, Hashable, Sendable {
    public var name: String
    /// Where its files are in the archive ("files/<folder>/…"); one plain name.
    public var folder: String
    public var items: [PresentationItem]
    public var quizzes: [SharedQuiz]
    /// Slide files by name (as in `LessonSlide.file`). Kept in the archive, not the manifest.
    public var files: [String: Data] = [:]

    enum CodingKeys: String, CodingKey { case name, folder, items, quizzes }

    public init(name: String, folder: String, items: [PresentationItem], quizzes: [SharedQuiz], files: [String: Data] = [:]) {
        self.name = name
        self.folder = folder
        self.items = items
        self.quizzes = quizzes
        self.files = files
    }

    public var slideCount: Int { items.filter { $0.type == .slide }.count }
    public var questionCount: Int { items.filter { $0.type == .question }.count }
    /// Quiz blocks (one quiz asked twice counts twice).
    public var quizBlockCount: Int { items.filter { $0.type == .quiz }.count }
    public var notesCount: Int { items.filter { !($0.slide?.notes ?? "").isEmpty }.count }
    public var bytes: Int { files.values.reduce(0) { $0 + $1.count } }

    /// A shareable copy of a presentation. `fileData` reads one of its slide files (nil: not on this
    /// device, so that slide goes without its picture and shows its text instead).
    public static func make(_ lesson: Lesson, library: Library, folder: String, includeNotes: Bool = true,
                            fileData: (String) -> Data?) -> SharedPresentation {
        var items = [PresentationItem]()
        var quizzes = [SharedQuiz]()
        var quizIndex = [UUID: Int]()
        var files = [String: Data]()
        for item in lesson.items {
            switch item {
            case .slide(var s):
                if let f = s.file {
                    if files[f] == nil, SharedFile.isValidFileName(f), let d = fileData(f) { files[f] = d }
                    if files[f] == nil { s.file = nil; s.page = nil }
                }
                if !includeNotes { s.notes = nil }
                items.append(PresentationItem(type: .slide, slide: s))
            case .question(let q):
                items.append(PresentationItem(type: .question, question: q))
            case .quiz(let id, let setId):
                // A quiz that's since been deleted asks nothing, so it's left out.
                guard let set = library.questionSets.first(where: { $0.id == setId }) else { continue }
                let i: Int
                if let known = quizIndex[setId] { i = known } else {
                    i = quizzes.count
                    quizIndex[setId] = i
                    quizzes.append(SharedQuiz(name: set.name, questions: set.questions, review: set.review))
                }
                items.append(PresentationItem(type: .quiz, id: id, quiz: i))
            }
        }
        return SharedPresentation(name: lesson.name, folder: folder, items: items, quizzes: quizzes, files: files)
    }
}

/// A course plan as it travels: units, sections and days, each day naming things in the same
/// file by their place in `contents`. A unit without sections has "days" instead of "sections".
///
///   { "kind": "plan", "name": "Logic", "units": [
///       { "title": "Unit 4: Division and Definition", "days": [
///           { "items": [ { "content": 2 } ], "note": "Read pp. 40–45" } ] } ] }
public struct SharedPlan: Codable, Hashable, Sendable {
    public struct Ref: Codable, Hashable, Sendable {
        /// Index into the file's `contents`.
        public var content: Int
        public init(content: Int) { self.content = content }
    }
    public struct Day: Codable, Hashable, Sendable {
        public var title: String?
        public var note: String?
        public var items: [Ref]
        public init(title: String? = nil, note: String? = nil, items: [Ref]) {
            self.title = title
            self.note = note
            self.items = items
        }
    }
    public struct Section: Codable, Hashable, Sendable {
        public var title: String?
        public var days: [Day]
        public init(title: String?, days: [Day]) {
            self.title = title
            self.days = days
        }
    }
    public struct Unit: Codable, Hashable, Sendable {
        public var title: String
        public var sections: [Section]
        public init(title: String, sections: [Section]) {
            self.title = title
            self.sections = sections
        }
        enum CodingKeys: String, CodingKey { case title, sections, days }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = (try? c.decode(String.self, forKey: .title)) ?? "Unit"
            if let secs = try c.decodeIfPresent([Section].self, forKey: .sections), !secs.isEmpty {
                sections = secs
            } else {
                sections = [Section(title: nil, days: try c.decodeIfPresent([Day].self, forKey: .days) ?? [])]
            }
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(title, forKey: .title)
            if sections.contains(where: { $0.title != nil }) {
                try c.encode(sections, forKey: .sections)
            } else {
                try c.encode(sections.flatMap(\.days), forKey: .days)
            }
        }
    }

    public var name: String
    public var units: [Unit]

    public init(name: String, units: [Unit]) {
        self.name = name
        self.units = units
    }

    public var dayCount: Int { units.reduce(0) { $0 + $1.sections.reduce(0) { $0 + $1.days.count } } }

    /// "2 units, 14 days"
    public var summary: String {
        "\(units.count) unit\(units.count == 1 ? "" : "s"), \(dayCount) day\(dayCount == 1 ? "" : "s")"
    }

    /// A course's plan for a file whose contents include its quizzes, tests and presentations:
    /// `index` gives each one's place in `contents` (by id); items not in the file are left out.
    public static func make(_ plan: CoursePlan, name: String, index: [UUID: Int]) -> SharedPlan {
        SharedPlan(name: name, units: plan.units.map { u in
            Unit(title: u.title, sections: u.sections.map { s in
                Section(title: s.title, days: s.days.map { d in
                    Day(title: d.title, note: d.note, items: d.items.compactMap { index[$0.ref].map(Ref.init) })
                })
            })
        })
    }
}

/// One thing in a `.dashcards` file.
public enum SharedContent: Hashable, Sendable {
    case quiz(SharedQuiz)
    case test(ModuleTest)
    case presentation(SharedPresentation)
    /// How the other contents are taught: units, sections and days.
    case plan(SharedPlan)
    /// A kind this DashCards doesn't know (or a newer version of one): listed, never added.
    case unsupported(kind: String, name: String?)

    public var name: String {
        switch self {
        case .quiz(let q): q.name
        case .test(let t): t.name
        case .presentation(let p): p.name
        case .plan(let p): p.name
        case .unsupported(_, let name): name ?? "Something new"
        }
    }

    /// "Quiz", "Test", "Presentation".
    public var kindTitle: String {
        switch self {
        case .quiz: "Quiz"
        case .test: "Test"
        case .presentation: "Presentation"
        case .plan: "Course plan"
        case .unsupported: "Newer item"
        }
    }

    public var isSupported: Bool { if case .unsupported = self { false } else { true } }
}

extension SharedContent: Codable {
    /// The newest version of each kind this build reads.
    static let kindVersions = ["quiz": 1, "test": 1, "presentation": 1, "plan": 1]

    private enum Keys: String, CodingKey { case kind, version, name, questions, instructions, items }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let kind = (try? c.decode(String.self, forKey: .kind)) ?? "?"
        let name = try? c.decode(String.self, forKey: .name)
        let version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        guard let newest = Self.kindVersions[kind], version <= newest else { self = .unsupported(kind: kind, name: name); return }
        switch kind {
        case "quiz": self = .quiz(try SharedQuiz(from: decoder))
        case "test": self = .test(try ModuleTest(from: decoder))
        case "plan": self = .plan(try SharedPlan(from: decoder))
        default: self = .presentation(try SharedPresentation(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .quiz(let q): try c.encode("quiz", forKey: .kind); try q.encode(to: encoder)
        case .test(let t): try c.encode("test", forKey: .kind); try t.encode(to: encoder)
        case .presentation(let p): try c.encode("presentation", forKey: .kind); try p.encode(to: encoder)
        case .plan(let p): try c.encode("plan", forKey: .kind); try p.encode(to: encoder)
        case .unsupported(let kind, let name): try c.encode(kind, forKey: .kind); try c.encodeIfPresent(name, forKey: .name)
        }
    }
}

// MARK: - The file

public enum SharedFileError: LocalizedError, Equatable {
    case notADashCardsFile
    case newerVersion(Int)
    case badPath(String)
    case missingFile(String)
    case tooBig

    public var errorDescription: String? {
        switch self {
        case .notADashCardsFile: "That file isn't a DashCards file."
        case .newerVersion: "That file was made with a newer version of DashCards. Update DashCards to open it."
        case .badPath(let p): "That file is damaged (it names a file “\(p)” that isn't allowed)."
        case .missingFile(let p): "That file is damaged (“\(p)” is missing from it)."
        case .tooBig: "That's too much to put in one file (over 4 GB)."
        }
    }
}

/// A `.dashcards` file: a titled pack of quizzes, tests and presentations.
public struct SharedFile: Codable, Hashable, Sendable {
    public static let fileExtension = "dashcards"
    public static let formatName = "dashcards"
    /// The newest container version this build reads (and the one it writes).
    public static let currentVersion = 1
    static let manifestPath = "dashcards.json"
    static let filesFolder = "files/"
    static let mediaFolder = "media/"

    public var format = SharedFile.formatName
    public var version = SharedFile.currentVersion
    public var title: String
    public var summary: String?
    public var subject: String?
    public var level: String?
    public var author: String?
    public var license: String
    public var contents: [SharedContent]
    /// Question pictures by media name. Kept in the archive ("media/…"), not the manifest.
    public var media: [String: Data] = [:]

    enum CodingKeys: String, CodingKey { case format, version, title, summary, subject, level, author, license, contents }

    public init(title: String, summary: String? = nil, subject: String? = nil, level: String? = nil, author: String? = nil,
                license: String = "CC BY 4.0", contents: [SharedContent]) {
        func clean(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : t
        }
        self.title = clean(title) ?? contents.first?.name ?? "Shared from DashCards"
        self.summary = clean(summary)
        self.subject = clean(subject)
        self.level = clean(level)
        self.author = clean(author)
        self.license = license
        self.contents = contents
    }

    /// An older module file (JSON) as a `.dashcards` file, so both open the same way.
    public init(module m: DashModule) {
        var contents = m.parsedQuizzes().filter { !$0.questions.isEmpty }.map { SharedContent.quiz(SharedQuiz(name: $0.name, questions: $0.questions)) }
        // A module is plain JSON: it can't carry pictures, so any it names are left off.
        contents += (m.tests ?? []).map { t in
            var t = t
            for i in t.items.indices { t.items[i].image = nil }
            return SharedContent.test(t)
        }
        contents = contents.map { c in
            guard case .quiz(var q) = c else { return c }
            for i in q.questions.indices { q.questions[i].image = nil }
            return .quiz(q)
        }
        self.init(title: m.title, summary: m.summary, subject: m.subject, level: m.level, author: m.author, license: m.license, contents: contents)
    }

    public var quizzes: [SharedQuiz] { contents.compactMap { if case .quiz(let q) = $0 { q } else { nil } } }
    public var tests: [ModuleTest] { contents.compactMap { if case .test(let t) = $0 { t } else { nil } } }
    public var presentations: [SharedPresentation] { contents.compactMap { if case .presentation(let p) = $0 { p } else { nil } } }
    public var plans: [SharedPlan] { contents.compactMap { if case .plan(let p) = $0 { p } else { nil } } }

    /// "2 quizzes, 1 test and 1 presentation".
    public var contentsSummary: String {
        func n(_ k: Int, _ one: String, _ many: String) -> String? { k == 0 ? nil : "\(k) \(k == 1 ? one : many)" }
        let parts = [n(quizzes.count, "quiz", "quizzes"), n(tests.count, "test", "tests"), n(presentations.count, "presentation", "presentations"),
                     n(plans.count, "course plan", "course plans"),
                     n(contents.count - quizzes.count - tests.count - presentations.count - plans.count, "newer item", "newer items")].compactMap { $0 }
        guard let last = parts.last else { return "Nothing" }
        return parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
    }

    // MARK: Pictures

    /// Every question picture the contents name.
    public var mediaNames: Set<String> {
        var names = Set<String>()
        func add(_ qs: [Question]) { for q in qs { if let i = q.image { names.insert(i.name) } } }
        for c in contents {
            switch c {
            case .quiz(let q): add(q.questions)
            case .test(let t): for item in t.items { if let i = item.image { names.insert(i.name) } }
            case .presentation(let p):
                add(p.items.compactMap(\.question))
                for q in p.quizzes { add(q.questions) }
            case .plan, .unsupported: break
            }
        }
        return names
    }

    /// Calls `change` on every picture reference in the contents.
    mutating func editImages(_ change: (inout QuestionImage?) -> Void) {
        func fix(_ qs: inout [Question]) { for i in qs.indices { change(&qs[i].image) } }
        for k in contents.indices {
            switch contents[k] {
            case .quiz(var q): fix(&q.questions); contents[k] = .quiz(q)
            case .test(var t):
                for i in t.items.indices { change(&t.items[i].image) }
                contents[k] = .test(t)
            case .presentation(var p):
                for i in p.items.indices { if var q = p.items[i].question { change(&q.image); p.items[i].question = q } }
                for i in p.quizzes.indices { fix(&p.quizzes[i].questions) }
                contents[k] = .presentation(p)
            case .plan, .unsupported: break
            }
        }
    }

    /// Puts the pictures the contents name into the file, read with `data` (nil: not on this device,
    /// so that question goes without its picture).
    public mutating func attachMedia(_ data: (String) -> Data?) {
        var found = [String: Data]()
        for name in mediaNames.sorted() where MediaName.isValid(name) {
            if let d = media[name] ?? data(name), MediaName.matches(d, name: name) { found[name] = d }
        }
        media = found
        editImages { img in if let n = img?.name, found[n] == nil { img = nil } }
    }

    // MARK: Writing

    /// The `.dashcards` file's bytes.
    public func archive() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var entries: [(path: String, data: Data)] = [(Self.manifestPath, try enc.encode(self))]
        var folders = Set<String>()
        for p in presentations {
            guard Self.isValidFolder(p.folder), folders.insert(p.folder).inserted else { throw SharedFileError.badPath(p.folder) }
            for name in p.files.keys.sorted() {
                guard Self.isValidFileName(name) else { throw SharedFileError.badPath(name) }
                entries.append(("\(Self.filesFolder)\(p.folder)/\(name)", p.files[name]!))
            }
        }
        for name in mediaNames.sorted() {
            guard MediaName.isValid(name) else { throw SharedFileError.badPath(name) }
            guard let d = media[name] else { throw SharedFileError.missingFile("\(Self.mediaFolder)\(name)") }
            entries.append(("\(Self.mediaFolder)\(name)", d))
        }
        let total = entries.reduce(0) { $0 + $1.data.count + 200 }
        guard total < Int(UInt32.max), entries.count < 65_535 else { throw SharedFileError.tooBig }
        return ZipWriter.archive(entries)
    }

    // MARK: Reading

    /// Reads a `.dashcards` file: checks its version and every file name it uses, and loads
    /// each presentation's slide files. Kinds it doesn't know become `.unsupported`.
    public static func read(_ data: Data) throws -> SharedFile {
        guard let zip = try? ZipReader(data: data), let json = try? zip.read(manifestPath) else { throw SharedFileError.notADashCardsFile }
        struct Header: Decodable { var format: String?; var version: Int? }
        guard let head = try? JSONDecoder().decode(Header.self, from: json), head.format == formatName else { throw SharedFileError.notADashCardsFile }
        let version = head.version ?? 0
        guard version <= currentVersion else { throw SharedFileError.newerVersion(version) }
        guard version >= 1 else { throw SharedFileError.notADashCardsFile }
        var file: SharedFile
        do { file = try JSONDecoder().decode(SharedFile.self, from: json) } catch { throw SharedFileError.notADashCardsFile }

        var folders = Set<String>()
        for (k, content) in file.contents.enumerated() {
            guard case .presentation(var p) = content else { continue }
            guard isValidFolder(p.folder), folders.insert(p.folder).inserted else { throw SharedFileError.badPath(p.folder) }
            for item in p.items {
                if item.type == .quiz, !p.quizzes.indices.contains(item.quiz ?? -1) { throw SharedFileError.notADashCardsFile }
                guard let f = item.slide?.file, p.files[f] == nil else { continue }
                guard isValidFileName(f) else { throw SharedFileError.badPath(f) }
                let path = "\(filesFolder)\(p.folder)/\(f)"
                guard let entry = zip.entry(path) else { throw SharedFileError.missingFile(path) }
                p.files[f] = try zip.read(entry)
            }
            file.contents[k] = .presentation(p)
        }
        // Question pictures: only media names, each the hash of its own bytes.
        for name in file.mediaNames.sorted() {
            guard MediaName.isValid(name) else { throw SharedFileError.badPath(name) }
            let path = "\(mediaFolder)\(name)"
            guard let entry = zip.entry(path) else { throw SharedFileError.missingFile(path) }
            let d = try zip.read(entry)
            guard MediaName.matches(d, name: name) else { throw SharedFileError.badPath(path) }
            file.media[name] = d
        }
        return file
    }

    /// Reads either kind of shared file: a `.dashcards` file, or an older module's JSON.
    public static func open(_ data: Data) throws -> SharedFile {
        if data.starts(with: [0x50, 0x4B]) { return try read(data) }
        if let m = try? DashModule.decode(data) { return SharedFile(module: m) }
        throw SharedFileError.notADashCardsFile
    }

    /// A file's name inside an item's folder: one plain path component ("deck-….pdf", "….png"),
    /// never a folder, "..", a hidden file, or anything but a picture or a PDF.
    public static func isValidFileName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return isPlainName(name) && ["pdf", "png", "jpg", "jpeg"].contains(ext)
    }

    static func isValidFolder(_ name: String) -> Bool { isPlainName(name) && !name.contains(".") }

    private static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 120 && !name.hasPrefix(".")
            && name.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || "-_.".unicodeScalars.contains($0) }
    }
}

// MARK: - Adding to a course

/// What adding (some of) a shared file to a course did.
public struct SharedAddResult: Equatable, Sendable {
    /// Quizzes and tests added, as they're named in the course.
    public var addedQuizzes: [String] = []
    public var addedTests: [String] = []
    /// Ones the course already had (same name and content), used as they are.
    public var reusedQuizzes: [String] = []
    public var reusedTests: [String] = []
    /// The new presentations, in file order.
    public var lessons: [Lesson] = []
    /// Units added to the course's plan.
    public var units: [String] = []

    /// "Added Warm-up, Chapter 4 test and Validity."
    public var sentence: String {
        let added = addedQuizzes + addedTests + lessons.map(\.name)
        var s = added.isEmpty ? "Nothing new to add." : "Added \(Self.list(added))."
        let reused = reusedQuizzes + reusedTests
        if !units.isEmpty { s += " The plan now has \(Self.list(units)) at the end." }
        if !reused.isEmpty { s += " The course already had \(Self.list(reused)), so \(reused.count == 1 ? "that's" : "those are") used as \(reused.count == 1 ? "it is" : "they are")." }
        return s
    }

    static func list(_ a: [String]) -> String {
        a.count <= 1 ? a.joined() : a.dropLast().joined(separator: ", ") + " and " + a.last!
    }
}

extension Library {
    /// Adds the chosen contents of a shared file (indices into `contents`; nil = everything) to a
    /// course. Every id is fresh. Quizzes and tests the course already has (same name, ignoring
    /// " (2)", and same content) are reused; others named like one it has get "Name (2)".
    /// Presentations get the ids in `lessonIds` (by content index) or new ones; the caller
    /// writes each one's `files` into its slide folder (same names).
    @discardableResult
    public mutating func addShared(_ file: SharedFile, to courseId: UUID, only chosen: Set<Int>? = nil,
                                   lessonIds: [Int: UUID] = [:]) -> SharedAddResult {
        var r = SharedAddResult()
        // What each content became in the course, for the plan.
        var added = [Int: PlanItem]()
        for (k, content) in file.contents.enumerated() where chosen?.contains(k) ?? true {
            switch content {
            case .quiz(let q):
                let (id, name, reused) = addSharedQuiz(q, to: courseId)
                if reused { r.reusedQuizzes.append(name) } else { r.addedQuizzes.append(name) }
                added[k] = PlanItem(kind: .quiz, ref: id)
            case .test(let t):
                let (id, name, reused) = addSharedTest(t, to: courseId)
                if reused { r.reusedTests.append(name) } else { r.addedTests.append(name) }
                added[k] = PlanItem(kind: .test, ref: id)
            case .presentation(let p):
                let l = addSharedPresentation(p, to: courseId, lessonId: lessonIds[k] ?? UUID(), result: &r)
                r.lessons.append(l)
                added[k] = PlanItem(kind: .presentation, ref: l.id)
            case .plan, .unsupported:
                continue
            }
        }
        // Plans last, once everything they name is in the course. Their units go after the
        // course's own; anything they name that wasn't added is left off its day.
        for (k, content) in file.contents.enumerated() where chosen?.contains(k) ?? true {
            guard case .plan(let p) = content else { continue }
            let units = p.units.map { u in
                PlanUnit(title: u.title, sections: u.sections.map { s in
                    PlanSection(title: s.title, days: s.days.map { d in
                        PlanDay(title: d.title, note: d.note, items: d.items.compactMap { added[$0.content].map { PlanItem(kind: $0.kind, ref: $0.ref) } })
                    })
                })
            }
            guard !units.isEmpty else { continue }
            updatePlan(courseId) { $0.units += units }
            r.units += units.map(\.title)
        }
        return r
    }

    /// Adds a quiz, or finds the course's copy of it. Returns its id, its name in the course, and whether it was already there.
    mutating func addSharedQuiz(_ q: SharedQuiz, to courseId: UUID) -> (UUID, String, Bool) {
        let probe = QuestionSet(courseId: courseId, name: q.name, questions: q.questions)
        if let same = duplicate(of: probe, in: courseId) { return (same.id, same.name, true) }
        let name = Self.freeName(q.name, taken: questionSets(in: courseId).map(\.name))
        let set = addQuestionSet(to: courseId, name: name, questions: q.questions.map { var c = $0; c.id = UUID(); return c }, review: q.review == true)
        return (set.id, name, false)
    }

    mutating func addSharedTest(_ t: ModuleTest, to courseId: UUID) -> (UUID, String, Bool) {
        let items = t.items.map { item -> TestItem in
            var i = item
            i.id = UUID()
            i.rubric = item.rubric.map { var c = $0; c.id = UUID(); return c }
            return i
        }
        let probe = PaperTest(courseId: courseId, name: t.name, instructions: t.instructions ?? "", items: items)
        if let same = duplicate(of: probe, in: courseId) { return (same.id, same.name, true) }
        var test = probe
        test.name = Self.freeName(t.name, taken: tests(in: courseId).map(\.name))
        save(test)
        return (test.id, test.name, false)
    }

    mutating func addSharedPresentation(_ p: SharedPresentation, to courseId: UUID, lessonId: UUID, result r: inout SharedAddResult) -> Lesson {
        var setIds = [Int: UUID]()
        for (i, quiz) in p.quizzes.enumerated() where p.items.contains(where: { $0.type == .quiz && $0.quiz == i }) {
            let (id, name, reused) = addSharedQuiz(quiz, to: courseId)
            setIds[i] = id
            if reused {
                // Already in the course, or added from this same file a moment ago.
                if !r.reusedQuizzes.contains(name) && !r.addedQuizzes.contains(name) { r.reusedQuizzes.append(name) }
            } else {
                r.addedQuizzes.append(name)
            }
        }
        var items = [LessonItem]()
        for item in p.items {
            switch item.type {
            case .slide:
                guard var s = item.slide else { continue }
                s.id = UUID()
                if let f = s.file, p.files[f] == nil { s.file = nil; s.page = nil }
                items.append(.slide(s))
            case .question:
                guard var q = item.question else { continue }
                q.id = UUID()
                items.append(.question(q))
            case .quiz:
                guard let i = item.quiz, let setId = setIds[i] else { continue }
                items.append(.quiz(id: UUID(), setId: setId))
            }
        }
        let name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var lesson = Lesson(id: lessonId, courseId: courseId, name: name.isEmpty ? "Shared presentation" : name, items: items)
        lesson.createdAt = Date()
        save(lesson)
        return lesson
    }

    /// "Warm-up", or "Warm-up (2)" if the course has a "Warm-up" already.
    static func freeName(_ base: String, taken: [String]) -> String {
        let used = Set(taken.map { $0.lowercased() })
        var name = base
        var n = 2
        while used.contains(name.lowercased()) { name = "\(base) (\(n))"; n += 1 }
        return name
    }
}
