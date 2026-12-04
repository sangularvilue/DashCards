// A course's plan: units, optionally split into sections (5.1, 5.4, 5.15), each made of
// days, and each day a list of what's taught that day: presentations, quizzes and tests (the
// course's own, by id, so editing a quiz changes it everywhere it's planned), with a note.
//
// Days are a sequence (Day 1, Day 2…), not dates: assemblies and snow days just push things
// along. Every class keeps its own place in the plan (`ClassGroup.progress`), because periods
// of one course drift apart. Running a planned quiz or finishing a planned presentation with a
// class ticks it off for that class; when a day's things are all done, the class's Today moves on.

import Foundation

/// A thing taught on a day: one of the course's quizzes, tests or presentations.
public struct PlanItem: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case presentation, quiz, test }
    public var id = UUID()
    public var kind: Kind
    /// The quiz's (`QuestionSet.id`), test's or presentation's (`Lesson.id`) id.
    public var ref: UUID

    public init(id: UUID = UUID(), kind: Kind, ref: UUID) {
        self.id = id
        self.kind = kind
        self.ref = ref
    }
}

public struct PlanDay: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    /// nil: "Day n", numbered within its unit.
    public var title: String?
    /// Anything else about the day ("Homework: read pp. 40–45").
    public var note: String?
    public var items: [PlanItem] = []

    public init(id: UUID = UUID(), title: String? = nil, note: String? = nil, items: [PlanItem] = []) {
        self.id = id
        self.title = title
        self.note = note
        self.items = items
    }
}

/// A section of a unit ("4.2 Rules of division"). A unit that isn't split into sections has
/// one section without a title holding its days.
public struct PlanSection: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    /// nil: the unit isn't split into sections.
    public var title: String?
    public var days: [PlanDay] = []

    public init(id: UUID = UUID(), title: String? = nil, days: [PlanDay] = []) {
        self.id = id
        self.title = title
        self.days = days
    }
}

public struct PlanUnit: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var title: String
    public var sections: [PlanSection] = [PlanSection()]

    public init(id: UUID = UUID(), title: String, sections: [PlanSection] = [PlanSection()]) {
        self.id = id
        self.title = title
        self.sections = sections
    }

    /// Split into titled sections (rather than days straight under the unit).
    public var hasSections: Bool { sections.contains { $0.title != nil } }
    public var days: [PlanDay] { sections.flatMap(\.days) }

    /// Days straight under the unit become the first section's; later sections are added after it.
    public mutating func addSection(_ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = sections.firstIndex(where: { $0.title == nil }) {
            sections[i].title = t
        } else {
            sections.append(PlanSection(title: t))
        }
    }

    /// Removes a section. Its days stay in the unit: they join the section before it (or after
    /// it, if it was first), or, without any sections left, sit straight under the unit.
    public mutating func removeSection(_ id: UUID) {
        guard let i = sections.firstIndex(where: { $0.id == id }) else { return }
        let gone = sections.remove(at: i)
        if sections.isEmpty {
            sections = [PlanSection(days: gone.days)]
        } else {
            let to = i > 0 ? i - 1 : 0
            sections[to].days = i > 0 ? sections[to].days + gone.days : gone.days + sections[to].days
        }
    }
}

