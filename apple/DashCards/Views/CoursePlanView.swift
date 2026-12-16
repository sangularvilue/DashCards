import SwiftUI
import DashCardsCore

/// A course's plan: units, their sections (if the teacher splits them), and days, each day
/// listing what's taught. Days drag to reorder (anywhere in the plan); things not on a day yet
/// wait at the bottom and drag onto a day, or go there from their menu.
struct CoursePlanView: View {
    @Environment(LibraryStore.self) private var store
    let courseId: UUID
    @State private var editingDay: UUID?
    @State private var renaming: Renaming?
    @State private var newName = ""
    @State private var deletingUnit: PlanUnit?
    @State private var dropTarget: String?

    /// What the rename alert is renaming (or naming, for something just added).
    enum Renaming: Identifiable, Equatable {
        case unit(UUID), section(unit: UUID, section: UUID), newSection(unit: UUID)
        var id: String {
            switch self {
            case .unit(let u): "u\(u)"
            case .section(_, let s): "s\(s)"
            case .newSection(let u): "n\(u)"
            }
        }
    }

    var body: some View {
        let lib = store.library
        let plan = lib.plan(for: courseId)
        let days = plan.days
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(lib, plan: plan, dayCount: days.count)
                if plan.isEmpty {
                    emptyState
                } else {
                    classStrip(lib, plan: plan)
                    ForEach(plan.units) { unit in unitCard(unit, plan: plan, lib: lib) }
                    Button { addUnit() } label: { Label("Add a unit", systemImage: "plus") }
                        .buttonStyle(.plain).foregroundStyle(Theme.accentText).font(.system(size: 14, weight: .semibold))
                }
                unplannedCard(lib, plan: plan)
            }
            .padding(Device.isPhone ? 16 : 24)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
        .navigationTitle(Device.isPhone ? "Plan" : "")
        .sheet(item: $editingDay) { id in PlanDayEditor(courseId: courseId, dayId: id) }
        .alert(renameTitle, isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") { applyRename() }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            if case .newSection = renaming { Text("Like “4.1” or “4.1 Rules of division”. The unit's days so far go in this section.") }
        }
        .confirmationDialog("Delete \(deletingUnit?.title ?? "this unit")?", isPresented: Binding(get: { deletingUnit != nil }, set: { if !$0 { deletingUnit = nil } }), titleVisibility: .visible) {
            Button("Delete unit", role: .destructive) {
                if let id = deletingUnit?.id { store.update { $0.updatePlan(courseId) { $0.units.removeAll { $0.id == id } } } }
                deletingUnit = nil
            }
        } message: { Text("Its days go from the plan. The presentations, quizzes and tests on them stay in the course.") }
    }

    // MARK: Header

    private func header(_ lib: Library, plan: CoursePlan, dayCount: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Plan").font(Theme.display(28))
                Text([lib.course(courseId)?.name, plan.isEmpty ? nil : "\(plan.units.count) unit\(plan.units.count == 1 ? "" : "s") · \(dayCount) day\(dayCount == 1 ? "" : "s")"]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13)).foregroundStyle(Theme.textMuted)
            }
            Spacer()
            if !plan.isEmpty {
                Button { addUnit() } label: { Label("Add a unit", systemImage: "plus") }
                    .buttonStyle(PrimaryButtonStyle(compact: true)).fixedSize()
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "calendar.day.timeline.left").font(.system(size: 40)).foregroundStyle(Theme.accentText)
            Text("Plan the course in units and days").font(Theme.display(22)).multilineTextAlignment(.center)
            Text("Put the presentations, quizzes and tests you'll use on each day. Every class keeps its own place, so its page opens on today's day, and running something ticks it off.")
                .font(.system(size: 14)).foregroundStyle(Theme.textMuted).multilineTextAlignment(.center).frame(maxWidth: 460)
            Button("Add the first unit") { addUnit() }.buttonStyle(PrimaryButtonStyle(compact: true)).fixedSize()
            Text("Split a unit into sections (4.1, 4.2…) only if you want to.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50).padding(.horizontal, 16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.window))
    }

    /// Where each class is: "3rd Period · Unit 4 › Day 3".
    @ViewBuilder
    private func classStrip(_ lib: Library, plan: CoursePlan) -> some View {
        let classes = lib.classes(in: courseId)
        if !classes.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(classes) { cls in
                    let today = lib.today(of: cls.id)
                    HStack(spacing: 6) {
                        Text(cls.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                        Text(today.map { plan.path($0).joined(separator: " › ") } ?? (plan.days.isEmpty ? "No days yet" : "Plan done"))
                            .font(.system(size: 12)).foregroundStyle(Theme.textMuted).lineLimit(1)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Theme.window))
                    .overlay(Capsule().strokeBorder(Theme.line))
                }
            }
        }
    }

    // MARK: Units

    private func unitCard(_ unit: PlanUnit, plan: CoursePlan, lib: Library) -> some View {
        let numbers = Dictionary(plan.days.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let here = Dictionary(grouping: lib.classes(in: courseId).compactMap { c in lib.today(of: c.id).map { ($0.id, c.name) } }, by: \.0)
            .mapValues { $0.map(\.1) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(unit.title).font(Theme.display(20)).foregroundStyle(Theme.text)
                Spacer()
                Menu {
                    Button("Rename…") { startRename(.unit(unit.id), current: unit.title) }
                    Button("Add a day") { addDay(unit.id, section: nil) }
                    Button(unit.hasSections ? "Add a section…" : "Split into sections…") { startRename(.newSection(unit: unit.id), current: "") }
                    Divider()
                    Button("Move up") { moveUnit(unit.id, by: -1) }.disabled(plan.units.first?.id == unit.id)
                    Button("Move down") { moveUnit(unit.id, by: 1) }.disabled(plan.units.last?.id == unit.id)
                    Divider()
                    Button("Delete unit…", role: .destructive) { deletingUnit = unit }
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Theme.textMuted)
                        .frame(width: 32, height: 28).contentShape(Rectangle())
                }
                .plainMenu()
                .accessibilityLabel("\(unit.title) options")
            }
            .padding(.bottom, 8)
            ForEach(unit.sections) { section in
                if let title = section.title {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.textMuted)
                        Spacer()
                        Menu {
                            Button("Rename…") { startRename(.section(unit: unit.id, section: section.id), current: title) }
                            Button("Add a day") { addDay(unit.id, section: section.id) }
                            Divider()
                            Button("Remove section (keep its days)", role: .destructive) {
                                store.update { $0.updatePlan(courseId) { p in
                                    if let u = p.units.firstIndex(where: { $0.id == unit.id }) { p.units[u].removeSection(section.id) }
                                } }
                            }
                        } label: {
                            Image(systemName: "ellipsis").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textFaint)
                                .frame(width: 28, height: 24).contentShape(Rectangle())
                        }
                        .plainMenu()
                        .accessibilityLabel("\(title) options")
                    }
                    .padding(.top, 10).padding(.bottom, 4)
                }
                ForEach(section.days) { day in
                    if let ref = numbers[day.id] {
                        dayRow(ref, plan: plan, lib: lib, classesHere: here[day.id] ?? [])
                    }
                }
                addDayRow(unit: unit.id, section: section)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.window))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.line))
    }

    private func dayRow(_ d: CoursePlan.DayRef, plan: CoursePlan, lib: Library, classesHere: [String]) -> some View {
        let key = "day:\(d.id)"
        return Button { editingDay = d.id } label: {
            HStack(alignment: .top, spacing: 12) {
                Text(plan.dayTitle(d)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    .frame(width: Device.isPhone ? 64 : 92, alignment: .leading)
                    .lineLimit(2)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(d.value.items) { item in
                        if let name = lib.name(of: item) {
                            Label { Text(name).lineLimit(1) } icon: { Image(systemName: PlanItemStyle.icon(item.kind)) }
                                .font(.system(size: 13)).foregroundStyle(Theme.text)
                        }
                    }
                    if let note = d.value.note, !note.isEmpty {
                        Text(note).font(.system(size: 12)).foregroundStyle(Theme.textMuted).lineLimit(2)
                    }
                    if d.value.items.isEmpty && (d.value.note ?? "").isEmpty {
                        Text("Nothing planned yet").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                    }
                }
                Spacer(minLength: 6)
                if !classesHere.isEmpty {
                    Text(classesHere.joined(separator: ", "))
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accentText)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Theme.accentSoft))
                        .help("Where \(classesHere.count == 1 ? "this class is" : "these classes are") in the plan")
                }
            }
            .padding(.vertical, 9).padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(dropTarget == key ? Theme.accentSoft : Theme.canvas))
            .overlay(alignment: .top) {
                // Where a dragged day lands: just above this one.
                if dropTarget == key { Rectangle().fill(Theme.accent).frame(height: 2).offset(y: -3) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 3)
        .draggable("day:\(d.id.uuidString)")
        .dropDestination(for: String.self) { strings, _ in
            dropTarget = nil
            return drop(strings, onDay: d.id)
        } isTargeted: { on in
            if on { dropTarget = key } else if dropTarget == key { dropTarget = nil }
        }
        .contextMenu {
            Button("Edit day…") { editingDay = d.id }
            Button("Delete day", role: .destructive) { store.update { $0.updatePlan(courseId) { $0.removeDay(d.id) } } }
        }
        .accessibilityHint("Opens the day")
    }

    private func addDayRow(unit: UUID, section: PlanSection) -> some View {
        let key = "end:\(section.id)"
        return Button { addDay(unit, section: section.id) } label: {
            Label("Add a day", systemImage: "plus").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accentText)
                .padding(.vertical, 7).padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .strokeBorder(dropTarget == key ? Theme.accent : Theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 3)
        // Dropping a day here moves it to the end of this section.
        .dropDestination(for: String.self) { strings, _ in
            dropTarget = nil
            guard let s = strings.first, s.hasPrefix("day:"), let id = UUID(uuidString: String(s.dropFirst(4))) else { return false }
            store.update { $0.updatePlan(courseId) { $0.moveDay(id, before: nil, inSection: section.id) } }
            return true
        } isTargeted: { on in
            if on { dropTarget = key } else if dropTarget == key { dropTarget = nil }
        }
    }

    // MARK: Not planned yet

    @ViewBuilder
    private func unplannedCard(_ lib: Library, plan: CoursePlan) -> some View {
        let items = lib.unplanned(in: courseId)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Not on any day yet")
                Text(plan.days.isEmpty ? "Add a unit and a day, then put these on it." : "Drag one onto a day, or choose a day from its menu.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                FlowLayout(spacing: 8) {
                    ForEach(items) { item in
                        if let name = lib.name(of: item) {
                            Menu {
                                if plan.days.isEmpty { Text("No days yet") }
                                ForEach(plan.units) { unit in
                                    Section(unit.title) {
                                        ForEach(plan.days.filter { plan.units[$0.unit].id == unit.id }) { d in
                                            Button(plan.path(d).dropFirst().joined(separator: " › ")) { put(item, on: d.id) }
                                        }
                                    }
                                }
                            } label: {
                                Label { Text(name).lineLimit(1) } icon: { Image(systemName: PlanItemStyle.icon(item.kind)) }
                                    .font(.system(size: 13)).foregroundStyle(Theme.text)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.window))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line))
                            }
                            .plainMenu()
                            .draggable("item:\(item.kind.rawValue):\(item.ref.uuidString)")
                        }
                    }
                }
            }
        }
    }

    // MARK: Changes

    private func drop(_ strings: [String], onDay dayId: UUID) -> Bool {
        guard let s = strings.first else { return false }
        if s.hasPrefix("day:"), let id = UUID(uuidString: String(s.dropFirst(4))) {
            store.update { $0.updatePlan(courseId) { $0.moveDay(id, before: dayId) } }
            return true
        }
        let parts = s.split(separator: ":")
        if parts.count == 3, parts[0] == "item", let kind = PlanItem.Kind(rawValue: String(parts[1])), let ref = UUID(uuidString: String(parts[2])) {
            put(PlanItem(kind: kind, ref: ref), on: dayId)
            return true
        }
        return false
    }

    private func put(_ item: PlanItem, on dayId: UUID) {
        store.update { $0.updatePlan(courseId) { $0.editDay(dayId) { $0.items.append(PlanItem(kind: item.kind, ref: item.ref)) } } }
    }

    private func addUnit() {
        let n = store.library.plan(for: courseId).units.count
        let unit = PlanUnit(title: "Unit \(n + 1)", sections: [PlanSection(days: [PlanDay()])])
        store.update { $0.updatePlan(courseId) { $0.units.append(unit) } }
        startRename(.unit(unit.id), current: unit.title)
    }

    private func addDay(_ unit: UUID, section: UUID?) {
        var added: UUID?
        store.update { $0.updatePlan(courseId) { added = $0.addDay(unit: unit, section: section) } }
        if let added { editingDay = added }
    }

    private func moveUnit(_ id: UUID, by delta: Int) {
        store.update { $0.updatePlan(courseId) { p in
            guard let i = p.units.firstIndex(where: { $0.id == id }), p.units.indices.contains(i + delta) else { return }
            p.units.swapAt(i, i + delta)
        } }
    }

    private var renameTitle: String {
        switch renaming {
        case .unit: "Unit name"
        case .section: "Section name"
        case .newSection: "New section"
        case nil: ""
        }
    }

    private func startRename(_ r: Renaming, current: String) {
        newName = current
        renaming = r
    }

    private func applyRename() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let r = renaming, !name.isEmpty else { renaming = nil; return }
        store.update { $0.updatePlan(courseId) { p in
            switch r {
            case .unit(let u):
                if let i = p.units.firstIndex(where: { $0.id == u }) { p.units[i].title = name }
            case .section(let u, let s):
                if let i = p.units.firstIndex(where: { $0.id == u }), let k = p.units[i].sections.firstIndex(where: { $0.id == s }) { p.units[i].sections[k].title = name }
            case .newSection(let u):
                if let i = p.units.firstIndex(where: { $0.id == u }) {
                    p.units[i].addSection(name)
                    // A brand-new section starts with a day to fill.
                    if let last = p.units[i].sections.indices.last, p.units[i].sections[last].days.isEmpty { p.units[i].sections[last].days = [PlanDay()] }
                }
            }
        } }
        renaming = nil
    }
}

