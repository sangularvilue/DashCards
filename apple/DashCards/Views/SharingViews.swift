import SwiftUI
import UniformTypeIdentifiers
import DashCardsCore

// Sharing between teachers: one kind of file, `.dashcards`, for quizzes, tests and
// presentations (and modules of them). Share… on any of them makes one; opening one
// (double-click, Open With, Files, AirDrop, Mail, dropped on the window, a
// dashcards://open?url=https://… link, or the Modules page) shows what's inside and
// adds what the teacher picks to a course. Older module files (JSON) open the same way.

extension UTType {
    /// A `.dashcards` file (see `SharedFile`). Declared in project.yml.
    static let dashCardsFile = UTType(exportedAs: "xyz.grannis.dashcards.share", conformingTo: .data)
}

enum SharedFiles {
    /// Could this be a file DashCards opens (by its name)?
    static func isShared(_ url: URL) -> Bool { url.pathExtension.lowercased() == SharedFile.fileExtension }

    /// Reads a `.dashcards` file (or an older module's JSON) from disk.
    static func load(_ url: URL) async throws -> SharedFile {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return try await Task.detached(priority: .userInitiated) { try SharedFile.open(data) }.value
    }

    /// Downloads one from the web (https only).
    static func fetch(_ url: URL) async throws -> SharedFile {
        guard url.scheme == "https" else { throw SharedFileError.notADashCardsFile }
        let (data, _) = try await URLSession.shared.data(from: url)
        return try await Task.detached(priority: .userInitiated) { try SharedFile.open(data) }.value
    }

    /// Writes a shared file to a temporary folder, named for its title.
    static func write(_ file: SharedFile, name: String) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            // Question pictures go in the file; one that isn't on this device is left off its question.
            var file = file
            file.attachMedia { MediaStore.shared.data($0) }
            let data = try file.archive()
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Share-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(ExportButton.safeName(name.isEmpty ? "DashCards" : name)).appendingPathExtension(SharedFile.fileExtension)
            try data.write(to: url, options: .atomic)
            return url
        }.value
    }
}

/// Where the app should go next, asked for from anywhere (a sheet that just added a presentation).
@MainActor @Observable
final class AppNavigator {
    static let shared = AppNavigator()
    struct LessonTarget: Equatable { var courseId: UUID; var lessonId: UUID }
    /// A presentation to open in the editor; whoever shows it clears this.
    var lessonToOpen: LessonTarget?
    /// A course whose plan to show (from a class's Today card); whoever shows it clears this.
    var planToOpen: UUID?
}

// MARK: - Share

/// Something in a course that can go in a shared file.
enum ShareChoice: Hashable, Identifiable {
    case quiz(UUID), test(UUID), presentation(UUID)
    /// The course's plan (the id is the course's).
    case plan(UUID)
    var id: Self { self }
}

/// The course a quiz, test or presentation is in.
func courseId(of choice: ShareChoice, in lib: Library) -> UUID? {
    switch choice {
    case .quiz(let id): lib.questionSets.first { $0.id == id }?.courseId
    case .test(let id): lib.test(id)?.courseId
    case .presentation(let id): lib.lesson(id)?.courseId
    case .plan(let id): id
    }
}

extension View {
    /// Shows the Share sheet for one quiz, test or presentation.
    func shareSheet(_ choice: Binding<ShareChoice?>, library: Library) -> some View {
        sheet(item: choice) { c in
            if let id = courseId(of: c, in: library) { ShareSheet(courseId: id, preselected: [c]) }
        }
    }
}

