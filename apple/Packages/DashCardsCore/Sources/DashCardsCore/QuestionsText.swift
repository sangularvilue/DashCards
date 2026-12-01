// Plain-text format for pasting questions in (and copying them out). Same
// format as the web app (src/questions-text.ts):
//
//   What is the capital of France?
//   Berlin
//   *Paris
//   Madrid
//   tags: geography, europe
//
// Questions are separated by a blank line. A leading * marks the right answer
// (leave it out for opinion questions). 2 to 4 answers per question.

import Foundation

public enum QuestionsText {
    public static func parse(_ text: String) -> (questions: [Question], problems: [String]) {
        let blocks = text.replacingOccurrences(of: "\r", with: "")
            .components(separatedBy: "\n")
            .reduce(into: [[String]]([[]])) { acc, line in
                let l = line.trimmingCharacters(in: .whitespaces)
                if l.isEmpty { if !acc[acc.count - 1].isEmpty { acc.append([]) } } else { acc[acc.count - 1].append(l) }
            }
            .filter { !$0.isEmpty }
        var questions = [Question]()
        var problems = [String]()
        for (k, lines) in blocks.enumerated() {
            var tags = [String]()
            var rest = [String]()
            for l in lines {
                if let r = l.range(of: #"^tags?\s*:\s*"#, options: [.regularExpression, .caseInsensitive]) {
                    tags = l[r.upperBound...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                } else {
                    rest.append(l)
                }
            }
            guard let text = rest.first else { continue }
            var correct: Int?
            let options: [String] = rest.dropFirst().enumerated().map { i, o in
                var clean = o
                if let r = clean.range(of: #"^[A-Da-d][).:]\s+"#, options: .regularExpression) { clean.removeSubrange(r) }
                if clean.hasPrefix("*") {
                    correct = i
                    return String(clean.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                return clean
            }
            if options.count < 2 || options.count > 4 {
                problems.append("Question \(k + 1) (\"\(text.prefix(40))\") needs 2 to 4 answers; it has \(options.count).")
                continue
            }
            questions.append(Question(text: text, options: options, correct: correct, tags: tags))
        }
        return (questions, problems)
    }

    public static func text(for questions: [Question]) -> String {
        questions.map { q in
            ([q.text] + q.options.enumerated().map { i, o in i == q.correct ? "*\(o)" : o } + (q.tags.isEmpty ? [] : ["tags: \(q.tags.joined(separator: ", "))"]))
                .joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}
