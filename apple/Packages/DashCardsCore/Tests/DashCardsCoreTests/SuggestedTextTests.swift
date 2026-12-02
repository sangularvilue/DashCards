import XCTest
@testable import DashCardsCore

/// Typing into a written answer's text in Suggest mode: each edit becomes corrections on the
/// original transcript.
final class SuggestedTextTests: XCTestCase {
    let text = "The war was very cant avoided by the treaties."

    private func r(_ s: String, in t: String? = nil) -> NSRange { ((t ?? text) as NSString).range(of: s) }

    /// Types `s` one key at a time at `caret` (shown offset), like a teacher would.
    private func type(_ s: String, at caret: Int, notes: [AnswerNote]) -> (notes: [AnswerNote], caret: Int) {
        var notes = notes, caret = caret
        for ch in s {
            let out = SuggestedText.applying(range: NSRange(location: caret, length: 0), replacement: String(ch), transcript: text, notes: notes)
            notes = out.notes
            caret = out.caret
        }
        return (notes, caret)
    }

    private func corrections(_ notes: [AnswerNote]) -> [AnswerNote] { notes.filter { $0.kind == .correction }.sorted { $0.location < $1.location } }

    func testTypingAWordIsOneInsertion() {
        // Before "avoided": type "not " a key at a time.
        let at = r("avoided").location
        let (notes, caret) = type("not ", at: at, notes: [])
        let c = corrections(notes)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].location, at)
        XCTAssertEqual(c[0].length, 0)
        XCTAssertEqual(c[0].text, "not ")
        XCTAssertEqual(caret, at + 4, "the caret follows the typed text")
        XCTAssertEqual(SuggestedText(transcript: text, notes: notes).text, "The war was very cant not avoided by the treaties.")
        XCTAssertEqual(c[0].suggestionSummary(in: text), "Add “not”")
    }

    func testReplacingASelection() {
        let sel = r("cant")
        let first = SuggestedText.applying(range: sel, replacement: "c", transcript: text, notes: [])
        XCTAssertEqual(first.notes.count, 1)
        // The struck word is still shown, then "c"; the caret is after the "c".
        XCTAssertEqual(SuggestedText(transcript: text, notes: first.notes).text, "The war was very cantc avoided by the treaties.")
        XCTAssertEqual(first.caret, sel.location + 5)
        var notes = first.notes, caret = first.caret
        for ch in "an't" {
            let out = SuggestedText.applying(range: NSRange(location: caret, length: 0), replacement: String(ch), transcript: text, notes: notes)
            notes = out.notes; caret = out.caret
            XCTAssertEqual(out.touched, first.notes[0].id, "the same note grows")
        }
        let c = corrections(notes)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].id, first.notes[0].id)
        XCTAssertEqual(NSRange(location: c[0].location, length: c[0].length), sel)
        XCTAssertEqual(c[0].text, "can't")
        XCTAssertEqual(c[0].suggestionSummary(in: text), "Replace “cant” with “can't”")
    }

    func testBackspaceStrikesWordsOneAtATime() {
        // Backspace from after "very " four... five times: one deletion, the caret moving left.
        let end = r("very ").location + 5
        var notes = [AnswerNote](), caret = end
        for _ in 0..<5 {
            let out = SuggestedText.applying(range: NSRange(location: caret - 1, length: 1), replacement: "", transcript: text, notes: notes)
            notes = out.notes; caret = out.caret
        }
        let c = corrections(notes)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].quote(in: text), "very ")
        XCTAssertEqual(c[0].text, "")
        XCTAssertEqual(caret, r("very").location)
        XCTAssertEqual(c[0].suggestionSummary(in: text), "Delete “very”")
        // The text still shows them (struck), so it's as long as before.
        XCTAssertEqual(SuggestedText(transcript: text, notes: notes).text, text)
    }

    func testBackspaceOverStruckWordsChangesNothing() {
        let del = AnswerNote(kind: .correction, location: r("very").location, length: 4, text: "")
        let out = SuggestedText.applying(range: NSRange(location: r("very").location + 3, length: 1), replacement: "", transcript: text, notes: [del])
        XCTAssertFalse(out.changed)
        XCTAssertEqual(out.notes, [del])
        XCTAssertEqual(out.caret, r("very").location + 3, "the caret just moves left")
    }

    func testForwardDeleteMovesPastStruckWords() {
        let at = r("very").location
        let out = SuggestedText.applying(range: NSRange(location: at, length: 1), replacement: "", forward: true, transcript: text, notes: [])
        XCTAssertEqual(out.caret, at + 1)
        let again = SuggestedText.applying(range: NSRange(location: out.caret, length: 1), replacement: "", forward: true, transcript: text, notes: out.notes)
        XCTAssertEqual(corrections(again.notes).count, 1, "next to each other: one note")
        XCTAssertEqual(corrections(again.notes)[0].length, 2)
    }

    func testEditingInsideASuggestion() {
        // "cant" → "can't", shown as "cantcan't". Fix the replacement to "cannot" by editing in it.
        let sel = r("cant")
        let note = AnswerNote(kind: .correction, location: sel.location, length: 4, text: "can't")
        let shown = SuggestedText(transcript: text, notes: [note])
        let insStart = sel.location + 4
        XCTAssertEqual(shown.segment(at: insStart)?.kind, .inserted)
        // Select "'t" in the replacement and type "not".
        let out = SuggestedText.applying(range: NSRange(location: insStart + 3, length: 2), replacement: "not", transcript: text, notes: [note])
        let c = corrections(out.notes)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].id, note.id, "the same note, updated")
        XCTAssertEqual(c[0].text, "cannot")
        XCTAssertEqual(c[0].length, 4)
        XCTAssertEqual(out.caret, insStart + 6)
        // Delete every letter of the replacement: it's a deletion now, same note.
        let cleared = SuggestedText.applying(range: NSRange(location: insStart, length: 6), replacement: "", transcript: text, notes: out.notes)
        XCTAssertEqual(corrections(cleared.notes).map(\.text), [""])
        XCTAssertEqual(corrections(cleared.notes).map(\.id), [note.id])
    }

    func testRemovingAnInsertionEntirelyRemovesTheNote() {
        let at = r("avoided").location
        let (notes, caret) = type("not ", at: at, notes: [])
        let out = SuggestedText.applying(range: NSRange(location: caret - 4, length: 4), replacement: "", transcript: text, notes: notes)
        XCTAssertTrue(corrections(out.notes).isEmpty)
        XCTAssertEqual(out.caret, at)
        XCTAssertNil(out.touched)
    }

    func testTypingBeforeStruckWordsJoinsTheirReplacement() {
        let del = AnswerNote(kind: .correction, location: r("very").location, length: 5, text: "")
        // Caret just before the struck "very ": what's typed is shown after it, as its replacement.
        let out = SuggestedText.applying(range: NSRange(location: r("very").location, length: 0), replacement: "so", transcript: text, notes: [del])
        let c = corrections(out.notes)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].id, del.id)
        XCTAssertEqual(c[0].text, "so")
        XCTAssertEqual(out.caret, r("very").location + 5 + 2)
    }

    func testCommentsAreKeptAndOffsetsMap() {
        let comment = AnswerNote(kind: .comment, location: r("treaties").location, length: 8, text: "Which ones?")
        let at = r("avoided").location
        let (notes, _) = type("not ", at: at, notes: [comment])
        XCTAssertEqual(notes.first, comment, "comments stay first, untouched")
        let shown = SuggestedText(transcript: text, notes: notes)
        let a = shown.toDisplay(comment.location, end: false), b = shown.toDisplay(comment.location + comment.length, end: true)
        XCTAssertEqual((shown.text as NSString).substring(with: NSRange(location: a, length: b - a)), "treaties")
        XCTAssertEqual(shown.toTranscript(a), comment.location)
        XCTAssertEqual(shown.toTranscript(at + 2), at, "inside an insertion: where it sits")
    }

    func testSelectionAcrossPlainAndInsertedText() {
        // "very cant" selected across a suggestion: struck, the old replacement dropped, the new text after.
        let note = AnswerNote(kind: .correction, location: r("cant").location, length: 4, text: "can't")
        let shown = SuggestedText(transcript: text, notes: [note])
        let start = r("very").location, end = r("cant").location + 4 + 5
        XCTAssertEqual((shown.text as NSString).substring(with: NSRange(location: start, length: end - start)), "very cantcan't")
        let out = SuggestedText.applying(range: NSRange(location: start, length: end - start), replacement: "could", transcript: text, notes: [note])
        let c = corrections(out.notes)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].quote(in: text), "very cant")
        XCTAssertEqual(c[0].text, "could")
        XCTAssertEqual(c[0].id, note.id)
    }

    func testInsertionContextForPrint() {
        let n = AnswerNote(kind: .correction, location: r("avoided").location, length: 0, text: "not")
        XCTAssertEqual(n.insertionContext(in: text), "very cant")
        XCTAssertEqual(AnswerNote(kind: .correction, location: 0, length: 0, text: "So").insertionContext(in: text), "")
    }

    func testFixingTheTextKeepsInsertions() {
        // Fix text changes the transcript; an insertion (no words) moves with its place instead of vanishing.
        let insert = AnswerNote(kind: .correction, location: r("avoided").location, length: 0, text: "not ")
        let fixed = "The war was so very cant avoided by the treaties."
        let out = AnswerNote.adjusted([insert], from: text, to: fixed)
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].location, (fixed as NSString).range(of: "avoided").location)
    }
}
