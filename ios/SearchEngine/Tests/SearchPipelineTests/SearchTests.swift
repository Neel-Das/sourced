import Foundation
import SearchModels
import XCTest
@testable import SearchPipeline

final class SearchTests: XCTestCase {
    func testPreviewLeavesOutTheAbstractsHeading() {
        for (abstract, preview) in [
            ("BackgroundThe global market grew. More.", "The global market grew."),
            ("Background The global market grew. More.", "The global market grew."),
            ("OBJECTIVE: To test it. More.", "To test it."),
            ("Objectives. To test it. More.", "To test it."),
            ("Aims to help people. More.", "Aims to help people."),
            ("Background noise harms sleep. More.", "Background noise harms sleep."),
        ] { XCTAssertEqual(firstSentence(abstract), preview) }
    }

    private func engine(_ databases: ScriptedDatabases, _ writer: ScriptedWriter? = nil) -> SearchEngine {
        SearchEngine(databases: databases, termWriter: writer) { 2026 }
    }

    private func trials(_ count: Int) -> [PaperRecord] {
        (0..<count).map {
            PaperRecord(id: "\($0)", title: "Creatine trial \($0)", year: 2020, doi: "10.1234/\($0)", pmid: "\($0)",
                        studyType: .rct)
        }
    }

    private let creatine = [
        PaperRecord(id: "review", title: "Creatine and kidney function: a systematic review", year: 2021,
                    studyType: .systematicReview, citationCount: 210),
        PaperRecord(id: "case", title: "Creatine and kidney injury", year: 2012, studyType: .caseReport, citationCount: 30),
        PaperRecord(id: "trial", title: "Creatine and renal markers", year: 2020, studyType: .rct, citationCount: 60),
        PaperRecord(id: "retracted", title: "Creatine harms the kidney", year: 2022, studyType: .rct, citationCount: 900,
                    scoreComponents: ["pubmed_retracted": 1]),
    ]

    func testRetractedPapersAreLeftOutAndStrongDesignsLead() async throws {
        let result = try await engine(ScriptedDatabases(pubMed: ["*": creatine])).search("does creatine affect kidney function")
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(result.excludedRetractedCount, 1)
        XCTAssertFalse(result.papers.contains { $0.id == "retracted" })
        XCTAssertEqual(result.papers.first?.studyType, .systematicReview)
        let best = try XCTUnwrap(result.papers.first).score
        XCTAssertTrue(result.papers.allSatisfy { $0.score >= 0.35 && $0.score >= best * 0.72 })
    }

    func testNothingFoundPointsElsewhere() async throws {
        let result = try await engine(ScriptedDatabases()).search("does purple moonlight quinoa cure telekinesis")
        XCTAssertEqual(result.status, .noResults)
        XCTAssertTrue(result.papers.isEmpty)
        XCTAssertEqual(result.suggestions.count, 4)
        XCTAssertEqual(result.broadenedQuery, "purple moonlight quinoa cure")
        XCTAssertTrue(result.suggestions[1].url.hasSuffix("?query=purple+moonlight+quinoa+cure"))
    }

    func testAnyLanguageOrSymbolIsAnswered() async throws {
        for question in ["肌酸会伤肾吗", "هل الكرياتين آمن", "créatine et reins", "p < 0.05 & <b>creatine</b>",
                         "' OR 1=1 --", "creatine 💊 kidney"] {
            let result = try await engine(ScriptedDatabases()).search(question)
            XCTAssertEqual(result.query, question)
        }
    }

    func testRepeatedQuestionIsNotLookedUpAgain() async throws {
        let databases = ScriptedDatabases(pubMed: ["*": creatine])
        let engine = engine(databases)
        _ = try await engine.search("creatine kidney")
        let calls = await databases.calls.count
        let again = try await engine.search("Creatine  Kidney")
        XCTAssertEqual(again.query, "Creatine Kidney")
        let callsAfter = await databases.calls.count
        XCTAssertEqual(callsAfter, calls)
        let paper = await engine.recentPaper(id: "review")
        XCTAssertEqual(paper, again.papers.first)
    }

