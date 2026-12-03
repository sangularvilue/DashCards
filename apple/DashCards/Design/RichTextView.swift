import SwiftUI
import DashCardsCore

extension Text {
    /// Question and answer text: **bold** and *italic* show as bold and italic in whatever font the view sets.
    /// Built from styled pieces rather than an attributed string: views set explicit weights, which
    /// would otherwise win over the emphasis.
    ///
    /// `weight` is the text's own weight. Bold words go well past it; when it's already heavy
    /// (a bold heading), the plain words drop to regular so the bold ones still stand out.
    init(rich raw: String, weight: Font.Weight? = nil) {
        let s = RichText.curlyQuotes(raw)
        guard RichText.mayHaveMarkup(s) else {
            self = weight.map { Text(verbatim: s).fontWeight($0) } ?? Text(verbatim: s)
            return
        }
        let runs = RichText.runs(s)
        let hasBold = runs.contains { $0.bold }
        let heavy = weight.map { RichWeights.rank($0) >= RichWeights.rank(.semibold) } ?? false
        let plain: Font.Weight? = hasBold && heavy ? .regular : weight
        let bold: Font.Weight = heavy ? .black : weight == .medium ? .heavy : .bold
        var out = Text(verbatim: "")
        for r in runs {
            // Italic goes on first: a weight set after it drops the slant.
            var piece = Text(verbatim: r.text)
            if r.italic { piece = piece.italic() }
            if r.bold { piece = piece.fontWeight(bold) } else if let plain { piece = piece.fontWeight(plain) }
            out = Text("\(out)\(piece)")
        }
        self = out
    }
}

enum RichWeights {
    static let all: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
    static func rank(_ w: Font.Weight) -> Int { all.firstIndex(of: w) ?? 3 }
}