/// Make a `.dashcards` file from things in a course: one presentation, a quiz, a test, or a
/// whole pack. Save it, send it (AirDrop, Mail, Messages), or submit it to the community.
struct ShareSheet: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    let courseId: UUID
    /// What's ticked when it opens. nil: every quiz (as "Share as a module…" always did).
    var preselected: Set<ShareChoice>? = nil
    /// "Share course…": everything in the course ticked, titled after the course.
    var wholeCourse = false
    @State private var chosen = Set<ShareChoice>()
    @State private var title = ""
    @State private var summary = ""
    @State private var subject = ""
    @State private var level = ""
    @AppStorage("share.author") private var author = ""
    @State private var includeNotes = true
    @State private var started = false

    private struct Row: Identifiable {
        var id: ShareChoice
        var label: String
        var detail: String
        var icon: String
    }

    private func rows(_ lib: Library) -> [Row] {
        lib.questionSets(in: courseId).filter { !$0.questions.isEmpty }.map {
            Row(id: .quiz($0.id), label: $0.name, detail: "\($0.questions.count) question\($0.questions.count == 1 ? "" : "s")", icon: "list.bullet.rectangle")
        } + lib.tests(in: courseId).filter { !$0.items.isEmpty }.map {
            Row(id: .test($0.id), label: $0.displayName, detail: "\($0.items.count) question\($0.items.count == 1 ? "" : "s") · \(formatPoints($0.totalPoints)) points", icon: "doc.text")
        } + lib.lessons(in: courseId).filter { !$0.items.isEmpty }.map {
            Row(id: .presentation($0.id), label: $0.name, detail: "\($0.slideCount) slide\($0.slideCount == 1 ? "" : "s")", icon: "rectangle.on.rectangle")
        } + (lib.hasPlan(courseId) ? [planRow(lib.plan(for: courseId))] : [])
    }

    private func planRow(_ plan: CoursePlan) -> Row {
        let days = plan.days.count
        return Row(id: .plan(courseId), label: "Course plan",
                   detail: "\(plan.units.count) unit\(plan.units.count == 1 ? "" : "s"), \(days) day\(days == 1 ? "" : "s")",
                   icon: "calendar.day.timeline.left")
    }

    var body: some View {
        let lib = library.library
        let all = rows(lib)
        let pinned = preselected.map { p in all.filter { p.contains($0.id) } } ?? []
        let others = all.filter { r in !pinned.contains { $0.id == r.id } }
        let lessons = lib.lessons(in: courseId).filter { chosen.contains(.presentation($0.id)) }
        NavigationStack {
            Form {
                Section {
                    ForEach(pinned) { toggle($0) }
                    if preselected == nil {
                        ForEach(others) { toggle($0) }
                    } else if !others.isEmpty {
                        DisclosureGroup("Add more from \(lib.course(courseId)?.name ?? "this course")") {
                            ForEach(others) { toggle($0) }
                        }
                    }
                    if all.isEmpty { Text("Nothing to share yet: this course's quizzes, tests and presentations are empty.").foregroundStyle(Theme.textFaint) }
                } header: { Text("What to include") } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if chosen.contains(.plan(courseId)) {
                            Text("The plan brings the presentations, quizzes and tests on its days, so whoever opens the file gets the course laid out the same way. Where each of your classes is stays with you.")
                        }
                        if wholeCourse {
                            Text("Classes, students, attendance, answers and grades stay on your devices. Only the teaching material goes in the file.")
                        }
                    }
                }
                if !lessons.isEmpty {
                    Section {
                        Toggle("Include speaker notes", isOn: $includeNotes)
                    } footer: {
                        Text(slidesFooter(lessons))
                    }
                }
                Section {
                    TextField("Title", text: $title)
                    TextField("What's in it (one sentence)", text: $summary, axis: .vertical)
                    TextField("Subject, e.g. Latin", text: $subject)
                    TextField("Level, e.g. Grades 6–8 (optional)", text: $level)
                    TextField("Your name or school, as you'd like it shown", text: $author)
                } footer: {
                    Text("Shared under CC BY 4.0: anyone can use and adapt it, crediting you. Only share what you made, and never students' names. Names, answers and results are never put in the file.")
                }
                Section {
                    ExportButton("Save the file", systemImage: "square.and.arrow.down", type: .dashCardsFile, fileName: fileName, prominent: true) {
                        try await makeFile()
                    }
                    .disabled(chosen.isEmpty || title.trimmingCharacters(in: .whitespaces).isEmpty)
                    Link(destination: URL(string: "https://github.com/sangularvilue/DashCards/issues/new?title=Community+module:+\(title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")")!) {
                        Label("Submit it to the community (GitHub)", systemImage: "person.3")
                    }
                } footer: {
                    Text("The arrow beside Save has Share… for AirDrop, Mail and Messages. Anyone with DashCards opens the file to add it to a course: double-click it on a Mac, or tap it in Files, Mail or AirDrop on an iPad or iPhone. For the community, attach it to the GitHub issue; it's checked before it's published.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle(navTitle(lib))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear {
                guard !started else { return }
                started = true
                chosen = wholeCourse ? Set(all.map(\.id)) : preselected ?? Set(all.compactMap { if case .quiz = $0.id { $0.id } else { nil } })
                let only = all.filter { chosen.contains($0.id) }
                title = only.count == 1 && !wholeCourse ? only[0].label : lib.course(courseId)?.name ?? ""
                subject = lib.course(courseId)?.name ?? ""
            }
        }
        #if os(macOS)
        .frame(minWidth: 540, minHeight: 600)
        #endif
    }

    private var fileName: String { title.trimmingCharacters(in: .whitespaces).isEmpty ? "DashCards" : title.trimmingCharacters(in: .whitespaces) }

    private func navTitle(_ lib: Library) -> String {
        if wholeCourse { return "Share course" }
        guard let p = preselected, p.count == 1, let one = p.first else { return "Share" }
        switch one {
        case .quiz: return "Share quiz"
        case .test: return "Share test"
        case .presentation: return "Share presentation"
        case .plan: return "Share plan"
        }
    }

    private func toggle(_ r: Row) -> some View {
        Toggle(isOn: Binding(get: { chosen.contains(r.id) }, set: { if $0 { chosen.insert(r.id) } else { chosen.remove(r.id) } })) {
            Label { Text(r.label) + Text("  ·  \(r.detail)").foregroundColor(Theme.textFaint) } icon: { Image(systemName: r.icon) }
        }
    }

    private func slidesFooter(_ lessons: [Lesson]) -> String {
        let store = SlideStore.shared
        let bytes = lessons.reduce(0) { $0 + store.bytes(of: $1) }
        let missing = lessons.reduce(0) { n, l in n + l.items.compactMap(\.slide).filter { s in s.file.map { !store.exists(l.id, $0) } ?? false }.count }
        var s = "The slides go in the file (\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))), with the quizzes the presentation asks."
        if missing > 0 { s += " \(missing) slide picture\(missing == 1 ? " isn't" : "s aren't") on this device, so \(missing == 1 ? "that slide goes" : "those slides go") as text." }
        return s
    }

    @MainActor private func makeFile() async throws -> URL {
        let lib = library.library
        // The plan brings everything on its days.
        let plan = chosen.contains(.plan(courseId)) ? lib.plan(for: courseId) : nil
        let planned = Set(plan?.allItems.map(\.ref) ?? [])
        var contents = [SharedContent]()
        var index = [UUID: Int]()
        for s in lib.questionSets(in: courseId) where chosen.contains(.quiz(s.id)) || planned.contains(s.id) {
            index[s.id] = contents.count
            contents.append(.quiz(SharedQuiz(name: s.name, questions: s.questions, review: s.review)))
        }
        for t in lib.tests(in: courseId) where chosen.contains(.test(t.id)) || planned.contains(t.id) {
            index[t.id] = contents.count
            contents.append(.test(ModuleTest(name: t.name, instructions: t.instructions.isEmpty ? nil : t.instructions, items: t.items)))
        }
        let lessons = lib.lessons(in: courseId).filter { chosen.contains(.presentation($0.id)) || planned.contains($0.id) }
        // Presentations go after the quizzes and tests, in this order.
        for (i, l) in lessons.enumerated() { index[l.id] = contents.count + i }
        let notes = includeNotes
        let presentations = await Task.detached(priority: .userInitiated) {
            lessons.enumerated().map { i, l in
                SharedPresentation.make(l, library: lib, folder: "p\(i + 1)", includeNotes: notes) { SlideStore.shared.data(l.id, $0) }
            }
        }.value
        contents += presentations.map(SharedContent.presentation)
        if let plan { contents.append(.plan(SharedPlan.make(plan, name: lib.course(courseId)?.name ?? "Course plan", index: index))) }
        let file = SharedFile(title: title, summary: summary, subject: subject, level: level, author: author, contents: contents)
        return try await SharedFiles.write(file, name: fileName)
    }
}

