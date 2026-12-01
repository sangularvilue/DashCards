import SwiftUI
import DashCardsCore

enum Route: Hashable {
    case course(UUID)
    case classGroup(UUID)
    case questionSet(UUID)
    case test(UUID)
}

struct CoursesView: View {
    @Environment(LibraryStore.self) private var store
    @State private var showNew = false
    @State private var path = NavigationPath()
    @State private var newQuizFor: UUID?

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
                        }
                        ForEach(lib.questionSets(in: course.id)) { set in
                            NavigationLink(value: Route.questionSet(set.id)) {
                                LabeledContent {
                                    Text("\(set.questions.count) questions")
                                } label: {
                                    Label(set.name, systemImage: "list.bullet.rectangle")
                                }
                            }
                        }
                        ForEach(lib.tests(in: course.id)) { test in
                            NavigationLink(value: Route.test(test.id)) {
                                LabeledContent {
                                    Text("\(test.items.count) questions")
                                } label: {
                                    Label(test.displayName, systemImage: "doc.text")
                                }
                            }
                        }
                        Button { newQuizFor = course.id } label: { Label("New quiz", systemImage: "plus") }
                        NavigationLink(value: Route.course(course.id)) {
                            Label("Course settings and classes", systemImage: "gearshape")
                        }
                    } header: {
                        Text(course.name).font(.headline)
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
            .sheet(item: $newQuizFor) { courseId in
                NewQuizSheet(courseId: courseId) { id, _ in path.append(Route.questionSet(id)) }
            }
        }
    }
}

struct NewCourseSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var className = ""
    @State private var names = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Course name, e.g. Latin II", text: $name)
                    TextField("First class, e.g. 3rd Period", text: $className)
                }
                Section {
                    TextEditor(text: $names).frame(minHeight: 160).font(.body.monospaced())
                } header: {
                    Text("Students in this class (optional)")
                } footer: {
                    Text("Paste one name per line. Each student gets the next card number. You can add more classes of this course later.")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("New course")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        store.update { $0.addCourse(name: name, firstClassName: className.isEmpty ? "Class 1" : className, pastedNames: names) }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 480)
        #endif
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

    var body: some View {
        let lib = store.library
        if let course = lib.course(courseId) {
            Form {
                Section("Course") {
                    TextField("Name", text: Binding(get: { course.name }, set: { v in store.update { lib in
                        if let i = lib.courses.firstIndex(where: { $0.id == courseId }) { lib.courses[i].name = v }
                    } }))
                }
                Section {
                    ForEach(lib.classes(in: courseId)) { cls in
                        NavigationLink(value: Route.classGroup(cls.id)) {
                            LabeledContent(cls.name, value: "\(lib.roster(cls.id).count) students")
                        }
                    }
                    Button { showAddClass = true } label: { Label("Add a class", systemImage: "plus") }
                } header: { Text("Classes") } footer: { Text("Each period or section of this course is a class with its own roster and cards.") }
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
            .navigationDestination(item: $openSet) { QuestionSetEditor(setId: $0) }
            .navigationDestination(item: $openTest) { TestPage(testId: $0) }
            .sheet(isPresented: $showNewQuiz) { NewQuizSheet(courseId: courseId) { id, _ in openSet = id } }
            .sheet(isPresented: $sharing) { ShareModuleSheet(courseId: courseId) }
            .confirmationDialog("Delete \(course.name), its classes, questions and history?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    dismiss()
                    store.update { $0.deleteCourse(courseId) }
                }
            }
        }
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
