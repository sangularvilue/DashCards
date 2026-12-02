import Foundation

/// A written answer's transcript with the teacher's corrections shown inline, like suggestions in a
/// shared document: each correction's original words struck through, then its replacement. The
/// teacher types straight into this text; `applying` turns each edit into corrections on the
/// ORIGINAL transcript (the transcript itself never changes), so the student's words are kept and
/// every change can be shown, listed and undone.
///
/// Offsets are UTF-16 (what NSRange and the text views use). "Display" offsets index the shown text
/// (transcript plus inserted replacements); "transcript" offsets index the transcript.
public struct SuggestedText: Sendable {
    /// One run of the shown text.
    public struct Segment: Hashable, Sendable {
        public enum Kind: Sendable { case plain, deleted, inserted }
        public var kind: Kind
        /// Where it is in the shown text.
        public var location: Int
        public var length: Int
        /// Plain and deleted runs: where they start in the transcript. Inserted runs: the transcript
        /// offset they sit at (the end of the words they replace).
        public var transcriptLocation: Int
        /// The correction a deleted or inserted run belongs to.
        public var note: UUID?
    }

    public let transcript: String
    /// The corrections shown, in order (valid, non-overlapping ones only).
    public let corrections: [AnswerNote]
    public let segments: [Segment]
    /// The transcript with each correction's original words then its replacement.
    public let text: String

    public init(transcript: String, notes: [AnswerNote]) {
        self.transcript = transcript
        let t = Array(transcript.utf16)
        var shown = [AnswerNote]()
        for n in Self.validCorrections(notes, length: t.count) { shown.append(n) }
        corrections = shown
        var segs = [Segment]()
        var out = [UInt16]()
        var cursor = 0
        func add(_ kind: Segment.Kind, _ units: ArraySlice<UInt16>, at tloc: Int, _ id: UUID?) {
            guard !units.isEmpty else { return }
            segs.append(Segment(kind: kind, location: out.count, length: units.count, transcriptLocation: tloc, note: id))
            out.append(contentsOf: units)
        }
        for c in shown {
            add(.plain, t[cursor..<c.location], at: cursor, nil)
            add(.deleted, t[c.location..<(c.location + c.length)], at: c.location, c.id)
            add(.inserted, Array(c.text.utf16)[...], at: c.location + c.length, c.id)
            cursor = c.location + c.length
        }
        add(.plain, t[cursor...], at: cursor, nil)
        segments = segs
        text = String(decoding: out, as: UTF16.self)
    }

    /// Corrections that fit the transcript, in order, skipping any that overlap an earlier one (and
    /// empty ones: no words and no replacement).
    public static func validCorrections(_ notes: [AnswerNote], length: Int) -> [AnswerNote] {
        var out = [AnswerNote]()
        let sorted = notes.filter { $0.kind == .correction && $0.location >= 0 && $0.length >= 0 && $0.location + $0.length <= length
            && ($0.length > 0 || !$0.text.isEmpty) }
            .sorted { ($0.location, $0.length) < ($1.location, $1.length) }
        for n in sorted {
            // Overlapping an earlier one, or a second insertion at the same place.
            if let last = out.last, n.location < last.location + last.length || (n.length == 0 && last.length == 0 && n.location == last.location) {
                continue
            }
            out.append(n)
        }
        return out
    }

    /// A transcript offset in the shown text. `end`: the offset ends a range (so it comes before
    /// an insertion sitting there); otherwise it starts one (after the struck words and replacement).
    public func toDisplay(_ t: Int, end: Bool) -> Int {
        var shift = 0
        for s in segments where s.kind == .inserted {
            if end ? s.transcriptLocation < t : s.transcriptLocation <= t { shift += s.length }
        }
        return t + shift
    }

    /// A shown offset in the transcript (inside a replacement: where it sits).
    public func toTranscript(_ d: Int) -> Int {
        for s in segments where d >= s.location && d < s.location + s.length {
            return s.kind == .inserted ? s.transcriptLocation : s.transcriptLocation + (d - s.location)
        }
        return (transcript as NSString).length
    }

    /// The segment holding a shown offset.
    public func segment(at d: Int) -> Segment? {
        segments.first { d >= $0.location && d < $0.location + $0.length }
    }

    // MARK: Editing