// MARK: - Open

/// What's in a shared file (or a module from the catalog), and adding it to a course: tick what
/// to add, pick the course, Add. Presentations show their slides; quizzes and tests their questions.
struct OpenSharedSheet: View {
    enum Source: Identifiable {
        case file(SharedFile, UUID = UUID())
        case listing(ModuleListing)
        case url(URL)
        var id: String {
            switch self {
            case .file(_, let id): id.uuidString
            case .listing(let l): l.id
            case .url(let u): u.absoluteString
            }
        }
    }

    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    let source: Source
    /// The course to add to, if it was opened from one.
    var courseId: UUID? = nil
    @State private var file: SharedFile?
    @State private var error: String?
    @State private var course: UUID?
    @State private var chosen = Set<Int>()
    /// Each presentation's slide files, already written under the id it will have (so the strip shows them).
    @State private var staged = [Int: UUID]()
    @State private var result: SharedAddResult?

    var body: some View {
        let lib = library.library
        NavigationStack {
            Form {
                if let file {
                    Section {
                        if let s = file.summary { Text(s).foregroundStyle(Theme.textMuted) }
                        LabeledContent("Inside", value: file.contentsSummary)
                        if let subject = file.subject { LabeledContent("Subject", value: subject + (file.level.map { " · \($0)" } ?? "")) }
                        if let by = file.author { LabeledContent("By", value: by) }
                        LabeledContent("Licence", value: file.license)
                    }
                    if let result {
                        Section {
                            Label(result.sentence, systemImage: "checkmark.circle").foregroundStyle(Theme.right)
                            ForEach(result.lessons) { l in
                                Button { open(l) } label: { Label("Open \(l.name)", systemImage: "rectangle.on.rectangle") }
                            }
                        }
                    } else {
                        addSection(file, lib)
                    }
                    ForEach(Array(file.contents.enumerated()), id: \.offset) { k, content in
                        preview(content, index: k)
                    }
                } else if let error {
                    Text(error).foregroundStyle(Theme.wrong)
                } else {
                    ProgressView()
                }
            }
            .formStyle(.grouped)
            .navigationTitle(file?.title ?? "Shared file")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(result == nil ? "Cancel" : "Done") { dismiss() } }
                if result == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") { add() }
                            .disabled(file == nil || course == nil || chosen.isEmpty)
                    }
                }
            }
            .task { await load() }
            .onDisappear { unstage() }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 640)
        #endif
    }

    @ViewBuilder
    private func addSection(_ file: SharedFile, _ lib: Library) -> some View {
        Section {
            Picker("Course", selection: $course) {
                if lib.courses.isEmpty { Text("Make a course first").tag(UUID?.none) }
                ForEach(lib.courses) { c in Text(c.name).tag(UUID?.some(c.id)) }
            }
            ForEach(Array(file.contents.enumerated()), id: \.offset) { k, content in
                if content.isSupported {
                    Toggle(isOn: Binding(get: { chosen.contains(k) }, set: { if $0 { chosen.insert(k) } else { chosen.remove(k) } })) {
                        Text("\(content.kindTitle): \(content.name)") + Text("  ·  \(detail(content))").foregroundColor(Theme.textFaint)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(content.name).foregroundStyle(Theme.textMuted)
                        Text("Made with a newer DashCards. Update DashCards to add it.").font(.caption).foregroundStyle(Theme.textFaint)
                    }
                }
            }
        } header: { Text("Add to") } footer: {
            if let note = reuseNote(file, lib) { Text(note) }
        }
    }

    private func detail(_ c: SharedContent) -> String {
        switch c {
        case .quiz(let q): return "\(q.questions.count) question\(q.questions.count == 1 ? "" : "s")"
        case .test(let t): return "\(t.items.count) question\(t.items.count == 1 ? "" : "s") · \(formatPoints(t.items.reduce(0) { $0 + $1.points })) points"
        case .presentation(let p):
            var parts = ["\(p.slideCount) slide\(p.slideCount == 1 ? "" : "s")"]
            let qs = p.questionCount + p.quizBlockCount
            if qs > 0 { parts.append("\(p.quizBlockCount) quiz\(p.quizBlockCount == 1 ? "" : "zes"), \(p.questionCount) question\(p.questionCount == 1 ? "" : "s")") }
            return parts.joined(separator: " · ")
        case .plan(let p): return p.summary
        case .unsupported: return ""
        }
    }

    /// "Warm-up is already in Latin II, so it's used, not copied."
    private func reuseNote(_ file: SharedFile, _ lib: Library) -> String? {
        guard let course else { return nil }
        var names = [String]()
        for (k, c) in file.contents.enumerated() where chosen.contains(k) {
            let quizzes: [SharedQuiz]
            switch c {
            case .quiz(let q): quizzes = [q]
            case .presentation(let p): quizzes = p.quizzes
            default: quizzes = []
            }
            for q in quizzes where lib.duplicate(of: QuestionSet(courseId: course, name: q.name, questions: q.questions), in: course) != nil && !names.contains(q.name) {
                names.append(q.name)
            }
        }
        guard !names.isEmpty else { return nil }
        let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return "\(list) \(names.count == 1 ? "is" : "are") already in \(lib.course(course)?.name ?? "that course"), so \(names.count == 1 ? "it's" : "they're") used, not copied."
    }

    // MARK: Previews

    @ViewBuilder
    private func preview(_ content: SharedContent, index k: Int) -> some View {
        switch content {
        case .quiz(let q):
            Section("Quiz: \(q.name)") { QuestionsPreview(questions: q.questions) }
        case .test(let t):
            Section("Test: \(t.name)") { TestPreview(test: t) }
        case .presentation(let p):
            Section {
                SlideStrip(presentation: p, lessonId: staged[k])
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                if p.notesCount > 0 {
                    Label("Speaker notes on \(p.notesCount) slide\(p.notesCount == 1 ? "" : "s")", systemImage: "text.bubble").foregroundStyle(Theme.textMuted)
                }
                ForEach(Array(p.quizzes.enumerated()), id: \.offset) { _, q in
                    DisclosureGroup("Asks the quiz \(q.name) · \(q.questions.count) question\(q.questions.count == 1 ? "" : "s")") {
                        QuestionsPreview(questions: q.questions)
                    }
                }
                let qs = p.items.compactMap(\.question)
                if !qs.isEmpty {
                    DisclosureGroup("\(qs.count) question\(qs.count == 1 ? "" : "s") between the slides") { QuestionsPreview(questions: qs) }
                }
            } header: { Text("Presentation: \(p.name)") }
        case .plan(let p):
            Section {
                PlanPreview(plan: p, contents: file?.contents ?? [])
            } header: { Text("Course plan: \(p.summary)") } footer: {
                Text("Its units go at the end of the course's plan. Anything left unticked above is left off its day.")
            }
        case .unsupported:
            EmptyView()
        }
    }

    // MARK: Actions

    private func load() async {
        guard file == nil else { return }
        do {
            let f: SharedFile
            switch source {
            case .file(let given, _): f = given
            case .listing(let l): f = try await SharedFiles.fetch(ModuleCatalog.fileURL(l))
            case .url(let u): f = try await SharedFiles.fetch(u)
            }
            chosen = Set(f.contents.indices.filter { f.contents[$0].isSupported })
            course = course ?? courseId ?? library.library.courses.first?.id
            staged = await Self.stage(f)
            file = f
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Couldn't open that file."
        }
    }

    /// Writes each presentation's slide files under a new presentation id, ready to show and to add.
    private static func stage(_ f: SharedFile) async -> [Int: UUID] {
        await Task.detached(priority: .userInitiated) {
            var out = [Int: UUID]()
            // Question pictures are named by their content, so writing them now is harmless (and previews show them).
            for (name, data) in f.media { try? MediaStore.shared.write(data, name: name) }
            for (k, c) in f.contents.enumerated() {
                guard case .presentation(let p) = c else { continue }
                let id = UUID()
                for (name, data) in p.files { try? SlideStore.shared.saveShared(data, name: name, lessonId: id) }
                out[k] = id
            }
            return out
        }.value
    }

    private func unstage() {
        let kept = Set(result?.lessons.map(\.id) ?? [])
        for id in staged.values where !kept.contains(id) { SlideStore.shared.deleteLesson(id) }
    }

    private func add() {
        guard let file, let course else { return }
        let ids = staged
        result = library.update { $0.addShared(file, to: course, only: chosen, lessonIds: ids) }
    }

    private func open(_ l: Lesson) {
        AppNavigator.shared.lessonToOpen = .init(courseId: l.courseId, lessonId: l.id)
        dismiss()
    }
}

