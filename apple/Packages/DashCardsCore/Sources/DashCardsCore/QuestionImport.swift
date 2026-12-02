// Importing a quiz from pasted or uploaded text: JSON (what an AI chatbot is
// asked to write; see `chatbotPrompt`) or the plain-text format in
// QuestionsText.swift. Forgiving about what chatbots add around the JSON.
//
//   {
//     "name": "Week 3 review",
//     "questions": [
//       { "question": "Which case is the direct object?",
//         "answers": ["Nominative", "Genitive", "Accusative", "Ablative"],
//         "correct": "Accusative",
//         "topics": ["grammar"] }
//     ]
//   }
//
// "correct" is the right answer's text (or its letter, A = first answer).
// Leave it out or set it to null for an opinion question. "graded": false
// keeps the right answer (it's still revealed) but leaves the question out of
// scores. A bare array of questions works too.

import Foundation

public enum QuestionImport {
    public struct Result: Equatable {
        public var name: String?
        public var questions: [Question]
        /// Plain-language problems, one per question that couldn't be read.
        public var problems: [String]
    }

    public static func parse(_ raw: String) -> Result {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return Result(name: nil, questions: [], problems: []) }
        if let json = jsonPart(of: text) { return parseJSON(json) }
        let plain = QuestionsText.parse(text)
        return Result(name: nil, questions: plain.questions, problems: plain.problems)
    }

    /// The JSON inside the text, if it looks like JSON: skips ```json fences and sentences around it.
    static func jsonPart(of text: String) -> String? {
        // JSON starts a line ("{" or "["), near the top; a bracket inside a plain-text question doesn't count.
        var start: String.Index?
        var lineStart = text.startIndex
        while lineStart < text.endIndex, text.distance(from: text.startIndex, to: lineStart) < 400 {
            let first = text[lineStart...].firstIndex { !$0.isWhitespace || $0 == "\n" } ?? text.endIndex
            if first < text.endIndex, text[first] == "{" || text[first] == "[" { start = first; break }
            guard let nl = text[lineStart...].firstIndex(of: "\n") else { break }
            lineStart = text.index(after: nl)
        }
        guard let start else { return nil }
        let close: Character = text[start] == "{" ? "}" : "]"
        // No closing bracket: probably cut off. Still JSON, so the reader can say what's wrong.
        guard let end = text.lastIndex(of: close), end > start else { return String(text[start...]) }
        return String(text[start...end])
    }

    static func parseJSON(_ json: String) -> Result {
        guard let data = json.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return Result(name: nil, questions: [], problems: ["This doesn't read as JSON. Check that it was copied in full, from the first { to the last }."])
        }
        var name: String?
        var items: [Any]
        if let obj = any as? [String: Any] {
            name = (obj["name"] ?? obj["title"] ?? obj["quiz"]) as? String
            guard let qs = (obj["questions"] ?? obj["items"]) as? [Any] else {
                return Result(name: name, questions: [], problems: ["The JSON has no \"questions\" list."])
            }
            items = qs
        } else if let arr = any as? [Any] {
            items = arr
        } else {
            return Result(name: nil, questions: [], problems: ["The JSON should be a quiz object or a list of questions."])
        }
        var questions = [Question]()
        var problems = [String]()
        for (k, item) in items.enumerated() {
            let label = "Question \(k + 1)"
            guard let q = item as? [String: Any] else { problems.append("\(label) isn't an object with a question and answers."); continue }
            let text = string(q, "question", "text", "prompt")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { problems.append("\(label) has no question text."); continue }
            let named = "\(label) (\"\(text.prefix(40))\")"
            let options = (array(q, "answers", "options", "choices") ?? []).compactMap { v -> String? in
                if let s = v as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
                if let n = v as? NSNumber { return n.stringValue }
                return nil
            }.filter { !$0.isEmpty }
            guard (2...4).contains(options.count) else { problems.append("\(named) needs 2 to 4 answers; it has \(options.count)."); continue }
            var correct: Int?
            let key = q["correct"] ?? q["answer"] ?? q["correctAnswer"] ?? q["correct_answer"] ?? q["key"]
            if let key, !(key is NSNull) {
                guard let i = resolve(key, in: options) else {
                    problems.append("\(named): the right answer \(describe(key)) isn't one of its answers.")
                    continue
                }
                correct = i
            }
            let tags = (array(q, "topics", "tags", "topic") ?? (string(q, "topic", "tags").map { $0.split(separator: ",").map(String.init) } ?? []))
                .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            // "graded": false keeps the right answer but leaves the question out of scores.
            let graded = (q["graded"] ?? q["counts"] ?? q["scored"]).flatMap { v -> Bool? in
                if let b = v as? Bool { return b }
                if let s = v as? String { return ["false", "no", "0"].contains(s.lowercased()) ? false : ["true", "yes", "1"].contains(s.lowercased()) ? true : nil }
                return nil
            }
            questions.append(Question(text: text, options: options, correct: correct, tags: tags, graded: correct != nil && graded == false ? false : nil))
        }
        if items.isEmpty { problems.append("The questions list is empty.") }
        return Result(name: name?.trimmingCharacters(in: .whitespacesAndNewlines), questions: questions, problems: problems)
    }

    private static func string(_ q: [String: Any], _ keys: String...) -> String? {
        for k in keys { if let s = q[k] as? String { return s } }
        return nil
    }

    private static func array(_ q: [String: Any], _ keys: String...) -> [Any]? {
        for k in keys { if let a = q[k] as? [Any] { return a } }
        return nil
    }

    /// The right answer as an index: its text first, then a letter (A = first answer).
    private static func resolve(_ key: Any, in options: [String]) -> Int? {
        guard let s = (key as? String) ?? (key as? NSNumber)?.stringValue else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = options.firstIndex(where: { $0.compare(t, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) { return i }
        let letter = t.uppercased().trimmingCharacters(in: CharacterSet(charactersIn: ".)"))
        if letter.count == 1, let i = ["A", "B", "C", "D"].firstIndex(of: letter), i < options.count { return i }
        return nil
    }

    private static func describe(_ v: Any) -> String {
        if let s = v as? String { return "\"\(s)\"" }
        return "\(v)"
    }

    /// Paste this into ChatGPT, Claude, Gemini or similar, with your material, to get questions back in a form DashCards reads.
    public static let chatbotPrompt = """
    Write a multiple-choice quiz for my class that I can import into DashCards, a classroom response app.

    Topic or material: [PASTE YOUR NOTES, READING OR TOPIC HERE]
    Level: [GRADE OR COURSE]
    Number of questions: [e.g. 10]

    Rules:
    - Each question has 2, 3 or 4 answers. Exactly one is right, unless it's an opinion question (then "correct" is null).
    - Keep questions under 120 characters and answers under 40, so they read well on a projector.
    - For true/false questions, use exactly ["True", "False"] as the answers.
    - Make the wrong answers plausible mistakes a student might really make.
    - Give each question one or two short topic tags.

    Reply with only this JSON and nothing else:
    {
      "name": "Short quiz name",
      "questions": [
        {
          "question": "Question text?",
          "answers": ["First answer", "Second answer", "Third answer", "Fourth answer"],
          "correct": "Second answer",
          "topics": ["topic"]
        }
      ]
    }
    "correct" must be copied exactly from one of the answers.
    """
}
