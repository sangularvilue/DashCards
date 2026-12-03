// Shuffling a question's answers safely: the one rule every "Shuffle answers" uses.
//
// "None of the above" has to stay last, and "Both A and B" only makes sense if A and B
// are still A and B. So:
//  - anchored answers ("None of the above", "Both", "Neither", "I don't know", …) keep
//    their place, and only the other answers move among the remaining places;
//  - if any answer refers to the others by letter or number ("A and B", "only C",
//    "answers 1 and 2"), the question keeps its order;
//  - true/false and other two-answer questions are never shuffled (the card is held
//    A up or C up, and swapping True and False only confuses).

import Foundation

public enum AnswerShuffle {
    /// What shuffling does to one question.
    public enum Plan: Equatable, Sendable {
        /// Two answers or fewer, or nothing would move: kept in order.
        case unchanged
        /// Every answer can move.
        case free
        /// These answers (indices) stay where they are; the rest move.
        case anchored([Int])
        /// An answer refers to the others by letter or number: kept in order.
        case refersToOthers
    }

    public static func plan(options: [String]) -> Plan {
        guard options.count > 2 else { return .unchanged }
        if options.contains(where: refersToOthers) { return .refersToOthers }
        let anchored = options.indices.filter { isAnchored(options[$0]) }
        if anchored.isEmpty { return .free }
        // Fewer than two answers left to move: nothing changes.
        return options.count - anchored.count < 2 ? .unchanged : .anchored(anchored)
    }

    /// The order to show the options in (indices into `options`), using `rng`.
    /// Deterministic for a given generator state: the same seed always gives the same order.
    public static func order<R: RandomNumberGenerator>(options: [String], using rng: inout R) -> [Int] {
        let identity = Array(options.indices)
        let fixed: Set<Int>
        switch plan(options: options) {
        case .unchanged, .refersToOthers: return identity
        case .free: fixed = []
        case .anchored(let a): fixed = Set(a)
        }
        let movable = identity.filter { !fixed.contains($0) }
        let moved = permuted(movable, using: &rng)
        var out = identity
        for (slot, value) in zip(movable, moved) { out[slot] = value }
        return out
    }

    /// The order from a fixed seed (SplitMix64), for orders that must be rebuilt later.
    public static func order(options: [String], seed: UInt64) -> [Int] {
        var g = SplitMix64(state: seed)
        return order(options: options, using: &g)
    }

    /// Fisher–Yates with our own index draw (the standard library's `shuffled(using:)` and
    /// `random(in:using:)` don't promise the same result across Swift versions).
    static func permuted<R: RandomNumberGenerator>(_ items: [Int], using rng: inout R) -> [Int] {
        var a = items
        guard a.count > 1 else { return a }
        for i in stride(from: a.count - 1, to: 0, by: -1) {
            let j = Int(rng.next().multipliedFullWidth(by: UInt64(i + 1)).high)
            if i != j { a.swapAt(i, j) }
        }
        return a
    }

    /// A small fixed-seed generator.
    public struct SplitMix64: RandomNumberGenerator, Sendable {
        public var state: UInt64
        public init(state: UInt64) { self.state = state }
        public mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: Notes for the editor

    /// A short note for a question when answers are shuffled, or nil if shuffling is plain.
    public static func note(options: [String]) -> String? {
        switch plan(options: options) {
        case .unchanged, .free: return nil
        case .refersToOthers: return "Answers won't be shuffled for this question: they refer to each other by letter."
        case .anchored(let a):
            let first = plainText(options[a[0]]).trimmingCharacters(in: .whitespacesAndNewlines)
            return "Some answers stay put when shuffled ('\(first)')"
        }
    }

    /// For a quiz's settings: how many of its questions shuffle with some answers kept in place,
    /// or not at all. nil when every question shuffles freely.
    public static func summary(questions: [[String]]) -> String? {
        var anchored = 0, kept = 0
        for o in questions {
            switch plan(options: o) {
            case .anchored: anchored += 1
            case .refersToOthers: kept += 1
            default: break
            }
        }
        var parts = [String]()
        if anchored > 0 {
            parts.append("\(anchored) question\(anchored == 1 ? " keeps" : "s keep") answers like “None of the above” in place")
        }
        if kept > 0 {
            parts.append("\(kept) question\(kept == 1 ? " isn't" : "s aren't") shuffled because \(kept == 1 ? "its" : "their") answers refer to each other by letter")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "; ") + "."
    }

    // MARK: The rules

    /// Lowercased, without markdown emphasis, quotes, apostrophes or other punctuation;
    /// words separated by single spaces.
    static func normalized(_ s: String) -> String {
        var out = ""
        var space = false
        for ch in plainText(s).lowercased() {
            if ch == "'" || ch == "’" || ch == "‘" { continue }  // "don't" → "dont"
            if ch.isLetter || ch.isNumber {
                if space && !out.isEmpty { out.append(" ") }
                space = false
                out.append(ch)
            } else {
                space = true
            }
        }
        return out
    }

