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

    func testTitleNamingAnObservationalDesignBeatsTrialsInTheAbstract() {
        let needed = "Randomized controlled trials are needed to confirm this."
        XCTAssertEqual(kind("Oral minoxidil for hair loss: a retrospective cohort study", needed), .cohort)
        XCTAssertEqual(kind("Statins and falls: a case-control study", needed), .caseControl)
        XCTAssertEqual(kind("Sleep and caffeine: a cross-sectional survey", needed), .crossSectional)
        XCTAssertEqual(kind("Liver injury after ashwagandha: a case series", needed), .caseReport)
    }

    func testTrialThatMentionsACohortIsStillATrial() {
        let abstract = "A double-blind, placebo-controlled trial."
        XCTAssertEqual(kind("Creatine in a cohort of older adults", abstract), .rct)
        XCTAssertEqual(kind("Vitamin D: a cohort study within a randomized trial", abstract), .rct)
        XCTAssertEqual(kind("Creatine: a retrospective cohort study", "", ["Randomized Controlled Trial"]), .rct)
    }
}