/// A presentation's slides in a row, with its questions and quizzes where they come.
struct SlideStrip: View {
    let presentation: SharedPresentation
    /// Where its slide files were written (nil: not yet, so text slides).
    let lessonId: UUID?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            LazyHStack(spacing: 8) {
                ForEach(Array(presentation.items.enumerated()), id: \.offset) { _, item in
                    tile(item)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
        .frame(height: 84)
        .accessibilityLabel("\(presentation.slideCount) slides")
    }

    @ViewBuilder
    private func tile(_ item: PresentationItem) -> some View {
        switch item.type {
        case .slide:
            if let s = item.slide, let lessonId {
                SlideImage(slide: SlideRef(s, lessonId: lessonId), matte: Theme.canvas, outlined: true)
                    .frame(width: 128, height: 72)
            }
        case .question:
            box(icon: "questionmark", text: item.question?.text ?? "Question", fill: Theme.accentSoft, ink: Theme.accentText)
        case .quiz:
            let q = item.quiz.flatMap { presentation.quizzes.indices.contains($0) ? presentation.quizzes[$0] : nil }
            box(icon: "list.bullet.rectangle", text: q.map { "Quiz: \($0.name)" } ?? "Quiz", fill: Theme.accent, ink: .white)
        }
    }

    private func box(icon: String, text: String, fill: Color, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).font(.system(size: 12, weight: .bold))
            Text(text).font(.system(size: 11, weight: .semibold)).lineLimit(3)
        }
        .foregroundStyle(ink)
        .padding(8)
        .frame(width: 128, height: 72, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(fill))
    }
}

