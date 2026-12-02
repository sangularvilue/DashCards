import SwiftUI
import DashCardsCore

enum Route: Hashable {
    case course(UUID)
    case classGroup(UUID)
    case questionSet(UUID)
    case test(UUID)
    case lesson(UUID)
}

struct CoursesView: View {
    @Environment(LibraryStore.self) private var store
    @State private var showNew = false
    @State private var path = NavigationPath()
    @State private var newQuizFor: UUID?
    @State private var newLessonFor: UUID?
    @State private var action: CourseAction?
    @State private var sharing: ShareChoice?

    var body: some View {
        let lib = store.library
        NavigationStack(path: $path) {
            List {
                ForEach(lib.courses.sorted { $0.createdAt < $1.createdAt }) { course in
                    Section {
                        ForEach(lib.classes(in: course.id)) { cls in
                            NavigationLink(value: Route.classGroup(cls.id)) {
                                LabeledContent(cls.name, value: "\(lib.roster(cls.id).count) students")
                            }
                            .contextMenu { ClassMenuItems(classId: cls.id, action: $action) }
                        }
                        Button { action = .addClass(course.id) } label: {
                            Label("Add a class", systemImage: "plus").font(.subheadline).foregroundStyle(Theme.textFaint)
                        }
                        ForEach(lib.questionSets(in: course.id)) { set in
                            NavigationLink(value: Route.questionSet(set.id)) {
                                LabeledContent {
                                    Text("\(set.questions.count) questions")
                                } label: {
                                    Label(set.name, systemImage: "list.bullet.rectangle")
                                }
                            }
                            .contextMenu { Button { sharing = .quiz(set.id) } label: { Label("Share…", systemImage: "square.and.arrow.up") } }
                        }
                        ForEach(lib.tests(in: course.id)) { test in
                            NavigationLink(value: Route.test(test.id)) {
                                LabeledContent {
                                    Text("\(test.items.count) questions")
                                } label: {
                                    Label(test.displayName, systemImage: "doc.text")
                                }
                            }
                            .contextMenu { Button { sharing = .test(test.id) } label: { Label("Share…", systemImage: "square.and.arrow.up") } }
                        }
                        ForEach(lib.lessons(in: course.id)) { lesson in
                            NavigationLink(value: Route.lesson(lesson.id)) {
                                LabeledContent {
                                    Text("\(lesson.slideCount) slides")
                                } label: {
                                    Label(lesson.name, systemImage: "rectangle.on.rectangle")
                                }
                            }
                            .contextMenu { Button { sharing = .presentation(lesson.id) } label: { Label("Share…", systemImage: "square.and.arrow.up") } }
                        }
                        Button { newQuizFor = course.id } label: { Label("New quiz", systemImage: "plus") }
                        Button { newLessonFor = course.id } label: { Label("New presentation", systemImage: "plus") }
                        OpenSharedFileButton(courseId: course.id)
                        NavigationLink(value: Route.course(course.id)) {
                            Label("Course settings and classes", systemImage: "gearshape")
                        }
                    } header: {
                        HStack {
                            Text(course.name).font(.headline)
                            Spacer()
                            Menu { CourseMenuItems(courseId: course.id, action: $action) } label: {
                                Image(systemName: "ellipsis.circle").font(.body)
                            }
                            .accessibilityLabel("\(course.name) options")
                        }
                    }
                }
            }
            .overlay {
                if lib.courses.isEmpty {
                    ContentUnavailableView {
                        Label("No courses yet", systemImage: "books.vertical")
                    } description: {
                        Text("A course (like Latin II) holds your quizzes. Each class period of it has its own roster.")
                    } actions: {
                        Button("New course") { showNew = true }.buttonStyle(.borderedProminent)
                        Button("Try it with sample data") { store.replace(with: .sample()) }
                    }
                }
            }
            .navigationTitle("Courses")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .course(let id): CourseDetailView(courseId: id)
                case .classGroup(let id): ClassDetailView(classId: id)
                case .questionSet(let id): QuestionSetEditor(setId: id)
                case .test(let id): TestPage(testId: id)
                case .lesson(let id): LessonEditorView(lessonId: id)
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showNew = true } label: { Label("New course", systemImage: "plus") }
                }
                ToolbarItem(placement: .secondaryAction) {
                    NavigationLink { ModulesView() } label: { Label("Browse modules", systemImage: "square.grid.2x2") }
                }
            }
            .sheet(isPresented: $showNew) { NewCourseSheet() }
            .courseActions($action)
            .sheet(item: $newQuizFor) { courseId in
                NewQuizSheet(courseId: courseId) { id, _ in path.append(Route.questionSet(id)) }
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
}

struct CourseDetailView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let courseId: UUID
    @State private var showAddClass = false
    @State private var confirmDelete = false
    @State private var openSet: UUID?
    @State private var showNewQuiz = false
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
                    ForEach(lib.questionSets(in: courseId)) { set in
                        NavigationLink(value: Route.questionSet(set.id)) {
                            LabeledContent(set.name, value: "\(set.questions.count) questions")
                        }
                    }
                    .onDelete { idx in
                        let sets = lib.questionSets(in: courseId)
                        store.update { l in idx.forEach { l.deleteQuestionSet(sets[$0].id) } }
                    }
                    Button { showNewQuiz = true } label: { Label("New quiz", systemImage: "plus") }
                    Button { sharing = true } label: { Label("Share as a module…", systemImage: "square.and.arrow.up") }
                        .disabled(lib.questionSets(in: courseId).allSatisfy { $0.questions.isEmpty })
                } header: { Text("Quizzes") } footer: { Text("Every class of this course can use these.") }
                CourseTestsSection(courseId: courseId) { openTest = $0 }
                Section {
                    Button("Delete course", role: .destructive) { confirmDelete = true }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(course.name)
            .sheet(isPresented: $showAddClass) { AddClassSheet(courseId: courseId) }
            .courseActions($action)
            .navigationDestination(item: $openSet) { QuestionSetEditor(setId: $0) }
            .navigationDestination(item: $openTest) { TestPage(testId: $0) }
            .sheet(isPresented: $showNewQuiz) { NewQuizSheet(courseId: courseId) { id, _ in openSet = id } }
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