    func testDatabasesDown() async {
        await assertUnavailable(engine(ScriptedDatabases(pubMed: ["*": nil], openAlex: ["*": nil])))
    }

    func testNoConnectionIsNotBlamedOnTheDatabases() async {
        let databases = ScriptedDatabases(pubMed: ["*": nil], openAlex: ["*": nil],
                                          failure: URLError(.notConnectedToInternet))
        await assertUnavailable(engine(databases), .offline)
    }

    func testOutageIsNotReportedAsNoResearch() async throws {
        let databases = ScriptedDatabases(pubMed: ["*": nil])
        let engine = engine(databases)
        await assertUnavailable(engine)
        await databases.setPubMed([])
        let status = try await engine.search("creatine").status
        XCTAssertEqual(status, .noResults)
    }

    func testNoResultsDuringAnOutageIsNotKept() async throws {
        let engine = engine(ScriptedDatabases(pubMed: ["*": nil], openAlex: ["*": [PaperRecord(id: "1", title: "Creatine")]]))
        let status = try await engine.search("creatine").status
        XCTAssertEqual(status, .noResults)
        let kept = await engine.recent.questions
        XCTAssertTrue(kept.isEmpty)
    }

    func testFailedExtrasDoNotCostTheResults() async throws {
        let result = try await engine(ScriptedDatabases(pubMed: ["*": trials(3)], semanticScholar: nil, citations: nil,
                                                        abstracts: nil, byPMID: nil)).search("creatine")
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(result.papers.count, 3)
    }

    func testPapersFromAStandInSearchAreNotAnAnswer() async throws {
        let papers = (0..<8).map {
            PaperRecord(id: "\($0)", title: "One Health outlook \($0)", year: 2021, abstract: "Global health.",
                        studyType: .metaAnalysis, citationCount: 900)
        }
        for (query, status) in [("health", SearchResult.Status.noResults), ("zxmcn", .ok)] {
            let writer = ScriptedWriter(answer: SearchTerms(queries: [query], broadened: "", concepts: [["zxmcn"]]))
            let result = try await engine(ScriptedDatabases(pubMed: ["*": papers]), writer).search("zxmcn")
            XCTAssertEqual(result.status, status)
        }
    }

    func testCancelledSearchIsNeitherAnOutageNorKept() async {
        let engine = engine(ScriptedDatabases(pubMed: ["*": nil], openAlex: ["*": nil]))
        let search = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await engine.search("creatine")
        }
        do {
            _ = try await search.value
            XCTFail("A cancelled search gave an answer")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        let kept = await engine.recent.questions
        XCTAssertTrue(kept.isEmpty)
    }

    func testOldEntriesAreForgotten() {
        let start = ContinuousClock.now
        var cache = TimedCache<Int>(lifetime: .seconds(10), limit: 2)
        cache.store(1, for: "a", now: start)
        cache.store(2, for: "b", now: start + .seconds(1))
        XCTAssertEqual(cache.value(for: "a", now: start + .seconds(10)), 1)
        // Full, so the one nearest its end goes.
        cache.store(3, for: "c", now: start + .seconds(2))
        XCTAssertEqual(cache.keys, ["b", "c"])
        // Out of date ones go without being asked for.
        cache.store(4, for: "d", now: start + .seconds(20))
        XCTAssertEqual(cache.keys, ["d"])
        XCTAssertNil(cache.value(for: "d", now: start + .seconds(31)))
    }

    private func assertUnavailable(_ engine: SearchEngine, _ expected: SearchError = .databasesUnavailable,
                                   line: UInt = #line) async {
        do {
            _ = try await engine.search("creatine")
            XCTFail("Expected an error", line: line)
        } catch {
            XCTAssertEqual(error as? SearchError, expected, line: line)
        }
    }
}
