import SwiftUI
import DashCardsCore

enum Route: Hashable {
    case course(UUID)
    case classGroup(UUID)
    case questionSet(UUID)
    case test(UUID)
    case lesson(UUID)
    case plan(UUID)
}

struct CoursesView: View {
    @Environment(LibraryStore.self) private var store
    @State private var showNew = false
    @State private var path = NavigationPath()
    @State private var newQuizFor: UUID?
    @State private var newReviewFor: UUID?
    @State private var newLessonFor: UUID?
    @State private var action: CourseAction?
    @State private var sharing: ShareChoice?

    var body: some View {
        let lib = store.library
        NavigationStack(path: $path) {
            PhonePage {
                PhonePageHeader(title: "Courses", subtitle: lib.courses.isEmpty ? nil : summary(lib)) {
                    HStack(spacing: 8) {
                        Menu {
                            Button { path.append(ModulesPage()) } label: { Label("Browse modules", systemImage: "square.grid.2x2") }
                        } label: { RoundIconLabel(systemImage: "ellipsis") }
                        .plainMenu()
                        .accessibilityLabel("More")
                        Button { showNew = true } label: { RoundIconLabel(systemImage: "plus", prominent: true) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("New course")
                    }
                }
                if lib.courses.isEmpty {
                    Panel(padding: 20) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("No courses yet").font(Theme.displayScaled(24, relativeTo: .title)).foregroundStyle(Theme.text)
                            Text("A course (like Latin II) holds your quizzes. Each class period of it has its own roster.")
                                .font(.subheadline).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
                            Button("New course") { showNew = true }.buttonStyle(PrimaryButtonStyle())
                            Button("Try it with sample data") { store.replace(with: .sample()) }.buttonStyle(PhoneSecondaryButtonStyle())
                        }
                    }
                }
                ForEach(lib.courses.sorted { $0.createdAt < $1.createdAt }) { course in
                    courseCard(course, lib)
                }
            }
            .phoneRootPage()
            .navigationTitle("Courses")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .course(let id): CourseDetailView(courseId: id)
                case .classGroup(let id): ClassDetailView(classId: id)
                case .questionSet(let id): QuestionSetEditor(setId: id)
                case .test(let id): TestPage(testId: id)
                case .lesson(let id): LessonEditorView(lessonId: id)
                case .plan(let id): CoursePlanView(courseId: id)
                }
            }
            .navigationDestination(for: ModulesPage.self) { _ in ModulesView() }
            .sheet(isPresented: $showNew) { NewCourseSheet() }
            .courseActions($action)
            .sheet(item: $newQuizFor) { courseId in
                NewQuizSheet(courseId: courseId) { id, _ in path.append(Route.questionSet(id)) }
            }
            .sheet(item: $newReviewFor) { courseId in
                NewQuizSheet(courseId: courseId, review: true) { id, _ in path.append(Route.questionSet(id)) }
            }
            .sheet(item: $newLessonFor) { courseId in
                NewLessonSheet(courseId: courseId) { path.append(Route.lesson($0)) }
            }
            .shareSheet($sharing, library: lib)
            .onChange(of: AppNavigator.shared.lessonToOpen, initial: true) { _, t in
                guard let t else { return }
                path.append(Route.lesson(t.lessonId))
                AppNavigator.shared.lessonToOpen = nil
            }
        }
    }

    /// Browse modules, pushed from the ⋯ menu.
    private struct ModulesPage: Hashable {}

    private func summary(_ lib: Library) -> String {
        let n = lib.courses.count, c = lib.classes.count
        return "\(n) course\(n == 1 ? "" : "s") · \(c) class\(c == 1 ? "" : "es") · \(lib.students.count) students"
    }

    /// A course: its name and counts, its classes, then its quizzes, tests and presentations.
    private func courseCard(_ course: Course, _ lib: Library) -> some View {
        let classes = lib.classes(in: course.id)
        let sets = lib.questionSets(in: course.id).filter { !$0.isReview }
        let reviews = lib.questionSets(in: course.id).filter(\.isReview)
        let tests = lib.tests(in: course.id)
        let lessons = lib.lessons(in: course.id)
        let students = Set(classes.flatMap { lib.roster($0.id).map(\.studentId) }).count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(course.name).font(Theme.displayScaled(22, relativeTo: .title2)).tracking(-0.4).foregroundStyle(Theme.text)
                        .accessibilityAddTraits(.isHeader)
                    FlowLayout(spacing: 6) {
                        CountPill(count: classes.count, noun: "class", plural: "classes")
                        CountPill(count: students, noun: "student")
                        CountPill(count: sets.count, noun: "quiz", plural: "quizzes")
                        if !reviews.isEmpty { CountPill(count: reviews.count, noun: "review set") }
                        CountPill(count: tests.count, noun: "test")
                        CountPill(count: lessons.count, noun: "presentation")
                    }
                }
                Spacer(minLength: 4)
                Menu { CourseMenuItems(courseId: course.id, action: $action) } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Theme.textMuted)
                        .frame(width: Theme.touch, height: Theme.touch).contentShape(Rectangle())
                }
                .plainMenu()
                .accessibilityLabel("\(course.name) options")
                .padding(.top, -8).padding(.trailing, -10)
            }
            .padding(.bottom, 12)

            group("Classes") {
                ForEach(classes) { cls in
                    let roster = lib.roster(cls.id)
                    NavigationLink(value: Route.classGroup(cls.id)) {
                        PhoneRow(title: cls.name, subtitle: cardRange(roster)) {
                            SymbolTile(systemImage: "person.3", size: 34)
                        } trailing: {
                            Text("\(roster.count)").font(Theme.displayScaled(17, relativeTo: .body)).monospacedDigit().foregroundStyle(Theme.textMuted)
                        }
                    }
                    .buttonStyle(PressableStyle())
                    .contextMenu { ClassMenuItems(classId: cls.id, action: $action) }
                    RowDivider(inset: 46)
                }
                AddRow(title: "Add a class") { action = .addClass(course.id) }
            }
            group("Plan") {
                let plan = lib.plan(for: course.id)
                let days = plan.days.count
                NavigationLink(value: Route.plan(course.id)) {
                    PhoneRow(title: plan.isEmpty ? "Plan the course" : "Units and days",
                             subtitle: plan.isEmpty ? "Units, days and what's taught each day" : "\(plan.units.count) unit\(plan.units.count == 1 ? "" : "s") · \(days) day\(days == 1 ? "" : "s")") {
                        SymbolTile(systemImage: "calendar.day.timeline.left", size: 34)
                    } trailing: { EmptyView() }
                }
                .buttonStyle(PressableStyle())
            }
            if !sets.isEmpty {
                group("Quizzes") {
                    ForEach(Array(sets.enumerated()), id: \.element.id) { i, set in
                        if i > 0 { RowDivider(inset: 46) }
                        NavigationLink(value: Route.questionSet(set.id)) {
                            PhoneRow(title: set.name, subtitle: "\(set.questions.count) question\(set.questions.count == 1 ? "" : "s")") {
                                SymbolTile(systemImage: "list.bullet.rectangle", size: 34)
                            } trailing: { EmptyView() }
                        }
                        .buttonStyle(PressableStyle())
                        .contextMenu { Button { sharing = .quiz(set.id) } label: { Label("Share…", systemImage: "square.and.arrow.up") } }
                    }
                }
            }
            if !reviews.isEmpty {
                group("Review sets") {
                    ForEach(Array(reviews.enumerated()), id: \.element.id) { i, set in
                        if i > 0 { RowDivider(inset: 46) }
                        NavigationLink(value: Route.questionSet(set.id)) {
                            PhoneRow(title: set.name, subtitle: "\(set.questions.count) question\(set.questions.count == 1 ? "" : "s")") {
                                SymbolTile(systemImage: "list.bullet.rectangle", size: 34)
                            } trailing: { EmptyView() }
                        }
                        .buttonStyle(PressableStyle())
                        .contextMenu { Button { sharing = .quiz(set.id) } label: { Label("Share…", systemImage: "square.and.arrow.up") } }
                    }
                }
            }
            if !tests.isEmpty {
                group("Paper tests") {
                    ForEach(Array(tests.enumerated()), id: \.element.id) { i, test in
                        if i > 0 { RowDivider(inset: 46) }
                        NavigationLink(value: Route.test(test.id)) {
                            PhoneRow(title: test.displayName, subtitle: "\(test.items.count) question\(test.items.count == 1 ? "" : "s")") {
                                SymbolTile(systemImage: "doc.text", size: 34)
                            } trailing: { EmptyView() }
                        }
                        .buttonStyle(PressableStyle())
                        .contextMenu { Button { sharing = .test(test.id) } label: { Label("Share…", systemImage: "square.and.arrow.up") } }
                    }
                }
            }
            if !lessons.isEmpty {
                group("Presentations") {
                    ForEach(Array(lessons.enumerated()), id: \.element.id) { i, lesson in
                        if i > 0 { RowDivider(inset: 46) }
                        NavigationLink(value: Route.lesson(lesson.id)) {
                            PhoneRow(title: lesson.name, subtitle: "\(lesson.slideCount) slide\(lesson.slideCount == 1 ? "" : "s")") {
                                SymbolTile(systemImage: "rectangle.on.rectangle", size: 34)
                            } trailing: { EmptyView() }
                        }
                        .buttonStyle(PressableStyle())
                        .contextMenu { Button { sharing = .presentation(lesson.id) } label: { Label("Share…", systemImage: "square.and.arrow.up") } }
                    }
                }
            }

            HStack(spacing: 10) {
                Button { newQuizFor = course.id } label: { Label("Quiz", systemImage: "plus") }
                    .buttonStyle(PhoneSecondaryButtonStyle())
                    .accessibilityLabel("New quiz")
                Button { newReviewFor = course.id } label: { Label("Review set", systemImage: "plus") }
                    .buttonStyle(PhoneSecondaryButtonStyle())
                    .accessibilityLabel("New review set")
            }
            .padding(.top, 14)
            HStack(spacing: 10) {
                Button { newLessonFor = course.id } label: { Label("Presentation", systemImage: "plus") }
                    .buttonStyle(PhoneSecondaryButtonStyle())
                    .accessibilityLabel("New presentation")
            }
            .padding(.top, 10)
            VStack(spacing: 0) {
                OpenSharedFileButton(courseId: course.id)
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.medium)).foregroundStyle(Theme.accentText)
                    .frame(maxWidth: .infinity, minHeight: Theme.touch, alignment: .leading)
                RowDivider()
                NavigationLink(value: Route.course(course.id)) {
                    PhoneRow(title: "Course settings and tests", chevron: true) {
                        Image(systemName: "gearshape").font(.body).foregroundStyle(Theme.textMuted).frame(width: 20)
                    } trailing: { EmptyView() }
                }
                .buttonStyle(PressableStyle())
            }
            .padding(.top, 6)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).strokeBorder(Theme.line))
        .contextMenu { CourseMenuItems(courseId: course.id, action: $action) }
    }

    private func group<C: View>(_ title: String, @ViewBuilder rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(title).padding(.top, 10).padding(.bottom, 2)
            rows()
        }
    }

    private func cardRange(_ roster: [Enrollment]) -> String {
        let cards = roster.map(\.card)
        guard let lo = cards.min(), let hi = cards.max() else { return "No students yet" }
        return lo == hi ? "Card \(lo)" : "Cards \(lo)–\(hi)"
    }
}

