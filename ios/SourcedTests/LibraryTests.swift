import XCTest
@testable import Sourced

final class LibraryTests: XCTestCase {
    private var library: Library!

    override func setUp() {
        library = Library(folder: .temporaryDirectory.appending(path: UUID().uuidString), starter: nil)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: library.folder)
    }

    private func paper(_ id: String, _ title: String, abstract: String? = nil) -> Paper {
        Paper(id: id, title: title, abstract: abstract)
    }

    private func saveCaffeine() -> SearchResponse {
        let response = SearchResponse(status: "ok", query: "how does caffeine affect sleep quality",
                                      papers: [paper("1", "The effect of caffeine on subsequent sleep"),
                                               paper("2", "Coffee and insomnia in adults")])
        library.save(response, for: response.query)
        return response
    }

    func testSavedSearchComesBackMarkedAsSaved() throws {
        let original = saveCaffeine()
        let saved = try XCTUnwrap(library.search(for: "How does caffeine affect  sleep quality?"))
        XCTAssertEqual(saved.papers, original.papers)
        guard case .saved(let date) = saved.origin else { return XCTFail("not marked saved") }
        XCTAssertLessThan(abs(date.timeIntervalSinceNow), 60)
    }

    func testNewQuestionFindsSavedPapersOnTheTopic() {
        _ = saveCaffeine()
        let found = library.papers(matching: "does caffeine ruin your sleep")
        XCTAssertEqual(found?.papers.first?.id, "1")
        XCTAssertEqual(found?.origin, .matched)
    }

    func testDifferentTopicFindsNothing() {
        _ = saveCaffeine()
        XCTAssertNil(library.papers(matching: "does caffeine cause anxiety"))
        XCTAssertNil(library.papers(matching: "is creatine safe"))
        XCTAssertNil(library.papers(matching: "how much"))
    }

    func testSynthesisBelongsToItsExactPapers() {
        let response = saveCaffeine()
        let summary = SummaryResponse(status: "ok", query: response.query)
        library.save(summary, for: response.query, papers: response.papers)
        XCTAssertNotNil(library.summary(for: response.query, papers: response.papers.reversed()))
        XCTAssertNil(library.summary(for: response.query, papers: [response.papers[0]]))
    }

    func testRemovingAQuestionRemovesItsSynthesis() {
        let response = saveCaffeine()
        library.save(SummaryResponse(status: "ok", query: response.query),
                     for: response.query, papers: response.papers)
        library.remove(question: response.query)
        XCTAssertNil(library.search(for: response.query))
        XCTAssertNil(library.summary(for: response.query, papers: response.papers))
    }

    func testEmptyExplanationIsNotKept() {
        library.save(PaperExplanation(paperID: "1"))
        XCTAssertNil(library.explanation(for: "1"))
        library.save(PaperExplanation(paperID: "1", verdict: "It delays sleep."))
        XCTAssertEqual(library.explanation(for: "1")?.verdict, "It delays sleep.")
    }

    /// Every bundled question has to work end to end with no connection, and
    /// every bundled paper has to be one we are allowed to ship.
    func testStarterLibraryIsComplete() throws {
        let starter = try XCTUnwrap(Library.shared.starter)
        XCTAssertGreaterThanOrEqual(starter.searches.count, 6)
        let shipped = Library(folder: library.folder, starter: starter)
        for search in starter.searches {
            XCTAssertGreaterThanOrEqual(search.papers.count, 3, search.query)
            XCTAssertNotNil(shipped.summary(for: search.query, papers: search.papers), search.query)
            for paper in search.papers {
                XCTAssertTrue(["CC BY", "CC0"].contains(paper.license ?? ""), paper.title)
                XCTAssertNotNil(paper.abstract, paper.title)
                XCTAssertNotNil(shipped.explanation(for: paper.id), paper.title)
            }
        }
    }

    /// A server that isn't there must not leave the reader waiting.
    @MainActor
    func testSearchFallsBackQuicklyWithNoServer() async throws {
        _ = saveCaffeine()
        let api = APIClient(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:9")))
        let vm = SearchViewModel(api: api, library: library)
        let start = Date.now
        await vm.rerun("how does caffeine affect sleep quality", context: nil)
        guard case .results(let response) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertNotEqual(response.origin, .live)
        XCTAssertFalse(vm.canSynthesize(response))
        XCTAssertLessThan(Date.now.timeIntervalSince(start), 6)

        await vm.rerun("does melatonin shift circadian rhythm", context: nil)
        guard case .failed(_, true) = vm.state else { return XCTFail("\(vm.state)") }
    }
}
