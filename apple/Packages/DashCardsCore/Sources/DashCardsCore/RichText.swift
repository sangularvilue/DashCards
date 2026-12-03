import Foundation

/// Light Markdown in prompts and answers: **bold**, *italic*, and ***both***. Underscores stay as
/// typed, because tests use them for blanks.
/// Teachers type the markers; everything that shows the text renders them, and anything that
/// needs plain text (search, exports, reading aloud) uses `plain`.
public enum RichText {
    public struct Run: Hashable, Sendable {
        public var text: String
        public var bold: Bool
        public var italic: Bool
        public init(_ text: String, bold: Bool = false, italic: Bool = false) {
            self.text = text
            self.bold = bold
            self.italic = italic
        }
    }

    /// Whether the text could hold any formatting. Text without these characters is shown as is.
    public static func mayHaveMarkup(_ s: String) -> Bool {
        s.contains("*")
    }

    /// The text split into styled runs. Unmatched markers stay as typed ("5 * 3" is just text).
    public static func runs(_ s: String) -> [Run] {
        guard mayHaveMarkup(s) else { return s.isEmpty ? [] : [Run(s)] }
        var out = [Run]()
        // Paragraph by paragraph, so line breaks survive exactly as typed.
        for (i, paragraph) in s.components(separatedBy: "\n").enumerated() {
            if i > 0 { append("\n", bold: false, italic: false, to: &out) }
            for r in parseLine(paragraph) { append(r.text, bold: r.bold, italic: r.italic, to: &out) }
        }
        return out
    }

    /// The text without its markers.
    public static func plain(_ s: String) -> String {
        guard mayHaveMarkup(s) else { return s }
        return runs(s).map(\.text).joined()
    }

    /// Writes runs back as Markdown that parses to the same runs (used after wrapping, one line at a time).
    public static func markdown(_ runs: [Run]) -> String {
        var out = ""
        for r in runs where !r.text.isEmpty {
            // Markers must hug the text, so any spaces at the ends sit outside them.
            let core = r.text.trimmingCharacters(in: .whitespaces)
            let lead = String(r.text.prefix { $0 == " " })
            let trail = core.isEmpty ? "" : String(r.text.reversed().prefix { $0 == " " })
            let escaped = escape(core)
            let mark = r.bold && r.italic ? "***" : r.bold ? "**" : r.italic ? "*" : ""
            if mark.isEmpty { out += escape(r.text) }
            else if core.isEmpty { out += r.text }
            else { out += lead + mark + escaped + mark + trail }
        }
        return out
    }

    /// A Foundation attributed string with bold/italic intents (SwiftUI's Text renders these in its own font).
    public static func attributed(_ s: String) -> AttributedString {
        var out = AttributedString()
        for r in runs(s) {
            var a = AttributedString(r.text)
            var intent: InlinePresentationIntent = []
            if r.bold { intent.insert(.stronglyEmphasized) }
            if r.italic { intent.insert(.emphasized) }
            if !intent.isEmpty { a.inlinePresentationIntent = intent }
            out += a
        }
        return out
    }

    /// Typographer's quotes for showing text: "dog" becomes “dog” and it's becomes it’s. Display
    /// faces like Space Grotesk draw the straight marks slanted, so they'd all look like closing quotes.
    public static func curlyQuotes(_ s: String) -> String {
        guard s.contains(where: { $0 == "\"" || $0 == "'" }) else { return s }
        var out = ""
        var prev: Character? = nil
        for ch in s {
            if ch == "\"" || ch == "'" {
                // Opening after the start, a space, an opening bracket, a dash or another opening quote.
                let opens = prev.map { $0.isWhitespace || "([{“‘—–-/*".contains($0) } ?? true
                if ch == "\"" { out.append(opens ? "“" : "”") } else { out.append(opens ? "‘" : "’") }
            } else {
                out.append(ch)
            }
            prev = out.last
        }
        return out
    }

    // MARK: Parsing

    private static func escape(_ s: String) -> String {
        guard mayHaveMarkup(s) else { return s }
        var out = ""
        for ch in s {
            if ch == "*" { out.append("\\") }
            out.append(ch)
        }
        return out
    }

