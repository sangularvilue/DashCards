// Card numbers: each student keeps one card for all of their classes, and no
// two students in the same class ever share a card.
//
// Think of students as dots, joined when they share a class. One card per
// student is a colouring of that graph with 64 colours. A student needs a
// card that's free in every class they're in, so it's always possible when
// their classmates across all their classes number under 64. When it isn't
// (rare: very large overlapping classes), that student gets a different card
// in one class, and `cardNote` says so.

import Foundation

public struct CardChange: Equatable, Sendable {
    public var studentId: UUID
    public var name: String
    /// The cards they had before (one per class they were in).
    public var old: [Int]
    public var new: Int
}

extension Library {
    static var allCards: ClosedRange<Int> { 1...CodeFamily.standard.cardCount }

    /// Cards used in these classes by anyone other than `studentId`.
    func cardsTaken(in classIds: some Sequence<UUID>, except studentId: UUID?) -> Set<Int> {
        var taken = Set<Int>()
        for c in classIds {
            for e in roster(c) where e.studentId != studentId { taken.insert(e.card) }
        }
        return taken
    }

    /// The card a student uses: the one on most of their classes.
    public func card(ofStudent studentId: UUID) -> Int? {
        let cards = enrollments(of: studentId).map(\.card)
        return Dictionary(grouping: cards, by: { $0 }).max { a, b in (a.value.count, b.key) < (b.value.count, a.key) }?.key
    }

    /// True when the student has the same card in all their classes.
    public func hasOneCard(_ studentId: UUID) -> Bool { Set(enrollments(of: studentId).map(\.card)).count <= 1 }

    /// A card that's free in every one of these classes (ignoring this student), preferring `preferred`.
    func freeCard(inAll classIds: Set<UUID>, for studentId: UUID?, preferring preferred: Int? = nil) -> Int? {
        let taken = cardsTaken(in: classIds, except: studentId)
        if let p = preferred, !taken.contains(p) { return p }
        return Self.allCards.first { !taken.contains($0) }
    }

    /// Give a student one card everywhere: keep theirs if it's free in all their classes, else the lowest that is.
    /// Returns the change, or nil if nothing changed or no single card fits.
    @discardableResult
    mutating func settleCard(of studentId: UUID) -> CardChange? {
        let mine = enrollments(of: studentId)
        guard !mine.isEmpty else { return nil }
        let classes = Set(mine.map(\.classId))
        let current = card(ofStudent: studentId)
        guard let card = freeCard(inAll: classes, for: studentId, preferring: current) else { return nil }
        let old = mine.map(\.card)
        guard old.contains(where: { $0 != card }) else { return nil }
        for i in enrollments.indices where enrollments[i].studentId == studentId && !enrollments[i].archived { enrollments[i].card = card }
        return CardChange(studentId: studentId, name: student(studentId)?.name ?? mine[0].name, old: old, new: card)
    }

    /// Change a student's card in all their classes. Returns the classes where it's already taken (nothing changes then).
    @discardableResult
    public mutating func setCard(_ card: Int, forStudent studentId: UUID) -> [String] {
        let classes = Set(enrollments(of: studentId).map(\.classId))
        let clashes = classes.filter { c in roster(c).contains { $0.card == card && $0.studentId != studentId } }
        guard clashes.isEmpty else { return clashes.compactMap { classGroup($0).map(displayName) }.sorted() }
        for i in enrollments.indices where enrollments[i].studentId == studentId && !enrollments[i].archived { enrollments[i].card = card }
        return []
    }

    /// If a student couldn't get one card for every class, a sentence saying so.
    public func cardNote(for studentId: UUID) -> String? {
        let cards = Set(enrollments(of: studentId).map(\.card))
        guard cards.count > 1 else { return nil }
        return "Has different cards in different classes (\(cards.sorted().map(String.init).joined(separator: ", "))): their classes together use every card."
    }