    /// The option without markdown emphasis markers or surrounding quotes.
    static func plainText(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
        t = t.replacingOccurrences(of: "*", with: "")
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        let quotes: Set<Character> = ["\"", "'", "“", "”", "‘", "’", "«", "»", "`"]
        while let f = t.first, quotes.contains(f) { t.removeFirst() }
        while let l = t.last, quotes.contains(l) { t.removeLast() }
        // _italic_ as a whole option.
        if t.count > 2, t.hasPrefix("_"), t.hasSuffix("_") { t = String(t.dropFirst().dropLast()) }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func rx(_ p: String) -> NSRegularExpression {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: "^(?:" + p + ")$")
    }

    private static func matches(_ r: NSRegularExpression, _ s: String) -> Bool {
        r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    private static let quantifier = "all|none|any|neither|both|either|each|one|some|only one|exactly one|more than one|two|three|all three|all four"
    private static let verdict = "(?: (?:is|are|is|were|was) (?:correct|true|right|possible|valid|incorrect|false|wrong))?"

    private static let anchoredPatterns: [NSRegularExpression] = [
        // all of the above, none of these, both of the above, all the above, none of the choices,
        // neither of the answers above, all of the above are correct
        rx("(?:\(quantifier))(?: of)?(?: the| these| those)? (?:above|below|previous|preceding|foregoing|aforementioned)\(verdict)"),
        rx("(?:\(quantifier)) of (?:these|those|them|the choices|the answers|the options|the responses|the statements|the above choices|the above answers|the above options)(?: above| below| listed)?\(verdict)"),
        rx("(?:\(quantifier)) (?:these|the choices|the answers|the options)(?: above| below| listed)?\(verdict)"),
        // just the word
        rx("both|neither|none|all|either|neither one|either one|all three|all four|both of them|neither of them|none of them|all of them|none at all|no answer|no correct answer|nothing|other|something else|none apply|all apply|both apply|neither apply|both are correct|neither is correct|neither are correct|none are correct|none is correct|all are correct|both are true|neither is true|none are true|all are true"),
        // both X and Y / neither X nor Y (short)
        rx("both(?: [a-z0-9]+){1,4} and(?: [a-z0-9]+){1,4}"),
        rx("neither(?: [a-z0-9]+){1,4} nor(?: [a-z0-9]+){1,4}"),
        // I don't know
        rx("(?:i )?(?:dont|do not) know|(?:im |i am )?not sure|unsure|no idea|(?:i )?(?:cant|cannot|can not) (?:tell|say|decide)"),
        // not enough information
        rx("(?:there is |theres |there are )?(?:not enough|insufficient|too little|no) (?:information|info|data|evidence|facts)(?: (?:given|provided|to (?:tell|decide|determine|know|answer|say)))?"),
        rx("(?:it |this |that |the answer )?(?:cannot|can not|cant|could not|couldnt) be (?:determined|known|told|decided|found|calculated)(?: from (?:the|this) (?:information|data)(?: given| provided)?)?"),
        rx("(?:it is |its )?(?:impossible|not possible) to (?:tell|know|determine|say)"),
    ]

    /// An answer that should keep its place when the others are shuffled.
    public static func isAnchored(_ option: String) -> Bool {
        let s = normalized(option)
        guard !s.isEmpty else { return false }
        return anchoredPatterns.contains { matches($0, s) }
    }

    /// One reference to another answer: a letter a–e, "(1)", or "answer 2" / "choice b".
    private static let ref = "(?:[a-e]|#[a-e1-9]|(?:answers?|choices?|options?|letters?|responses?|numbers?) (?:[a-e]|[1-9]))"
    private static let join = "(?:| and| or| nor| plus| but not| as well as)(?: also| only| both)?"

    private static let referencePatterns: [NSRegularExpression] = [
        // Two or more references: "A and B", "A, B and C", "A or C", "(a) and (c)", "answers 1 and 2"
        rx("(?:(?:both|only|just|either|neither|all|all but|all except|everything but|not|none but) )?\(ref)(?:\(join) (?:answers? |choices? |options? )?(?:[a-e]|#[a-e1-9]|[1-9]))+(?: (?:only|both|together|are correct|are true|are right|is correct|is true))?"),
        // One reference with a word that makes it one: "only B", "not C", "all but A", "all except D", "same as A"
        rx("(?:only|just|not|all but|all except|everything but|everything except|same as|all except for|none but|answer|choice|option|letter) \(ref)(?: only)?"),
        rx("\(ref) only"),
        // "(b)" on its own
        rx("#[a-e1-9]"),
    ]

    /// An answer that refers to other answers by letter or number ("A and B", "only C", "answers 1 and 2").
    public static func refersToOthers(_ option: String) -> Bool {
        // "(a)", "(1)" → a marked reference, before punctuation goes away.
        var t = plainText(option)
        if let r = try? NSRegularExpression(pattern: "\\(\\s*([A-Ea-e1-9])\\s*\\)") {
            t = r.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: " ref$1 ")
        }
        var s = normalized(t)
        // normalized() drops "#", so references are marked with a word and turned back here.
        if let r = try? NSRegularExpression(pattern: "\\bref([a-e1-9])\\b") {
            s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "#$1")
        }
        guard !s.isEmpty else { return false }
        return referencePatterns.contains { matches($0, s) }
    }
}