    /// What an edit of the shown text does.
    public struct Result: Equatable, Sendable {
        /// Every note: comments untouched, corrections rebuilt.
        public var notes: [AnswerNote]
        /// Where the caret goes in the new shown text.
        public var caret: Int
        /// The correction the edit made or changed (nil when it removed one, or changed nothing).
        public var touched: UUID?
        /// False when the edit changed nothing (backspace over words already struck).
        public var changed: Bool
    }

    /// The shown text after replacing `range` (shown offsets) with `replacement`, as notes on the
    /// original transcript:
    /// - typing adds the new words as a correction (an insertion has length 0), merged with a
    ///   correction it touches, so typing a word makes one note, not one per key;
    /// - deleting the student's words strikes them through (a correction with no replacement, or
    ///   part of the one beside it); deleting inserted words removes them; deleting struck words
    ///   does nothing;
    /// - a correction keeps its id when it's edited.
    /// `forward`: a forward delete, so the caret goes after struck words rather than before.
    public static func applying(range: NSRange, replacement: String, forward: Bool = false,
                                transcript: String, notes: [AnswerNote]) -> Result {
        var model = Model(transcript: transcript, notes: notes)
        return model.apply(range: range, replacement: replacement, forward: forward, all: notes)
    }

    /// The transcript as a row of characters, each kept or deleted, with inserted text in the
    /// gaps between them (gap g comes before character g; gap n is the end).
    private struct Model {
        struct Unit: Equatable { var u: UInt16; var id: Int }
        enum Element: Equatable { case orig(Int), ins(Int) }

        let t: [UInt16]
        var deleted: [Bool]
        var ins: [[Unit]]
        var nextId = 0
        let old: [AnswerNote]

        init(transcript: String, notes: [AnswerNote]) {
            t = Array(transcript.utf16)
            deleted = Array(repeating: false, count: t.count)
            ins = Array(repeating: [], count: t.count + 1)
            old = SuggestedText.validCorrections(notes, length: t.count)
            for c in old {
                for i in c.location..<(c.location + c.length) { deleted[i] = true }
                for u in c.text.utf16 { ins[c.location + c.length].append(Unit(u: u, id: nextId)); nextId += 1 }
            }
        }

        /// The shown text as elements, in order.
        var elements: [Element] {
            var out = [Element]()
            out.reserveCapacity(t.count + ins.reduce(0) { $0 + $1.count })
            for g in 0...t.count {
                for unit in ins[g] { out.append(.ins(unit.id)) }
                if g < t.count { out.append(.orig(g)) }
            }
            return out
        }

