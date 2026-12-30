import SearchModels
import XCTest

final class StudyClassifierTests: XCTestCase {
    private func kind(_ title: String, _ abstract: String = "", _ types: [String] = []) -> StudyKind {
        classifyStudy(title: title, abstract: abstract, publicationTypes: types)
    }

    func testPubMedLabelsWinInOrder() {
        XCTAssertEqual(kind("Some title", "some abstract", ["Journal Article", "Review", "Meta-Analysis"]), .metaAnalysis)
        XCTAssertEqual(kind("t", "a", ["Randomized Controlled Trial"]), .rct)
    }

    func testTitleNamingItsMethodBeatsPlainReview() {
        XCTAssertEqual(kind("Creatine in adolescents: a systematic review", "", ["Journal Article", "Review"]),
                       .systematicReview)
        // The abstract doesn't count: narrative reviews cite systematic ones.
        XCTAssertEqual(kind("Creatine: an overview", "We discuss a systematic review.", ["Review"]), .narrativeReview)
    }

    func testPhrasesInTheText() {
        XCTAssertEqual(kind("A meta-analysis of protein timing"), .metaAnalysis)
        XCTAssertEqual(kind("Protein and strength", "In this double-blind, placebo-controlled trial we ..."), .rct)
        XCTAssertEqual(kind("Effect of X in mice", "We studied mice ..."), .animal)
        XCTAssertEqual(kind("X in cultured myotubes", "in vitro analysis"), .inVitro)
        XCTAssertEqual(kind("A general commentary", "no design keywords here"), .unknown)
    }
}