/// The plan of one course.
public struct CoursePlan: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var courseId: UUID
    public var units: [PlanUnit] = []

    public init(id: UUID = UUID(), courseId: UUID, units: [PlanUnit] = []) {
        self.id = id
        self.courseId = courseId
        self.units = units
    }

    /// Where a day is in the plan.
    public struct DayRef: Hashable, Sendable, Identifiable {
        public var unit: Int
        public var section: Int
        public var day: Int
        /// Its number in its unit (1-based, counting on through the unit's sections).
        public var number: Int
        public var value: PlanDay
        public var id: UUID { value.id }
    }

    /// Every day, in teaching order.
    public var days: [DayRef] {
        var out = [DayRef]()
        for (u, unit) in units.enumerated() {
            var n = 0
            for (s, section) in unit.sections.enumerated() {
                for (d, day) in section.days.enumerated() {
                    n += 1
                    out.append(DayRef(unit: u, section: s, day: d, number: n, value: day))
                }
            }
        }
        return out
    }

    public func day(_ id: UUID) -> DayRef? { days.first { $0.id == id } }

    public var isEmpty: Bool { units.isEmpty }

    /// "Day 3", or the day's own title.
    public func dayTitle(_ d: DayRef) -> String {
        let t = d.value.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? "Day \(d.number)" : t
    }

    /// "Unit 4 › 4.2 › Day 3" (the section only when the unit has them).
    public func path(_ d: DayRef) -> [String] {
        let unit = units[d.unit]
        var parts = [unit.title]
        if let s = unit.sections[d.section].title, !s.isEmpty { parts.append(s) }
        parts.append(dayTitle(d))
        return parts
    }

    /// Every item on every day.
    public var allItems: [PlanItem] { units.flatMap { $0.sections.flatMap { $0.days.flatMap(\.items) } } }

    /// Changes one day in place.
    public mutating func editDay(_ id: UUID, _ change: (inout PlanDay) -> Void) {
        for u in units.indices {
            for s in units[u].sections.indices {
                if let d = units[u].sections[s].days.firstIndex(where: { $0.id == id }) {
                    change(&units[u].sections[s].days[d])
                    return
                }
            }
        }
    }

    public mutating func removeDay(_ id: UUID) {
        for u in units.indices { for s in units[u].sections.indices { units[u].sections[s].days.removeAll { $0.id == id } } }
    }

    /// Adds an empty day at the end of a section, or of the unit's last section. Returns its id.
    @discardableResult
    public mutating func addDay(unit unitId: UUID, section sectionId: UUID? = nil) -> UUID? {
        guard let u = units.firstIndex(where: { $0.id == unitId }) else { return nil }
        let s = sectionId.flatMap { id in units[u].sections.firstIndex { $0.id == id } } ?? units[u].sections.count - 1
        guard units[u].sections.indices.contains(s) else { return nil }
        let day = PlanDay()
        units[u].sections[s].days.append(day)
        return day.id
    }

    /// Moves a day to sit just before another day (anywhere in the plan), or to the end of a section.
    public mutating func moveDay(_ id: UUID, before target: UUID?, inSection sectionId: UUID? = nil) {
        guard id != target, let from = day(id) else { return }
        let moving = from.value
        removeDay(id)
        for u in units.indices {
            for s in units[u].sections.indices {
                if let target, let d = units[u].sections[s].days.firstIndex(where: { $0.id == target }) {
                    units[u].sections[s].days.insert(moving, at: d)
                    return
                }
                if target == nil, units[u].sections[s].id == sectionId {
                    units[u].sections[s].days.append(moving)
                    return
                }
            }
        }
        // Nowhere to go: put it back.
        units[from.unit].sections[from.section].days.insert(moving, at: min(from.day, units[from.unit].sections[from.section].days.count))
    }

    /// Drops items whose quiz, test or presentation no longer exists.
    mutating func prune(keeping exists: (PlanItem) -> Bool) {
        for u in units.indices {
            for s in units[u].sections.indices {
                for d in units[u].sections[s].days.indices { units[u].sections[s].days[d].items.removeAll { !exists($0) } }
            }
        }
    }
}

/// Where one class is in its course's plan.
public struct PlanProgress: Codable, Hashable, Sendable {
    /// The day the class is on. nil: the first day with something not yet done.
    public var dayId: UUID?
    /// Planned items the class has done (by `PlanItem.id`), and when.
    public var done: [UUID: Date] = [:]

    public init(dayId: UUID? = nil, done: [UUID: Date] = [:]) {
        self.dayId = dayId
        self.done = done
    }
}

// MARK: Library

extension Library {
    public var plans: [CoursePlan] {
        get { planList ?? [] }
        set { planList = newValue.isEmpty ? nil : newValue }
    }

    /// The course's plan (an empty one if it has none yet).
    public func plan(for courseId: UUID) -> CoursePlan {
        plans.first { $0.courseId == courseId } ?? CoursePlan(courseId: courseId)
    }

    public func hasPlan(_ courseId: UUID) -> Bool { !(plans.first { $0.courseId == courseId }?.isEmpty ?? true) }

    /// Changes a course's plan, making it if needed. Items whose quiz, test or presentation is
    /// gone are dropped; an emptied plan is removed.
    public mutating func updatePlan(_ courseId: UUID, _ change: (inout CoursePlan) -> Void) {
        var p = plan(for: courseId)
        change(&p)
        let lib = self
        p.prune { lib.exists($0, in: courseId) }
        plans.removeAll { $0.courseId == courseId }
        if !p.isEmpty { plans.append(p) }
    }

    /// The quiz, test or presentation an item names is in the course.
    public func exists(_ item: PlanItem, in courseId: UUID) -> Bool {
        switch item.kind {
        case .quiz: questionSets.contains { $0.id == item.ref && $0.courseId == courseId }
        case .test: tests.contains { $0.id == item.ref && $0.courseId == courseId }
        case .presentation: lessons.contains { $0.id == item.ref && $0.courseId == courseId }
        }
    }