        mutating func apply(range: NSRange, replacement: String, forward: Bool, all: [AnswerNote]) -> Result {
            let before = elements
            let lo = max(0, min(range.location, before.count)), hi = max(lo, min(range.location + range.length, before.count))
            let cut = before[lo..<hi]
            var changed = false
            var removed = Set<Int>()
            for e in cut {
                switch e {
                case .orig(let g): if !deleted[g] { deleted[g] = true; changed = true }
                case .ins(let id): removed.insert(id); changed = true
                }
            }
            // Where new text goes: the gap of the element just after the cut, at its place in that gap.
            var gap = t.count, offset = ins[t.count].count
            if hi < before.count {
                switch before[hi] {
                case .orig(let g): gap = g; offset = ins[g].count
                case .ins(let id):
                    for g in 0...t.count {
                        if let k = ins[g].firstIndex(where: { $0.id == id }) { gap = g; offset = k; break }
                    }
                }
            }
            if !removed.isEmpty {
                let keptBefore = ins[gap].prefix(offset).filter { !removed.contains($0.id) }.count
                for g in ins.indices { ins[g].removeAll { removed.contains($0.id) } }
                offset = keptBefore
            }
            let caretId = -1
            let typed = Array(replacement.utf16)
            if !typed.isEmpty {
                var units = typed.map { u -> Unit in nextId += 1; return Unit(u: u, id: nextId) }
                units.append(Unit(u: 0, id: caretId))
                ins[gap].insert(contentsOf: units, at: offset)
                changed = true
            }
            normalize()

            // Where the caret goes.
            let after = elements
            var caret: Int
            if !typed.isEmpty {
                caret = after.firstIndex(of: .ins(caretId)) ?? after.count
                for g in ins.indices { ins[g].removeAll { $0.id == caretId } }
            } else {
                let kept = cut.filter { if case .ins(let id) = $0 { return !removed.contains(id) }; return true }
                if forward, let last = kept.last, let i = after.firstIndex(of: last) {
                    caret = i + 1
                } else if let first = kept.first, let i = after.firstIndex(of: first) {
                    caret = i
                } else if hi < before.count, let i = after.firstIndex(of: before[hi]) {
                    caret = i
                } else {
                    caret = after.count
                }
            }

            // The corrections: each run of struck characters with the text inserted after it.
            var corrections = [(loc: Int, len: Int, text: String)]()
            var g = 0
            while g <= t.count {
                if g < t.count, deleted[g] {
                    var h = g
                    while h < t.count, deleted[h] { h += 1 }
                    corrections.append((g, h - g, String(decoding: ins[h].map(\.u), as: UTF16.self)))
                    g = h + 1
                } else {
                    if !ins[g].isEmpty { corrections.append((g, 0, String(decoding: ins[g].map(\.u), as: UTF16.self))) }
                    g += 1
                }
            }
            // Keep each correction's id where it overlaps an old one.
            var used = Set<UUID>()
            var made = [AnswerNote]()
            for c in corrections {
                let end = c.loc + c.len
                let match = old.first { o in
                    guard !used.contains(o.id) else { return false }
                    let oEnd = o.location + o.length
                    return (o.location < end && c.loc < oEnd) || oEnd == end || o.location == c.loc
                        || (o.length == 0 && o.location >= c.loc && o.location <= end)
                        || (c.len == 0 && c.loc >= o.location && c.loc <= oEnd)
                }
                var n = AnswerNote(kind: .correction, location: c.loc, length: c.len, text: c.text)
                if let match { n.id = match.id; used.insert(match.id) }
                made.append(n)
            }
            // Comments are untouched; corrections that weren't valid (overlapping, out of range) go with the rebuild.
            let notes = all.filter { $0.kind != .correction } + made
            // The correction around the caret.
            let shown = SuggestedText(transcript: String(decoding: t, as: UTF16.self), notes: made)
            let here = shown.segment(at: caret)?.note, behind = caret > 0 ? shown.segment(at: caret - 1)?.note : nil
            let touched = changed ? (typed.isEmpty ? here ?? behind : behind ?? here) : nil
            return Result(notes: Self.sameOrder(notes, as: all), caret: caret, touched: touched, changed: changed)
        }

        /// Inserted text inside or before a struck run moves to the end of the run (where it's shown),
        /// keeping its order, so each run has one replacement.
        mutating func normalize() {
            var g = 0
            while g < t.count {
                guard deleted[g] else { g += 1; continue }
                var h = g
                while h < t.count, deleted[h] { h += 1 }
                var moved = [Unit]()
                for k in g..<h { moved += ins[k]; ins[k] = [] }
                ins[h] = moved + ins[h]
                g = h + 1
            }
        }

        /// Notes kept in their original order, new ones at the end (so saving doesn't reshuffle them).
        static func sameOrder(_ notes: [AnswerNote], as old: [AnswerNote]) -> [AnswerNote] {
            let rank = Dictionary(old.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
            return notes.enumerated().sorted { a, b in
                (rank[a.element.id] ?? Int.max, a.offset) < (rank[b.element.id] ?? Int.max, b.offset)
            }.map(\.element)
        }
    }
}

extension AnswerNote {
    /// How a correction reads in a list: "Replace “cant” with “can't”", "Delete “very”", "Add “not”".
    public func suggestionSummary(in transcript: String) -> String {
        let from = quote(in: transcript).trimmingCharacters(in: .whitespacesAndNewlines)
        let to = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if from.isEmpty && to.isEmpty { return length > 0 ? "Delete a space" : "Add a space" }
        if from.isEmpty { return "Add “\(to)”" }
        if to.isEmpty { return "Delete “\(from)”" }
        return "Replace “\(from)” with “\(to)”"
    }

    /// An insertion's place, for print: the last few words before it ("…it was"), or "At the start".
    public func insertionContext(in transcript: String, words: Int = 2) -> String {
        let u = Array(transcript.utf16)
        let end = max(0, min(location, u.count))
        let before = String(decoding: u[..<end], as: UTF16.self)
        let parts = before.split(whereSeparator: \.isWhitespace)
        guard !parts.isEmpty else { return "" }
        return parts.suffix(words).joined(separator: " ")
    }
}