/// A quiz's questions, with letter tiles and the right answer in green.
struct QuestionsPreview: View {
    let questions: [Question]
    var body: some View {
        ForEach(Array(questions.enumerated()), id: \.offset) { i, q in
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 8) {
                    Text("\(i + 1). \(q.text)").fontWeight(.medium)
                    Spacer(minLength: 0)
                    if let img = q.image { QuestionImageThumb(image: img, side: 40) }
                }
                ForEach(Array(q.options.enumerated()), id: \.offset) { k, o in
                    HStack(spacing: 8) {
                        LetterTile(letter: q.letter(k), size: 20, fill: k == q.correct ? Theme.right : Theme.ink)
                        Text(o + (k == q.correct ? "  ✓" : "")).font(.callout)
                    }
                }
                if q.correct == nil || q.isUngradedCheck {
                    Text(q.correct == nil ? "Opinion: no right answer" : "Quick check: doesn't count").font(.caption).foregroundStyle(Theme.textFaint)
                }
            }
        }
    }
}

/// A paper test's questions.
struct TestPreview: View {
    let test: ModuleTest
    var body: some View {
        if let ins = test.instructions, !ins.isEmpty { Text(ins).foregroundStyle(Theme.textMuted) }
        ForEach(Array(test.items.enumerated()), id: \.offset) { i, item in
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 8) {
                    (Text("\(i + 1). ") + Text(rich: item.prompt)).fontWeight(.medium)
                    Spacer(minLength: 0)
                    if let img = item.image { QuestionImageThumb(image: img, side: 40) }
                }
                Text("\(item.kind.name) · \(formatPoints(item.points)) point\(item.points == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(Theme.textFaint)
                if item.kind.isBubbled {
                    ForEach(Array(item.options.enumerated()), id: \.offset) { k, o in
                        HStack(spacing: 8) {
                            LetterTile(letter: item.kind == .trueFalse ? (k == 0 ? "T" : "F") : ["A", "B", "C", "D"][min(k, 3)], size: 20,
                                       fill: k == item.correct ? Theme.right : Theme.ink)
                            Text(rich: o).font(.callout)
                        }
                    }
                } else if let key = item.acceptedAnswers.first ?? item.modelAnswer {
                    Text("Key: \(key)").font(.callout).foregroundStyle(Theme.textMuted).lineLimit(3)
                }
                if !item.rubric.isEmpty {
                    Text("Rubric: " + item.rubric.map { "\($0.name) (\(formatPoints($0.maxPoints)))" }.joined(separator: ", "))
                        .font(.caption).foregroundStyle(Theme.textFaint)
                }
            }
        }
    }
}