    /// What an item is called in the course, or nil if it's gone.
    public func name(of item: PlanItem) -> String? {
        switch item.kind {
        case .quiz: questionSets.first { $0.id == item.ref }?.name
        case .test: test(item.ref).map { $0.name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled test" : $0.name }
        case .presentation: lesson(item.ref)?.name
        }
    }

    /// The course's quizzes, tests and presentations that aren't on any day yet.
    public func unplanned(in courseId: UUID) -> [PlanItem] {
        let planned = Set(plan(for: courseId).allItems.map(\.ref))
        return lessons(in: courseId).filter { !planned.contains($0.id) }.map { PlanItem(kind: .presentation, ref: $0.id) }
            + questionSets(in: courseId).filter { !planned.contains($0.id) }.map { PlanItem(kind: .quiz, ref: $0.id) }
            + tests(in: courseId).filter { !planned.contains($0.id) }.map { PlanItem(kind: .test, ref: $0.id) }
    }

    // MARK: A class's place

    public func progress(of classId: UUID) -> PlanProgress { classGroup(classId)?.progress ?? PlanProgress() }

    public func isDone(_ item: PlanItem, classId: UUID) -> Bool { progress(of: classId).done[item.id] != nil }

    /// A day whose items this class has all done (a day with nothing planned counts as done once it's been passed).
    public func isDone(_ day: PlanDay, classId: UUID) -> Bool {
        let done = progress(of: classId).done
        return !day.items.isEmpty && day.items.allSatisfy { done[$0.id] != nil }
    }

    /// The day the class is on: the one the teacher moved it to, or else the first day with
    /// something it hasn't done. nil: no plan, or every day done.
    public func today(of classId: UUID) -> CoursePlan.DayRef? {
        guard let cls = classGroup(classId) else { return nil }
        let p = plan(for: cls.courseId)
        if let id = cls.progress?.dayId, let d = p.day(id) { return d }
        return p.days.first { !isDone($0.value, classId: classId) }
    }

    /// The day after the class's current one.
    public func nextDay(of classId: UUID) -> CoursePlan.DayRef? {
        guard let cls = classGroup(classId), let now = today(of: classId) else { return nil }
        let days = plan(for: cls.courseId).days
        guard let i = days.firstIndex(where: { $0.id == now.id }), i + 1 < days.count else { return nil }
        return days[i + 1]
    }

    public func previousDay(of classId: UUID) -> CoursePlan.DayRef? {
        guard let cls = classGroup(classId), let now = today(of: classId) else { return nil }
        let days = plan(for: cls.courseId).days
        guard let i = days.firstIndex(where: { $0.id == now.id }), i > 0 else { return nil }
        return days[i - 1]
    }

    /// Puts the class on a day (nil: back to "the first day with something not done").
    public mutating func setDay(_ dayId: UUID?, classId: UUID) {
        editProgress(classId) { $0.dayId = dayId }
    }

    /// Moves the class on to the next day. Returns false at the end of the plan.
    @discardableResult
    public mutating func advance(classId: UUID) -> Bool {
        guard let next = nextDay(of: classId) else { return false }
        setDay(next.id, classId: classId)
        return true
    }

    /// Ticks an item off (or back on) for a class.
    public mutating func setDone(_ itemId: UUID, _ done: Bool, classId: UUID, at date: Date = Date()) {
        editProgress(classId) { $0.done[itemId] = done ? date : nil }
    }

    /// After a session: ticks off whatever it covered on the class's current day (a quiz run
    /// with answers, a presentation presented to the end). Returns whether anything changed.
    @discardableResult
    public mutating func recordPlanProgress(_ s: Session) -> Bool {
        guard let day = today(of: s.classId) else { return false }
        let covered = day.value.items.filter { item in
            guard !isDone(item, classId: s.classId) else { return false }
            switch item.kind {
            case .quiz: return s.lessonId == nil && s.setId == item.ref && !s.asked.isEmpty
            case .presentation: return s.lessonId == item.ref && s.lessonFinished == true
            case .test: return false
            }
        }
        guard !covered.isEmpty else { return false }
        let when = s.endedAt ?? s.startedAt
        editProgress(s.classId) { p in for item in covered { p.done[item.id] = when } }
        return true
    }

    private mutating func editProgress(_ classId: UUID, _ change: (inout PlanProgress) -> Void) {
        guard let i = classes.firstIndex(where: { $0.id == classId }) else { return }
        var p = classes[i].progress ?? PlanProgress()
        change(&p)
        classes[i].progress = p.dayId == nil && p.done.isEmpty ? nil : p
    }
}
