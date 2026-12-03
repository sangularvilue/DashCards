import XCTest
@testable import DashCardsCore

final class AnswerShuffleTests: XCTestCase {
    func testAnchoredOptions() {
        let yes = [
            "None of the above", "All of the above", "all of the above.", "ALL OF THE ABOVE!", "Any of the above",
            "Neither of the above", "Both of the above", "None of the below", "All the above", "None of these",
            "All of these", "Both of these", "None of the choices", "All of the choices", "None of the answers above",
            "Both", "Neither", "None", "All", "Neither.", "\"None of the above\"", "“Neither”", "**None of the above**",
            "*Both*", "_All of these_", "Both A and B", "Both mitosis and meiosis", "Neither Lincoln nor Grant",
            "I don't know", "I don’t know", "I do not know", "Not enough information", "There is not enough information",
            "Not enough information given", "Cannot be determined", "It cannot be determined", "Can't be determined",
            "None of the above are correct", "All of the above are true", "More than one of the above", "Both are correct",
            "Neither is correct", "Insufficient information",
        ]
        for o in yes { XCTAssertTrue(AnswerShuffle.isAnchored(o), o) }
        let no = [
            "Both sides agree", "Neither side won the war", "None left today", "All dogs are mammals", "Above the clouds",
            "Photosynthesis", "The Treaty of Versailles", "Everyone", "Allosaurus", "Nonetheless", "Bothell", "",
            "All animals above the equator", "I know", "Enough information",
        ]
        for o in no { XCTAssertFalse(AnswerShuffle.isAnchored(o), o) }
    }

    func testReferencesToOtherOptions() {
        let yes = [
            "A and B", "Both A and C", "A or C", "Only B", "only b", "answers 1 and 2", "(a) and (c)", "(A) and (C)",
            "A, B and C", "A, B, and C", "B and D only", "Neither A nor B", "All but D", "Not C", "Choices A and D",
            "**A and B**", "A & B", "(b)",
        ]
        for o in yes { XCTAssertTrue(AnswerShuffle.refersToOthers(o), o) }
        let no = [
            "A cat", "Vitamin A", "Plan B", "A and B blood types mix", "1 and 2", "Both sides agree", "None of the above",
            "A dog and a cat", "Grade A", "a", "Only birds", "Not sure",
        ]
        for o in no { XCTAssertFalse(AnswerShuffle.refersToOthers(o), o) }
    }

    func testPlans() {
        XCTAssertEqual(AnswerShuffle.plan(options: ["True", "False"]), .unchanged)
        XCTAssertEqual(AnswerShuffle.plan(options: ["Both", "Neither"]), .unchanged)
        XCTAssertEqual(AnswerShuffle.plan(options: ["Red", "Blue", "Green", "Yellow"]), .free)
        XCTAssertEqual(AnswerShuffle.plan(options: ["Red", "Blue", "Green", "None of the above"]), .anchored([3]))
        XCTAssertEqual(AnswerShuffle.plan(options: ["Red", "Blue", "Both", "Neither"]), .anchored([2, 3]))
        XCTAssertEqual(AnswerShuffle.plan(options: ["Red", "Both", "Neither"]), .unchanged, "only one answer could move")
        XCTAssertEqual(AnswerShuffle.plan(options: ["Red", "Blue", "Green", "A and B"]), .refersToOthers)
        XCTAssertEqual(AnswerShuffle.plan(options: ["Red", "Blue", "Both A and B", "None of the above"]), .refersToOthers)
    }

    func testAnchoredOptionsKeepTheirPlace() {
        let opts = ["Red", "Blue", "Green", "None of the above"]
        var seen = Set<[Int]>()
        for seed in 0..<200 as Range<UInt64> {
            let o = AnswerShuffle.order(options: opts, seed: seed)
            XCTAssertEqual(o[3], 3)
            XCTAssertEqual(Set(o), Set(0..<4))
            seen.insert(o)
        }
        XCTAssertEqual(seen.count, 6, "every order of the other three shows up")

        let mid = ["Red", "Both", "Blue", "Green"]
        for seed in 0..<50 as Range<UInt64> { XCTAssertEqual(AnswerShuffle.order(options: mid, seed: seed)[1], 1) }
    }

    func testReferencesAndTwoOptionsKeepOrder() {
        for seed in 0..<50 as Range<UInt64> {
            XCTAssertEqual(AnswerShuffle.order(options: ["Red", "Blue", "Green", "A and B"], seed: seed), [0, 1, 2, 3])
            XCTAssertEqual(AnswerShuffle.order(options: ["True", "False"], seed: seed), [0, 1])
            XCTAssertEqual(AnswerShuffle.order(options: ["Yes", "No"], seed: seed), [0, 1])
        }
    }

    func testFreeQuestionsShuffleFully() {
        var seen = Set<[Int]>()
        for seed in 0..<500 as Range<UInt64> { seen.insert(AnswerShuffle.order(options: ["a1", "b2", "c3", "d4"], seed: seed)) }
        XCTAssertEqual(seen.count, 24)
    }

    func testSeededDeterminism() {
        let opts = ["Red", "Blue", "Green", "Yellow"]
        for seed: UInt64 in [0, 1, 42, 0xDA5C, .max] {
            XCTAssertEqual(AnswerShuffle.order(options: opts, seed: seed), AnswerShuffle.order(options: opts, seed: seed))
        }
        var g1 = AnswerShuffle.SplitMix64(state: 7), g2 = AnswerShuffle.SplitMix64(state: 7)
        XCTAssertEqual((0..<10).map { _ in AnswerShuffle.order(options: opts, using: &g1) },
                       (0..<10).map { _ in AnswerShuffle.order(options: opts, using: &g2) })
    }

    /// Pinned orders: a change here reorders anything rebuilt from a saved seed, so it must be deliberate.
    func testPinnedOrders() {
        let free = ["Red", "Blue", "Green", "Yellow"]
        XCTAssertEqual(AnswerShuffle.order(options: free, seed: 1), [0, 1, 3, 2])
        XCTAssertEqual(AnswerShuffle.order(options: free, seed: 42), [1, 3, 0, 2])
        XCTAssertEqual(AnswerShuffle.order(options: ["Red", "Blue", "Green"], seed: 42), [1, 0, 2])
        // Adding an anchor to a question moves only the other answers, and the same way for the same seed.
        XCTAssertEqual(AnswerShuffle.order(options: ["Red", "Blue", "Green", "None of the above"], seed: 42), [1, 0, 2, 3])
    }

    func testNotes() {
        XCTAssertNil(AnswerShuffle.note(options: ["Red", "Blue", "Green"]))
        XCTAssertNil(AnswerShuffle.note(options: ["True", "False"]))
        XCTAssertEqual(AnswerShuffle.note(options: ["Red", "Blue", "Green", "**None of the above**"]),
                       "Some answers stay put when shuffled ('None of the above')")
        XCTAssertEqual(AnswerShuffle.note(options: ["Red", "Blue", "Green", "A and B"]),
                       "Answers won't be shuffled for this question: they refer to each other by letter.")
        XCTAssertNil(AnswerShuffle.summary(questions: [["Red", "Blue", "Green"]]))
        XCTAssertEqual(AnswerShuffle.summary(questions: [["Red", "Blue", "Green", "None of these"], ["x", "y", "A or B"], ["x", "y", "z", "Both"]]),
                       "2 questions keep answers like “None of the above” in place; 1 question isn't shuffled because its answers refer to each other by letter.")
    }
}
