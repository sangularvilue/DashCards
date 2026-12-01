import SwiftUI
import DashCardsCore

/// First run: from an empty app to ready-for-the-first-question in four steps
/// (design bible §7). Name the course, add students, print cards, set up the camera.
struct WelcomeView: View {
    enum Step: Int, CaseIterable { case course, students, cards, camera }

    @Environment(LibraryStore.self) private var store
    @AppStorage("welcome.done") private var done = false
    #if os(iOS)
    @AppStorage("accessoryMode") private var accessoryMode = false
    @State private var choosing = UIDevice.current.userInterfaceIdiom == .phone
    #endif
    @State private var step = Step.course
    @State private var courseName = ""
    @State private var className = ""
    @State private var names = ""
    @State private var classId: UUID?
    @State private var newQuizFor: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Wordmark(size: 22)
                #if os(iOS)
                if choosing { phoneChoice } else { steps }
                #else
                steps
                #endif
            }
            .padding(.horizontal, 28).padding(.vertical, 32)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.window)
        .sheet(item: $newQuizFor) { courseId in
            NewQuizSheet(courseId: courseId) { _, _ in done = true }
        }
    }

    #if os(iOS)
    /// On an iPhone, most teachers use it as the camera for a Mac or iPad.
    private var phoneChoice: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("How will you use this iPhone?").font(Theme.display(30))
            choiceButton("As the camera for my Mac or iPad",
                         detail: "Your classes live on the Mac or iPad. This phone reads the cards and moves the session on. Recommended.",
                         primary: true) { done = true; accessoryMode = true }
            choiceButton("On its own",
                         detail: "Set up classes here and use this phone's camera. You'll need a projector connected to see questions.",
                         primary: false) { choosing = false }
        }
    }

    private func choiceButton(_ title: String, detail: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 17, weight: .semibold))
                Text(detail).font(.system(size: 14)).opacity(0.85).multilineTextAlignment(.leading)
            }
            .foregroundStyle(primary ? Color.white : Theme.text)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.answered, style: .continuous).fill(primary ? Theme.ink : Theme.canvas))
        }
        .buttonStyle(.plain)
    }
    #endif

    private var steps: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { s in
                    Capsule().fill(s.rawValue <= step.rawValue ? Theme.accent : Theme.line).frame(height: 5)
                }
            }
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            Group {
                switch step {
                case .course: courseStep
                case .students: studentsStep
                case .cards: cardsStep
                case .camera: cameraStep
                }
            }
            HStack {
                if step == .course {
                    Button("Try it with sample data instead") {
                        store.replace(with: .sample())
                        done = true
                    }
                    .buttonStyle(.borderless).foregroundStyle(Theme.accentText)
                } else {
                    Button("Back") { step = Step(rawValue: step.rawValue - 1) ?? .course }.buttonStyle(SecondaryButtonStyle())
                }
                Spacer()
            }
        }
    }

    private func header(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.display(32)).fixedSize(horizontal: false, vertical: true)
            Text(detail).font(.system(size: 15)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var courseStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("Name your course", "A course holds your quizzes, like Latin II. Each class period of it gets its own students.")
            field("Course", text: $courseName, prompt: "e.g. Latin II")
            field("First class", text: $className, prompt: "e.g. 3rd Period")
            Button("Next") {
                let (_, cls) = store.update { $0.addCourse(name: courseName.trimmingCharacters(in: .whitespaces),
                                                           firstClassName: className.isEmpty ? "Class 1" : className) }!
                classId = cls.id
                step = .students
            }
            .buttonStyle(PrimaryButtonStyle(large: true))
            .disabled(courseName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private var studentsStep: some View {
        let count = Library.parseNames(names).count
        return VStack(alignment: .leading, spacing: 16) {
            header("Add your students", "Paste their names, one per line, from a spreadsheet or your school's system. Each gets their own card.")
            TextEditor(text: $names)
                .font(.system(size: 15))
                .frame(minHeight: 200)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.tile).fill(Theme.canvas))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile).strokeBorder(Theme.line))
            Button(count == 0 ? "Skip for now" : "Add \(count) student\(count == 1 ? "" : "s")") {
                if count > 0, let classId { store.update { try $0.enroll(names: Library.parseNames(names), in: classId) } }
                step = .cards
            }
            .buttonStyle(PrimaryButtonStyle(large: true))
        }
    }

    private var cardsStep: some View {
        let lib = store.library
        let roster = classId.map(lib.roster) ?? []
        return VStack(alignment: .leading, spacing: 16) {
            header("Print their cards", roster.isEmpty
                   ? "Once you've added students, print their cards from the class page. Each card is one page, with the student's name on it."
                   : "One page per student, with their name under the card. Print at 100% on matte card stock; don't laminate, as glare stops the camera reading it.")
            if !roster.isEmpty, let cls = classId.flatMap(lib.classGroup) {
                HStack(spacing: 12) {
                    ForEach(roster.prefix(3)) { e in
                        VStack(spacing: 4) {
                            CardThumbnail(number: e.card, size: .large).frame(width: 90, height: 90)
                            Text(e.name).font(.system(size: 12)).foregroundStyle(Theme.textMuted).lineLimit(1)
                        }
                    }
                }
                PrintCardsMenu(roster: roster, title: lib.displayName(cls)).fixedSize()
            }
            Button("Next") { step = .camera }.buttonStyle(PrimaryButtonStyle(large: true))
        }
    }

    @ViewBuilder private var cameraStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            #if os(macOS)
            header("Pair your iPhone", "Your iPhone makes the best camera: sweep it across the room and every card counts. Install DashCards on it, then scan this code with its Camera app. You can also use this Mac's camera.")
            RemoteCameraPanel(host: remoteHostOrNil)
            #else
            if UIDevice.current.userInterfaceIdiom == .pad {
                header("Pair your iPhone", "An iPhone makes the best camera: sweep it across the room and every card counts. Install DashCards on it, then scan this code with its Camera app. You can also use this iPad's camera.")
                RemoteCameraPanel(host: remoteHostOrNil)
            } else {
                header("Your camera is ready", "This iPhone reads the cards. Connect a projector with an HDMI adapter or AirPlay to show the questions to the class.")
            }
            #endif
            Button("Write your first quiz") {
                if let courseId = classId.flatMap(store.library.classGroup)?.courseId { newQuizFor = courseId } else { done = true }
            }
            .buttonStyle(PrimaryButtonStyle(large: true))
            Button("Done for now") { done = true }.buttonStyle(.borderless).foregroundStyle(Theme.accentText)
        }
        .onAppear { remoteHost.start() }
    }

    @Environment(RemoteCameraHost.self) private var remoteHost
    private var remoteHostOrNil: RemoteCameraHost { remoteHost }

    private func field(_ label: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.textMuted)
            TextField(label, text: text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .padding(12)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.tile).fill(Theme.canvas))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile).strokeBorder(Theme.line))
        }
    }
}
