import SearchModels
import XCTest
@testable import SearchPipeline

/// Guards a failure that can't be seen from outside: the right papers come
/// back, all score zero, and the app says "no results".
final class RelevanceTests: XCTestCase {
    private func overlap(_ title: String, _ abstract: String? = nil, _ concepts: [[String]]) -> Double {
        topicalOverlap(PaperRecord(id: "1", title: title, abstract: abstract).foldedText, concepts.map(Concept.init))
    }

    func testAnyNameSatisfiesItsConcept() {
        let concepts = [["minoxidil"], ["dht", "dihydrotestosterone"]]
        XCTAssertEqual(overlap("New target for minoxidil",
                               "Minoxidil and dihydrotestosterone in androgenetic alopecia.", concepts), 1)
        XCTAssertEqual(overlap("Minoxidil for hair loss", "A review of topical minoxidil.", concepts), 0.5)
    }

    func testCreatinineIsNotCreatine() {
        XCTAssertEqual(overlap("Serum creatinine as a marker of renal injury", "Creatinine clearance was measured.",
                               [["creatine", "creatine monohydrate"]]), 0)
    }

    func testAccentsDoNotSplitWords() {
        XCTAssertEqual(overlap("Fatigue in Sjögren disease", nil, [["sjogren"], ["fatigue"]]), 1)
    }

    func testConceptNoPaperMentionsIsDroppedButOthersStayRequired() {
        let concepts = [["minoxydyl"], ["minoxidil"]].map(Concept.init)
        let texts = ["minoxidil and alopecia", "finasteride and alopecia"]
        let usable = usableConcepts(concepts, in: texts)
        XCTAssertEqual(usable.map(\.names), [["minoxidil"]])
        XCTAssertEqual(topicalOverlap(texts[1], usable), 0)
    }

    func testNothingIsRequiredWhenNothingMatches() {
        XCTAssertTrue(usableConcepts([Concept(names: ["minoxydyl"])], in: ["on photovoltaics"]).isEmpty)
        XCTAssertEqual(topicalOverlap("on photovoltaics", []), 1)
    }

    func testModelConceptsWinAndFillerIsStripped() {
        let question = "minoxydyl effects with dht"
        let better = [["minoxidil", "minoxydyl"], ["dht", "dihydrotestosterone"]]
        XCTAssertEqual(conceptsToScore(question, better), better)
        XCTAssertEqual(conceptsToScore(question, []), [["minoxydyl"], ["dht"]])
        XCTAssertEqual(conceptsToScore("x", [["creatine"], ["function", "levels"]]), [["creatine"]])
    }
}