struct CourseDetailView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let courseId: UUID
    @State private var showAddClass = false
    @State private var confirmDelete = false
    @State private var openSet: UUID?
    @State private var showNewQuiz = false
    @State private var showNewReview = false
    @State private var sharing = false
    @State private var openTest: UUID?
    @State private var draft: String?
    @State private var action: CourseAction?

    var body: some View {
        let lib = store.library
        if let course = lib.course(courseId) {
            Form {
                Section("Course") {
                    TextField("Name", text: Binding(get: { draft ?? course.name }, set: { draft = $0 }))
                        .onSubmit(saveName)
                        .onDisappear(perform: saveName)
                }
                Section {
                    ForEach(lib.classes(in: courseId)) { cls in
                        NavigationLink(value: Route.classGroup(cls.id)) {
                            LabeledContent(cls.name, value: "\(lib.roster(cls.id).count) students")
                        }
                        .contextMenu { ClassMenuItems(classId: cls.id, action: $action) }
                    }
                    Button { showAddClass = true } label: { Label("Add a class", systemImage: "plus") }
                    if lib.courses.count > 1 {
                        Button { action = .combine(courseId) } label: { Label("Combine with another course…", systemImage: "arrow.triangle.merge") }
                        Button { action = .shareCourse(courseId) } label: { Label("Share course…", systemImage: "square.and.arrow.up") }
                    }
                } header: { Text("Classes") } footer: { Text("Each period or section of this course is a class with its own roster and cards. Its classes share the quizzes and tests below.") }
                Section {
                    ForEach(lib.questionSets(in: courseId).filter { !$0.isReview }) { set in
                        NavigationLink(value: Route.questionSet(set.id)) {
                            LabeledContent(set.name, value: "\(set.questions.count) questions")
                        }
                    }
                    .onDelete { idx in
                        let sets = lib.questionSets(in: courseId).filter { !$0.isReview }
                        store.update { l in idx.forEach { l.deleteQuestionSet(sets[$0].id) } }
                    }
                    Button { showNewQuiz = true } label: { Label("New quiz", systemImage: "plus") }
                    Button { sharing = true } label: { Label("Share as a module…", systemImage: "square.and.arrow.up") }
                        .disabled(lib.questionSets(in: courseId).allSatisfy { $0.questions.isEmpty })
                } header: { Text("Quizzes") } footer: { Text("Every class of this course can use these.") }
                Section("Review sets") {
                    let reviews = lib.questionSets(in: courseId).filter(\.isReview)
                    ForEach(reviews) { set in
                        NavigationLink(value: Route.questionSet(set.id)) {
                            LabeledContent(set.name, value: "\(set.questions.count) questions")
                        }
                    }
                    .onDelete { idx in store.update { l in idx.forEach { l.deleteQuestionSet(reviews[$0].id) } } }
                    Button { showNewReview = true } label: { Label("New review set", systemImage: "plus") }
                }
                CourseTestsSection(courseId: courseId) { openTest = $0 }
                Section {
                    Button("Delete course", role: .destructive) { confirmDelete = true }
                }
            }
            .formStyle(.grouped)
            .phoneFormStyle()
            .navigationTitle(course.name)
            .sheet(isPresented: $showAddClass) { AddClassSheet(courseId: courseId) }
            .courseActions($action)
            .navigationDestination(item: $openSet) { QuestionSetEditor(setId: $0) }
            .navigationDestination(item: $openTest) { TestPage(testId: $0) }
            .sheet(isPresented: $showNewQuiz) { NewQuizSheet(courseId: courseId) { id, _ in openSet = id } }
            .sheet(isPresented: $showNewReview) { NewQuizSheet(courseId: courseId, review: true) { id, _ in openSet = id } }
            .sheet(isPresented: $sharing) { ShareSheet(courseId: courseId) }
            .confirmationDialog("Delete \(course.name), its classes, quizzes, tests and history?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    dismiss()
                    store.update { $0.deleteCourse(courseId) }
                }
            }
        }
    }

    /// Saves the name typed, unless it's empty (then the old name stays).
    private func saveName() {
        guard let draft else { return }
        if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { store.update { try $0.renameCourse(courseId, to: draft) } }
        self.draft = nil
    }
}

struct AddClassSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let courseId: UUID
    @State private var name = ""
    @State private var names = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Class name, e.g. 4th Period", text: $name)
                Section {
                    TextEditor(text: $names).frame(minHeight: 160).font(.body.monospaced())
                } header: { Text("Students (optional)") } footer: { Text("One name per line.") }
            }
            .formStyle(.grouped)
            .navigationTitle("Add a class")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        store.update { $0.addClass(to: courseId, name: name, pastedNames: names) }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 420)
        #endif
    }
}