// MARK: - Opening files and links

/// Everything that opens a shared file: the system handing DashCards a `.dashcards` file
/// (double-click, Open With, Files, AirDrop, Mail), one dropped on the window, and dashcards:
/// links from the website (dashcards://module?url=https://… for modules,
/// dashcards://open?url=https://… for any shared file). Other dashcards: links go to `other`
/// (on iPhone, the pairing code).
struct SharedFileHandler: ViewModifier {
    var other: (URL) -> Void = { _ in }
    @Environment(LibraryStore.self) private var store
    @State private var opening: OpenSharedSheet.Source?
    @State private var dropping = false

    func body(content: Content) -> some View {
        content
            .overlay {
                // While a file is dragged over the window: say what letting go will do.
                if dropping {
                    ZStack {
                        Theme.accent.opacity(0.10)
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                            .padding(12)
                        VStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 40, weight: .semibold))
                            Text("Drop to open in DashCards").font(Theme.display(24))
                            Text("Quizzes, tests and presentations from a .dashcards file").font(.system(size: 14)).foregroundStyle(Theme.textMuted)
                        }
                        .foregroundStyle(Theme.accentText)
                        .padding(28)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.window))
                    }
                    .allowsHitTesting(false)
                }
            }
            .onOpenURL { url in
                if url.isFileURL { open(url); return }
                guard url.scheme == "dashcards", url.host == "module" || url.host == "open" else { other(url); return }
                guard let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
                      let file = URL(string: raw), file.scheme == "https" else { return }
                opening = .url(file)
            }
            .dropDestination(for: URL.self) { urls, _ in
                // .dashcards files, and older module files (JSON) too.
                guard let url = urls.first(where: { SharedFiles.isShared($0) || $0.pathExtension.lowercased() == "json" }) else { return false }
                open(url)
                return true
            } isTargeted: { dropping = $0 }
            .sheet(item: $opening) { OpenSharedSheet(source: $0) }
    }

    private func open(_ url: URL) {
        Task {
            do {
                opening = .file(try await SharedFiles.load(url))
            } catch {
                store.lastError = (error as? LocalizedError)?.errorDescription ?? "Couldn't open \(url.lastPathComponent)."
            }
            #if os(iOS)
            // Files opened from Mail or AirDrop arrive as a copy in Inbox; it's read now.
            if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
            #endif
        }
    }
}

