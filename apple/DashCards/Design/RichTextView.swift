import SwiftUI
import DashCardsCore

extension Text {
    /// Question and answer text: **bold** and *italic* show as bold and italic in whatever font the view sets.
    /// Built from styled pieces rather than an attributed string: themes set explicit weights, which
    /// would otherwise win over the emphasis.
    init(rich s: String) {
        guard RichText.mayHaveMarkup(s) else { self.init(verbatim: s); return }
        var out = Text(verbatim: "")
        for r in RichText.runs(s) {
            var piece = Text(verbatim: r.text)
            if r.bold { piece = piece.fontWeight(.heavy) }
            if r.italic { piece = piece.italic() }
            out = Text("\(out)\(piece)")
        }
        self = out
    }
}
