import SearchModels
import XCTest
@testable import SearchPipeline

final class QuestionReadingTests: XCTestCase {
    func testEverydayWordingBecomesSearchTerms() {
        for (question, expected) in [
            ("how much protein is optimal muscle growth", "protein intake muscle hypertrophy"),
            ("will coffee wreck my sleep", "caffeine sleep"),
            ("Is it OK to lift weights every day?", "resistance training frequency"),
            ("does creatine affect kidney function", "creatine kidney function"),
            ("Sjögren fatigue", "sjogren fatigue"),
            // Nothing but filler still searches for something.
            ("what is it", "what is it"),
        ] {
            XCTAssertEqual(lexiconTerms(for: question).queries.first, expected)
        }
    }

    func testLongerPhraseWinsAndCountsOnce() {
        XCTAssertEqual(readConcepts(in: "kidney function and kidney damage").concepts.map { $0[0] }, ["kidney function"])
    }

    func testUnknownWordsAreKept() {
        XCTAssertTrue(readConcepts(in: "does ashwagandha help sleep").concepts.contains(["ashwagandha"]))
    }

    func testLiteralQueryLeadsOnlyWhenEveryWordIsKnown() {
        XCTAssertEqual(withLiteralQuery("is it ok to lift weights every day", ["a", "b", "c"]),
                       ["resistance training frequency", "a", "b"])
        XCTAssertEqual(withLiteralQuery("minoxydyl for hair loss", ["a", "b"]), ["a", "b"])
    }

    func testRewordedQuestionIsNotOfferedAsBroader() {
        let question = "how much protein is optimal muscle growth"
        let reworded = "how much protein is optimal for muscle growth"
        XCTAssertTrue(isSameTopic(question, reworded))
        XCTAssertEqual(broaden(question, suggested: reworded), "protein intake")
        XCTAssertEqual(broaden("creatine and kidney function in teens", suggested: "creatine safety"), "creatine safety")
    }

    func testBroadeningAlwaysEnds() {
        var question = broaden("does purple moonlight quinoa cure telekinesis")
        var seen: [String] = []
        while !question.isEmpty, seen.count < 6 {
            XCTAssertFalse(seen.contains(question))
            seen.append(question)
            question = broaden(question)
        }
        XCTAssertTrue((1..<6).contains(seen.count))
    }

    func testModelConceptsAreTidied() {
        XCTAssertEqual(tidiedConcepts([["Minoxidil", "Rogaine", "minoxidil"]]), [["minoxidil", "rogaine"]])
        XCTAssertEqual(tidiedConcepts([["a"], [], [""]]), [])
    }

    func testNothingToSearchFor() {
        for question in ["", "ab", "   ", " a ", "???", "!!! ...", "🏋️🏋️🏋️", "\0\0\0\0"] {
            XCTAssertThrowsError(try cleanedQuestion(question)) {
                XCTAssertEqual($0 as? QuestionError, .nothingToSearchFor)
            }
        }
    }

    func testLengthIsMeasuredAfterTidying() throws {
        XCTAssertThrowsError(try cleanedQuestion(String(repeating: "a", count: 301))) {
            XCTAssertEqual($0.localizedDescription, "That question is too long. Keep it under 300 characters.")
        }
        XCTAssertNoThrow(try cleanedQuestion(String(repeating: "a", count: 300)))
        XCTAssertEqual(try cleanedQuestion("  creatine \n\t kidney" + String(repeating: " ", count: 400)), "creatine kidney")
    }
}