/// "Open a DashCards file…": a file picker for `.dashcards` files (and older module JSON).
struct OpenSharedFileButton: View {
    @Environment(LibraryStore.self) private var store
    var title = "Open a DashCards file…"
    /// The course to add to by default.
    var courseId: UUID? = nil
    var secondary = false
    @State private var picking = false
    @State private var opening: OpenSharedSheet.Source?

    var body: some View {
        Group {
            if secondary {
                Button { picking = true } label: { Label(title, systemImage: "square.and.arrow.down") }.buttonStyle(SecondaryButtonStyle())
            } else {
                Button { picking = true } label: { Label(title, systemImage: "square.and.arrow.down") }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.dashCardsFile, .json]) { result in
            guard case .success(let url) = result else { return }
            Task {
                do { opening = .file(try await SharedFiles.load(url)) } catch {
                    store.lastError = (error as? LocalizedError)?.errorDescription ?? "Couldn't open that file."
                }
            }
        }
        .sheet(item: $opening) { OpenSharedSheet(source: $0, courseId: courseId) }
    }
}


/// A shared plan's outline: units, sections and days, with what's on each day.
struct PlanPreview: View {
    let plan: SharedPlan
    let contents: [SharedContent]

    var body: some View {
        ForEach(Array(plan.units.enumerated()), id: \.offset) { _, unit in
            VStack(alignment: .leading, spacing: 6) {
                Text(unit.title).font(.headline)
                let numbered = numberedDays(unit)
                ForEach(Array(unit.sections.enumerated()), id: \.offset) { s, section in
                    if let t = section.title { Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textMuted).padding(.top, 2) }
                    ForEach(numbered.filter { $0.section == s }, id: \.number) { d in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(d.day.title ?? "Day \(d.number)").font(.caption.weight(.semibold)).frame(width: 64, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                let names = d.day.items.compactMap { contents.indices.contains($0.content) ? contents[$0.content].name : nil }
                                Text(names.isEmpty ? "Nothing planned" : names.joined(separator: " · ")).font(.caption)
                                    .foregroundStyle(names.isEmpty ? Theme.textFaint : Theme.text)
                                if let note = d.day.note { Text(note).font(.caption2).foregroundStyle(Theme.textFaint) }
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func numberedDays(_ unit: SharedPlan.Unit) -> [(section: Int, number: Int, day: SharedPlan.Day)] {
        var n = 0
        return unit.sections.enumerated().flatMap { s, section in section.days.map { d in n += 1; return (s, n, d) } }
    }
}