    private static func append(_ text: String, bold: Bool, italic: Bool, to out: inout [Run]) {
        guard !text.isEmpty else { return }
        if let last = out.last, last.bold == bold, last.italic == italic {
            out[out.count - 1].text += text
        } else {
            out.append(Run(text, bold: bold, italic: italic))
        }
    }

    /// One delimiter run (`*`, `**`, `***`, `_`…) and whether it may open or close emphasis.
    private struct Delim {
        var char: Character
        var count: Int
        var canOpen: Bool
        var canClose: Bool
        var token: Int
    }

    private enum Token {
        case text(String)
        case delim(Character, Int)
    }

    /// A small CommonMark-style emphasis parser: flanking rules decide which markers open and
    /// close, and `\*` is a literal star.
    private static func parseLine(_ line: String) -> [Run] {
        let chars = Array(line)
        var tokens = [Token]()
        var delims = [Delim]()
        var text = ""
        var i = 0
        func flush() {
            if !text.isEmpty { tokens.append(.text(text)); text = "" }
        }
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count, chars[i + 1] == "*" {
                text.append(chars[i + 1])
                i += 2
                continue
            }
            if c == "*" {
                var j = i
                while j < chars.count, chars[j] == c { j += 1 }
                let before: Character? = i > 0 ? chars[i - 1] : nil
                let after: Character? = j < chars.count ? chars[j] : nil
                let beforeSpace = before.map { $0.isWhitespace } ?? true
                let afterSpace = after.map { $0.isWhitespace } ?? true
                let beforePunct = before.map { $0.isPunctuation || $0.isSymbol } ?? false
                let afterPunct = after.map { $0.isPunctuation || $0.isSymbol } ?? false
                let left = !afterSpace && (!afterPunct || beforeSpace || beforePunct)
                let right = !beforeSpace && (!beforePunct || afterSpace || afterPunct)
                let canOpen = left, canClose = right
                flush()
                tokens.append(.delim(c, j - i))
                delims.append(Delim(char: c, count: j - i, canOpen: canOpen, canClose: canClose, token: tokens.count - 1))
                i = j
                continue
            }
            text.append(c)
            i += 1
        }
        flush()

        // Match closers to openers (the "process emphasis" step, simplified): each match wraps
        // the tokens between them in bold (2), italic (1) or both (3).
        var styles = [(bold: Int, italic: Int)](repeating: (0, 0), count: tokens.count)
        var remaining = delims.map(\.count)
        var stack = [Int]() // indices into delims
        for (d, delim) in delims.enumerated() {
            if delim.canClose {
                var k = stack.count - 1
                while k >= 0 && remaining[d] > 0 {
                    let o = stack[k]
                    let opener = delims[o]
                    // The "multiple of three" rule keeps ***a** b* and friends sensible.
                    let oddMatch = (opener.canClose || delim.canOpen) && (remaining[o] + remaining[d]) % 3 == 0
                        && !(remaining[o] % 3 == 0 && remaining[d] % 3 == 0)
                    if opener.char == delim.char && remaining[o] > 0 && !oddMatch {
                        let use = remaining[o] >= 2 && remaining[d] >= 2 ? (remaining[o] >= 3 && remaining[d] >= 3 ? 3 : 2) : 1
                        for t in (opener.token + 1)..<delim.token {
                            if use >= 2 { styles[t].bold += 1 }
                            if use != 2 { styles[t].italic += 1 }
                        }
                        remaining[o] -= use
                        remaining[d] -= use
                        // Openers between this pair can no longer match anything after it.
                        stack.removeSubrange((k + 1)...)
                        if remaining[o] == 0 { stack.remove(at: k) }
                        k = stack.count - 1
                        continue
                    }
                    k -= 1
                }
            }
            if delim.canOpen && remaining[d] > 0 { stack.append(d) }
        }

        // Markers that matched disappear; leftovers stay as literal characters, styled like their
        // surroundings. A partly used run keeps its unused characters on its outer side.
        var out = [Run]()
        for (t, token) in tokens.enumerated() {
            let st = styles[t]
            switch token {
            case .text(let s):
                append(s, bold: st.bold > 0, italic: st.italic > 0, to: &out)
            case .delim(let c, _):
                guard let d = delims.firstIndex(where: { $0.token == t }), remaining[d] > 0 else { continue }
                append(String(repeating: String(c), count: remaining[d]), bold: st.bold > 0, italic: st.italic > 0, to: &out)
            }
        }
        return out
    }
}