    /// Make sure no two students share a card in any class, moving as few students as possible.
    /// Run after syncing or anything else that could bring two cards together.
    @discardableResult
    public mutating func fixCardClashes() -> [CardChange] {
        var changes = [CardChange]()
        for cls in classes {
            let byCard = Dictionary(grouping: roster(cls.id), by: \.card)
            for (_, same) in byCard where same.count > 1 {
                // The student in the fewest classes moves: their card is the cheapest to reprint.
                let movers = same.sorted { enrollments(of: $0.studentId).count < enrollments(of: $1.studentId).count }.dropLast()
                for e in movers {
                    let classes = Set(enrollments(of: e.studentId).map(\.classId))
                    let taken = cardsTaken(in: classes, except: e.studentId)
                    let old = enrollments(of: e.studentId).map(\.card)
                    if let card = Self.allCards.first(where: { !taken.contains($0) }) {
                        for i in enrollments.indices where enrollments[i].studentId == e.studentId && !enrollments[i].archived { enrollments[i].card = card }
                        changes.append(CardChange(studentId: e.studentId, name: student(e.studentId)?.name ?? e.name, old: old, new: card))
                    } else if let card = nextFreeCard(in: cls.id), let i = enrollments.firstIndex(where: { $0.id == e.id }) {
                        // No single card fits all their classes: a different card just here.
                        enrollments[i].card = card
                        changes.append(CardChange(studentId: e.studentId, name: e.name, old: old, new: card))
                    }
                }
            }
        }
        return changes
    }

    /// Give every student one card for all their classes, keeping as many current cards as possible.
    /// Returns who changed (their cards need reprinting) and who couldn't get a single card.
    public mutating func unifyCards() -> (changes: [CardChange], couldNot: [String]) {
        let ids = Array(Set(enrollments.filter { !$0.archived }.map(\.studentId)))
        var classesOf = [UUID: Set<UUID>]()
        var membersOf = [UUID: Set<UUID>]()
        for e in enrollments where !e.archived {
            classesOf[e.studentId, default: []].insert(e.classId)
            membersOf[e.classId, default: []].insert(e.studentId)
        }
        func neighbours(_ s: UUID) -> Set<UUID> {
            var n = Set<UUID>()
            for c in classesOf[s] ?? [] { n.formUnion(membersOf[c] ?? []) }
            n.remove(s)
            return n
        }
        let neigh = Dictionary(uniqueKeysWithValues: ids.map { ($0, neighbours($0)) })
        var assigned = [UUID: Int]()
        // Pass 1: keep the cards of students who already have one card everywhere, busiest first.
        for s in ids.filter({ hasOneCard($0) }).sorted(by: { neigh[$0]!.count > neigh[$1]!.count }) {
            guard let c = card(ofStudent: s) else { continue }
            if !neigh[s]!.contains(where: { assigned[$0] == c }) { assigned[s] = c }
        }
        // Pass 2: everyone else, most constrained first; prefer their current card.
        var rest = ids.filter { assigned[$0] == nil }
        var couldNot = [String]()
        while !rest.isEmpty {
            rest.sort { a, b in
                let ua = Set(neigh[a]!.compactMap { assigned[$0] }).count, ub = Set(neigh[b]!.compactMap { assigned[$0] }).count
                return (ua, neigh[a]!.count) > (ub, neigh[b]!.count)
            }
            let s = rest.removeFirst()
            let used = Set(neigh[s]!.compactMap { assigned[$0] })
            if let pref = card(ofStudent: s), !used.contains(pref) { assigned[s] = pref; continue }
            if let c = Self.allCards.first(where: { !used.contains($0) }) { assigned[s] = c; continue }
            couldNot.append(student(s)?.name ?? "A student")
        }
        var changes = [CardChange]()
        for (s, card) in assigned {
            let old = enrollments(of: s).map(\.card)
            guard old.contains(where: { $0 != card }) else { continue }
            for i in enrollments.indices where enrollments[i].studentId == s && !enrollments[i].archived { enrollments[i].card = card }
            changes.append(CardChange(studentId: s, name: student(s)?.name ?? "", old: old, new: card))
        }
        // Anyone who couldn't be given one card keeps clash-free cards class by class.
        changes += fixCardClashes()
        return (changes.sorted { $0.name < $1.name }, couldNot.sorted())
    }
}
