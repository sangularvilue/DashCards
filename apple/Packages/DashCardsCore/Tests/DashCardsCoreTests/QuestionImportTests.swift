import XCTest
@testable import DashCardsCore

final class QuestionImportTests: XCTestCase {
    func testChatbotStyleJSON() {
        let reply = """
        Sure! Here's your quiz:

        ```json
        {
          "name": "Week 3 review",
          "questions": [
            { "question": "Which case is the direct object?", "answers": ["Nominative", "Genitive", "Accusative", "Ablative"], "correct": "accusative", "topics": ["grammar"] },
            { "question": "Puella is a verb.", "answers": ["True", "False"], "correct": "B" },
            { "question": "Favourite declension?", "answers": ["First", "Second", "Third"], "correct": null },
            { "question": "Broken", "answers": ["Only one"] },
            { "question": "Bad key", "answers": ["a", "b"], "correct": "z" }
          ]
        }
        ```
        Let me know if you want more!
        """
        let r = QuestionImport.parse(reply)
        XCTAssertEqual(r.name, "Week 3 review")
        XCTAssertEqual(r.questions.count, 3)
        XCTAssertEqual(r.questions[0].correct, 2)
        XCTAssertEqual(r.questions[0].tags, ["grammar"])
        XCTAssertEqual(r.questions[1].correct, 1)
        XCTAssertEqual(r.questions[1].letter(1), "C") // true/false: A and C on the card
        XCTAssertNil(r.questions[2].correct)
        XCTAssertEqual(r.problems.count, 2)
        XCTAssertTrue(r.problems[0].contains("2 to 4 answers"))
        XCTAssertTrue(r.problems[1].contains("isn't one of its answers"))
    }

    func testBareArrayAndAliases() {
        let r = QuestionImport.parse(#"[{"text": "2 + 2?", "options": ["3", 4, "5"], "answer": "4", "tags": "math, easy"}]"#)
        XCTAssertNil(r.name)
        XCTAssertEqual(r.questions.first?.options, ["3", "4", "5"])
        XCTAssertEqual(r.questions.first?.correct, 1)
        XCTAssertEqual(r.questions.first?.tags, ["math", "easy"])
    }

    func testPlainTextStillWorksAndBadJSONExplains() {
        let r = QuestionImport.parse("Capital of France [city]?\nBerlin\n*Paris\nMadrid")
        XCTAssertEqual(r.questions.first?.correct, 1)
        XCTAssertEqual(r.questions.first?.text, "Capital of France [city]?")
        XCTAssertTrue(QuestionImport.parse(#"{"questions": [ {"question": "cut off"#).problems.first?.contains("JSON") ?? false)
        XCTAssertTrue(QuestionImport.chatbotPrompt.contains("\"correct\""))
    }
}
