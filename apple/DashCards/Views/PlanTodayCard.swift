import SwiftUI
import DashCardsCore

/// "Today" for a class whose course has a plan: where the class is (Unit 4 › 4.2 › Day 3),
/// that day's presentations, quizzes and tests in order with a button each, and moving on.
struct PlanTodayCard: View {
    @Environment(LibraryStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    let classId: UUID
    /// Opens the course's plan, where the caller can show it.
    var openPlan: (() -> Void)? = nil
    @State private var presenting: UUID?
    @State private var openTest: UUID?

    var body: some View {
        let lib = store.library
        if let cls = lib.classGroup(classId), lib.hasPlan(cls.courseId) {
            let plan = lib.plan(for: cls.courseId)
            let today = lib.today(of: classId)
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    SectionLabel("Today · \(cls.name)")
                    Spacer()
                    dayMenu(plan, today: today)
                }
                if let today {
                    dayBody(today, plan: plan, lib: lib, roster: lib.roster(classId).count)
                } else if plan.days.isEmpty {
                    Text("The plan has no days yet.").font(.subheadline).foregroundStyle(Theme.textMuted)
                    if let openPlan { Button("Open the plan", action: openPlan).buttonStyle(SecondaryButtonStyle()) }
                } else {
                    Label("\(cls.name) has done every day of the plan.", systemImage: "checkmark.seal")
                        .font(.subheadline.weight(.medium)).foregroundStyle(Theme.right)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.window))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.accentLine))
            .sheet(item: $presenting) { PresentLessonSheet(lessonId: $0) }
            .sheet(item: $openTest) { id in
                NavigationStack {
                    TestEditorView(testId: id)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { openTest = nil } } }
                }
                #if os(macOS)
                .frame(minWidth: 720, minHeight: 640)
                #endif
            }
        }
    }

    private func dayBody(_ d: CoursePlan.DayRef, plan: CoursePlan, lib: Library, roster: Int) -> some View {
        let done = lib.isDone(d.value, classId: classId)
        let next = lib.nextDay(of: classId)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.path(d).dropLast().joined(separator: " › "))
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).lineLimit(2)
                HStack(spacing: 8) {
                    Text(plan.dayTitle(d)).font(Theme.displayScaled(22, relativeTo: .title2)).tracking(-0.4).foregroundStyle(Theme.text)
                    if done { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.right).accessibilityLabel("Done") }
                }
            }
            if let note = d.value.note, !note.isEmpty {
                Text(note).font(.system(size: 13)).foregroundStyle(Theme.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 6) {
                ForEach(d.value.items) { item in
                    if let name = lib.name(of: item) { itemRow(item, name: name, lib: lib, roster: roster) }
                }
            }
            if d.value.items.isEmpty && (d.value.note ?? "").isEmpty {
                Text("Nothing planned for this day.").font(.system(size: 13)).foregroundStyle(Theme.textFaint)
            }
            HStack(spacing: 10) {
                if let prev = lib.previousDay(of: classId) {
                    Button { store.update { $0.setDay(prev.id, classId: classId) } } label: {
                        Label(plan.dayTitle(prev), systemImage: "chevron.left").lineLimit(1)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .help("Back to the day before")
                }
                Spacer(minLength: 4)
                if let next {
                    let label = "Next: \(plan.dayTitle(next))" + (plan.units[next.unit].id == plan.units[d.unit].id ? "" : " of \(plan.units[next.unit].title)")
                    if done {
                        Button { store.update { $0.advance(classId: classId) } } label: { Label(label, systemImage: "chevron.right").lineLimit(1) }
                            .buttonStyle(PrimaryButtonStyle(compact: true)).fixedSize()
                    } else {
                        Button { store.update { $0.advance(classId: classId) } } label: { Label(label, systemImage: "chevron.right").lineLimit(1) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                } else if done {
                    Text("End of the plan").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                }
            }
            .padding(.top, 2)
        }
    }

    private func itemRow(_ item: PlanItem, name: String, lib: Library, roster: Int) -> some View {
        let doneAt = lib.progress(of: classId).done[item.id]
        return HStack(spacing: 10) {
            Button {
                store.update { $0.setDone(item.id, doneAt == nil, classId: classId) }
            } label: {
                Image(systemName: doneAt == nil ? "circle" : "checkmark.circle.fill")
                    .font(.system(size: 18)).foregroundStyle(doneAt == nil ? Theme.lineStrong : Theme.right)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(doneAt == nil ? "Mark done" : "Mark not done")
            .accessibilityLabel(doneAt == nil ? "Mark \(name) done" : "Mark \(name) not done")
            Image(systemName: PlanItemStyle.icon(item.kind)).font(.system(size: 13)).foregroundStyle(Theme.textMuted).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text).lineLimit(2)
                Text(doneAt.map { "Done \($0.formatted(.relative(presentation: .named)))" } ?? PlanItemStyle.noun(item.kind))
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
            Spacer(minLength: 6)
            action(item, done: doneAt != nil, lib: lib, roster: roster)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(Theme.canvas))
    }

    @ViewBuilder
    private func action(_ item: PlanItem, done: Bool, lib: Library, roster: Int) -> some View {
        actionButton(item, done: done, lib: lib, roster: roster).lineLimit(1).fixedSize()
    }

    @ViewBuilder
    private func actionButton(_ item: PlanItem, done: Bool, lib: Library, roster: Int) -> some View {
        switch item.kind {
        case .quiz:
            let set = lib.questionSets.first { $0.id == item.ref }
            let empty = set?.questions.isEmpty ?? true
            let partway = set.flatMap { lib.resumableRun(of: $0, classId: classId) }
            if let partway, roster > 0 {
                Menu {
                    Button("Resume · \(partway.next + 1) of \(set?.questions.count ?? 0)") { runQuiz(item.ref, resume: true) }
                    Button("Start over") { runQuiz(item.ref) }
                } label: {
                    Text("Run").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accentText)
                }
                .plainMenu()
            } else {
            Button(done ? "Run again" : "Run") { runQuiz(item.ref) }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(empty || roster == 0)
                .help(roster == 0 ? "Add students to this class first." : empty ? "This quiz has no questions yet." : "Start it with this class")
            }
        case .presentation:
            Button(done ? "Present again" : "Present") { claimClass(); presenting = item.ref }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(roster == 0)
        case .test:
            Button("Open") { openTest = item.ref }
                .buttonStyle(SecondaryButtonStyle())
        }
    }

    private func dayMenu(_ plan: CoursePlan, today: CoursePlan.DayRef?) -> some View {
        Menu {
            ForEach(plan.units) { unit in
                Section(unit.title) {
                    ForEach(plan.days.filter { plan.units[$0.unit].id == unit.id }) { d in
                        Button {
                            store.update { $0.setDay(d.id, classId: classId) }
                        } label: {
                            let t = plan.path(d).dropFirst().joined(separator: " › ")
                            if d.id == today?.id { Label(t, systemImage: "checkmark") } else { Text(t) }
                        }
                    }
                }
            }
            if let openPlan {
                Divider()
                Button("Open the plan", action: openPlan)
            }
        } label: {
            Text("Go to day").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accentText)
        }
        .plainMenu()
        .fixedSize()
    }

    /// The class on screen is the one sessions start with.
    private func claimClass() {
        UserDefaults.standard.set(classId.uuidString, forKey: "run.classId")
    }

    private func runQuiz(_ id: UUID, resume: Bool = false) {
        claimClass()
        UserDefaults.standard.set(id.uuidString, forKey: "run.setId")
        if let config = SessionSetupView.savedConfig(store.library) { runner.start(config, resume: resume) }
    }
}
