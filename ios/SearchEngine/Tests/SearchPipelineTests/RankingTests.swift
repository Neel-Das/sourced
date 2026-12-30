import SearchModels
import XCTest
@testable import SearchPipeline

final class RankingTests: XCTestCase {
    private let year = 2024

    private func paper(_ index: Int = 0, year: Int? = 2020, _ kind: StudyKind = .rct, citations: Int? = 50,
                       preprint: Bool = false, retracted: Bool = false, rank: Int = 0) -> RankablePaper {
        RankablePaper(index: index, year: year, studyType: kind, citationCount: citations, isPreprint: preprint,
                      isRetracted: retracted, retrievalRank: rank, retrievalPool: 10)
    }

    func testStudyDesignsAreOrdered() {
        let order: [StudyKind] = [.metaAnalysis, .systematicReview, .rct, .cohort, .caseControl, .crossSectional,
                                  .narrativeReview, .unknown, .caseReport, .animal, .inVitro]
        XCTAssertEqual(StudyKind.allCases.sorted { studyTypeScore($0) > studyTypeScore($1) }, order)
    }

    func testCitationsAreCountedPerYear() {
        XCTAssertGreaterThan(citationImpactScore(40, year: 2022, currentYear: year),
                             citationImpactScore(200, year: 2004, currentYear: year))
    }

    func testUnknownCitationsAreNeutral() {
        XCTAssertEqual(citationImpactScore(nil, year: 2020, currentYear: year), 0.30)
    }

    func testRecencyFloorProtectsFoundationalWork() {
        XCTAssertEqual(recencyScore(2023, currentYear: year), 1)
        XCTAssertEqual(recencyScore(1990, currentYear: year), 0.30, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(recencyScore(2020, currentYear: year), recencyScore(2010, currentYear: year))
        XCTAssertGreaterThanOrEqual(recencyScore(2010, currentYear: year), recencyScore(1990, currentYear: year))
    }

    func testRetrievalMatchFallsWithPlace() {
        XCTAssertEqual(retrievalMatchScore(rank: 0, pool: 10), 1)
        XCTAssertEqual(retrievalMatchScore(rank: 9, pool: 10), 0)
        XCTAssertEqual(retrievalMatchScore(rank: 0, pool: 1), 1)
    }

    func testPreprintsAreMovedDownAndSaySo() {
        let reviewed = score(paper(), currentYear: year)
        let preprint = score(paper(preprint: true), currentYear: year)
        XCTAssertEqual(preprint.score, reviewed.score * preprintPenalty, accuracy: 1e-3)
        XCTAssertTrue(preprint.explanations.contains { $0.contains("preprint") })
    }

    func testRetractedPapersAreLeftOutWhateverTheirMerit() {
        let ranked = rank([paper(0, .metaAnalysis, citations: 100),
                           paper(1, .metaAnalysis, citations: 100_000, retracted: true)], limit: 8, currentYear: year)
        XCTAssertEqual(ranked.top.map(\.paper.index), [0])
        XCTAssertEqual(ranked.retracted, 1)
    }

    func testMetaAnalysisRanksAboveCaseReport() {
        let ranked = rank([paper(0, .caseReport, citations: 500), paper(1, .metaAnalysis, rank: 1)],
                          limit: 8, currentYear: year)
        XCTAssertEqual(ranked.top.first?.paper.index, 1)
    }

    func testLimitAndTies() {
        XCTAssertEqual(rank((0..<20).map { paper($0, rank: $0) }, limit: 5, currentYear: year).top.count, 5)
        XCTAssertEqual(rank((0..<50).map { paper($0) }, limit: 50, currentYear: year).top.map(\.paper.index), Array(0..<50))
    }

    func testScoresAreExplained() {
        let scored = score(paper(year: 2021, citations: 80), currentYear: year)
        XCTAssertEqual(Set(scored.components.keys), ["study_type", "citation_impact", "recency", "retrieval_match"])
        XCTAssertEqual(scored.explanations, ["randomized controlled trial (high-quality primary evidence)",
                                             "80 citations since 2021", "published 2021"])
        XCTAssertTrue((0...1).contains(scored.score))
    }
}