/// Icons and words for the things on a day.
enum PlanItemStyle {
    static func icon(_ kind: PlanItem.Kind) -> String {
        switch kind {
        case .presentation: "rectangle.on.rectangle"
        case .quiz: "list.bullet.rectangle"
        case .test: "doc.text"
        }
    }

    static func noun(_ kind: PlanItem.Kind) -> String {
        switch kind {
        case .presentation: "Presentation"
        case .quiz: "Quiz"
        case .test: "Test"
        }
    }
}

// MARK: - A day

/// One day: its name, what's on it (in order), a note, and which classes have done what.
struct PlanDayEditor: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let courseId: UUID
    let dayId: UUID
    @State private var title = ""
    @State private var note = ""
    @State private var loaded = false

    var body: some View {
        let lib = store.library
        let plan = lib.plan(for: courseId)
        let ref = plan.day(dayId)
        NavigationStack {
            Form {
                if let ref {
                    Section {
                        TextField("Name", text: $title, prompt: Text("Day \(ref.number)"))
                        TextField("Note, like homework or what to bring", text: $note, axis: .vertical).lineLimit(2...6)
                    } footer: {
                        Text(plan.path(ref).dropLast().joined(separator: " › "))
                    }
                    Section {
                        ForEach(ref.value.items) { item in
                            HStack {
                                Label { Text(lib.name(of: item) ?? "Deleted") } icon: { Image(systemName: PlanItemStyle.icon(item.kind)) }
                                Spacer()
                                Text(PlanItemStyle.noun(item.kind)).font(.caption).foregroundStyle(Theme.textFaint)
                                #if os(macOS)
                                Button { edit { $0.items.removeAll { $0.id == item.id } } } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless).foregroundStyle(Theme.textFaint).help("Take it off this day")
                                #endif
                            }
                        }
                        .onMove { from, to in edit { $0.items.move(fromOffsets: from, toOffset: to) } }
                        .onDelete { at in edit { $0.items.remove(atOffsets: at) } }
                        addMenu(lib, day: ref.value)
                    } header: { Text("On this day") } footer: {
                        Text("In the order you'll teach them. Running a quiz with a class, or presenting a presentation to the end, ticks it off for that class.")
                    }
                    let classes = lib.classes(in: courseId)
                    if !classes.isEmpty && !ref.value.items.isEmpty {
                        Section("Classes") {
                            ForEach(classes) { cls in
                                let done = ref.value.items.filter { lib.isDone($0, classId: cls.id) }.count
                                let here = lib.today(of: cls.id)?.id == dayId
                                HStack {
                                    Text(cls.name)
                                    if here { Text("today").font(.caption.weight(.semibold)).foregroundStyle(Theme.accentText) }
                                    Spacer()
                                    Text(done == ref.value.items.count ? "Done" : "\(done) of \(ref.value.items.count) done")
                                        .foregroundStyle(done == ref.value.items.count ? Theme.right : Theme.textFaint)
                                    if !here {
                                        Button("Put here") { store.update { $0.setDay(dayId, classId: cls.id) } }
                                            .buttonStyle(.borderless).foregroundStyle(Theme.accentText)
                                    }
                                }
                            }
                        }
                    }
                    Section {
                        Button("Delete day", role: .destructive) {
                            store.update { $0.updatePlan(courseId) { $0.removeDay(dayId) } }
                            dismiss()
                        }
                    }
                } else {
                    Text("This day isn't in the plan any more.").foregroundStyle(Theme.textFaint)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(ref.map { plan.dayTitle($0) } ?? "Day")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { save(); dismiss() } } }
            .onAppear {
                guard !loaded, let ref else { return }
                loaded = true
                title = ref.value.title ?? ""
                note = ref.value.note ?? ""
            }
            .onDisappear { save() }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 520)
        #endif
    }

    private func addMenu(_ lib: Library, day: PlanDay) -> some View {
        let onDay = Set(day.items.map(\.ref))
        let planned = Set(lib.plan(for: courseId).allItems.map(\.ref))
        func entries(_ kind: PlanItem.Kind, _ list: [(UUID, String)]) -> some View {
            ForEach(list.filter { !onDay.contains($0.0) }, id: \.0) { id, name in
                Button(planned.contains(id) ? "\(name) (on another day too)" : name) {
                    edit { $0.items.append(PlanItem(kind: kind, ref: id)) }
                }
            }
        }
        return Menu {
            Section("Presentations") { entries(.presentation, lib.lessons(in: courseId).map { ($0.id, $0.name) }) }
            Section("Quizzes") { entries(.quiz, lib.questionSets(in: courseId).filter { !$0.isReview }.map { ($0.id, $0.name) }) }
            Section("Review sets") { entries(.quiz, lib.questionSets(in: courseId).filter(\.isReview).map { ($0.id, $0.name) }) }
            Section("Paper tests") { entries(.test, lib.tests(in: courseId).map { ($0.id, $0.displayName) }) }
        } label: {
            Label("Add a presentation, quiz or test", systemImage: "plus")
        }
    }

    private func edit(_ change: @escaping (inout PlanDay) -> Void) {
        store.update { $0.updatePlan(courseId) { $0.editDay(dayId, change) } }
    }

    private func save() {
        guard loaded else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let day = store.library.plan(for: courseId).day(dayId)?.value, day.title ?? "" != t || day.note ?? "" != n else { return }
        edit {
            $0.title = t.isEmpty ? nil : t
            $0.note = n.isEmpty ? nil : n
        }
    }
}
