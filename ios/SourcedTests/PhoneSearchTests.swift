import SearchModels
import SearchPipeline
import XCTest
@testable import Sourced

/// Searching on the phone, with stand-ins for the databases and the server.
@MainActor
final class PhoneSearchTests: XCTestCase {
    private var library: Library!
    private let question = "does creatine affect kidney function"

    override func setUp() async throws {
        library = Library(folder: .temporaryDirectory.appending(path: UUID().uuidString), starter: nil)
    }

    override func tearDown() async throws {
        StubProtocol.handler = nil
        try? FileManager.default.removeItem(at: library.folder)
    }

    private func model(_ databases: Databases) -> SearchViewModel {
        SearchViewModel(search: PhoneSearch(engine: SearchEngine(databases: databases)), library: library)
    }

    func testAnswered() async {
        let databases = Databases()
        let vm = model(databases)
        await vm.rerun(question, context: nil)
        XCTAssertEqual(vm.results?.papers.count, 3, "\(vm.state)")
        XCTAssertEqual(vm.results?.origin, .live)
        XCTAssertNil(vm.trouble)
        let queries = await databases.queries
        XCTAssertEqual(queries, Set(lexiconTerms(for: question).queries))
    }

    // MARK: The databases

    func testDatabasesDown() async {
        let vm = model(Databases(.failure(URLError(.timedOut))))
        await vm.rerun(question, context: nil)
        guard case .failed(let message, retryable: true) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertEqual(message, "Research databases are unavailable right now. Please retry.")
        XCTAssertEqual(vm.trouble, .databases)
    }

    func testDatabasesDownWithASavedCopy() async throws {
        library.save(SearchResponse(status: "ok", query: question, papers: [Paper(id: "1", title: "Kept")]), for: question)
        let vm = model(Databases(.failure(URLError(.timedOut))))
        await vm.rerun(question, context: nil)
        let saved = try XCTUnwrap(vm.results)
        guard case .saved = saved.origin else { return XCTFail("\(saved.origin)") }
        XCTAssertEqual(vm.trouble, .databases)
        XCTAssertTrue(vm.canSynthesize(saved), "the AI may well be there")
    }

    func testOffline() async {
        let vm = model(Databases(.failure(URLError(.notConnectedToInternet))))
        await vm.rerun(question, context: nil)
        guard case .failed(let message, retryable: true) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertEqual(message, "You're offline. Nothing saved on this phone covers that yet.")
        XCTAssertEqual(vm.trouble, .offline)
    }

    func testRetryAfterAnOutage() async {
        let databases = Databases(.failure(URLError(.timedOut)))
        let vm = model(databases)
        await vm.rerun(question, context: nil)
        await databases.recover()
        await vm.retry(context: nil)
        XCTAssertEqual(vm.results?.papers.count, 3)
        XCTAssertNil(vm.trouble)
        XCTAssertNotNil(library.search(for: question))
    }

    func testCancelledIsNotAFailure() async throws {
        let databases = Databases(waits: true)
        let vm = model(databases)
        let search = Task { await vm.rerun(question, context: nil) }
        while await databases.queries.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        search.cancel()
        await search.value
        XCTAssertEqual(vm.state, .idle)
        XCTAssertNil(vm.trouble)
    }

    func testNoResults() async {
        let vm = model(Databases(.success([])))
        await vm.rerun("does purple moonlight quinoa cure telekinesis", context: nil)
        guard case .noResults(let response) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertEqual(response.suggestions.count, 4)
        XCTAssertEqual(response.broadenedQuery, "purple moonlight quinoa cure")
        XCTAssertNotNil(response.message)
        XCTAssertNil(library.search(for: response.query), "an empty answer isn't worth keeping")
    }

    func testQuestionError() async {
        let vm = model(Databases())
        await vm.rerun("???", context: nil)
        guard case .failed(let message, _) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertEqual(message, "Type a few words to search for.")
    }

    /// The app these run inside may search by itself.
    func testTestsNeverReachTheRealDatabases() {
        XCTAssertTrue(AppSearch.shared is MockSearch)
    }

    // MARK: Papers

    func testEveryFieldReachesTheAppsPaper() async throws {
        let vm = model(Databases())
        await vm.rerun(question, context: nil)
        let paper = try XCTUnwrap(vm.results?.papers.first { $0.id == "pmid:1" })
        XCTAssertEqual(paper.title, "Creatine and kidney function: a systematic review")
        XCTAssertEqual(paper.authors, ["Ann One", "Bo Two"])
        XCTAssertEqual(paper.journal, "J")
        XCTAssertEqual(paper.year, 2021)
        XCTAssertEqual(paper.doi, "10.1/a")
        XCTAssertEqual(paper.pmid, "1")
        XCTAssertEqual(paper.url, "https://pubmed.ncbi.nlm.nih.gov/1/")
        XCTAssertEqual(paper.abstract, "It was safe. More.")
        XCTAssertEqual(paper.studyType, .systematicReview)
        XCTAssertEqual(paper.citationCount, 210)
        XCTAssertTrue(paper.openAccess)
        XCTAssertEqual(paper.openAccessURL, "https://j.example/1")
        XCTAssertEqual(paper.openAccessPDFURL, "https://j.example/1.pdf")
        XCTAssertEqual(paper.relevanceBlurb, "It was safe.")
        XCTAssertGreaterThan(paper.score, 0.35)
        XCTAssertFalse(paper.rankingExplanations.isEmpty)
        XCTAssertFalse(paper.scoreComponents.isEmpty)
        // Little is known about this one, which must not cost the others.
        let bare = try XCTUnwrap(vm.results?.papers.first { $0.id == "pmid:3" })
        XCTAssertNil(bare.abstract)
        XCTAssertNil(bare.doi)
    }

    func testEveryStudyDesignIsKnownToTheApp() {
        XCTAssertEqual(StudyKind.allCases.map(\.rawValue), StudyType.allCases.map(\.rawValue))
    }
}

/// A search from a phone with no connection.
struct OfflineSearch: PaperSearch {
    func search(_ question: String) async throws -> SearchResponse { throw SearchError.offline }
}

/// PubMed and OpenAlex give one scripted answer to every query.
private actor Databases: PaperDatabases {
    private(set) var queries: Set<String> = []
    private var answer: Result<[PaperRecord], URLError>
    private let waits: Bool

    static let papers = [
        PaperRecord(id: "pmid:1", title: "Creatine and kidney function: a systematic review",
                    authors: ["Ann One", "Bo Two"], journal: "J", year: 2021, doi: "10.1/a", pmid: "1",
                    url: "https://pubmed.ncbi.nlm.nih.gov/1/", abstract: "It was safe. More.",
                    studyType: .systematicReview, citationCount: 210, openAccess: true,
                    openAccessURL: "https://j.example/1", openAccessPDFURL: "https://j.example/1.pdf"),
        PaperRecord(id: "pmid:2", title: "Creatine and kidney markers: a trial", year: 2020, pmid: "2",
                    studyType: .rct, citationCount: 60),
        PaperRecord(id: "pmid:3", title: "Creatine and kidney function in adults", year: 2022, pmid: "3",
                    studyType: .rct, citationCount: 100),
    ]

    init(_ answer: Result<[PaperRecord], URLError> = .success(papers), waits: Bool = false) {
        self.answer = answer
        self.waits = waits
    }

    func recover() { answer = .success(Self.papers) }

    private func look(_ query: String) async throws -> [PaperRecord] {
        queries.insert(query)
        if waits { try await Task.sleep(for: .seconds(60)) }
        return try answer.get()
    }

    func pubMed(_ query: String, limit: Int) async throws -> [PaperRecord] { try await look(query) }
    func openAlex(_ query: String, limit: Int) async throws -> [PaperRecord] { try await look(query) }
    func pubMed(pmids: [String]) -> [PaperRecord] { [] }
    func openAlexCitations(dois: [String]) -> [String: CitationInfo] { [:] }
    func semanticScholar(_ query: String, limit: Int) -> [PaperRecord] { [] }
    func semanticScholarAbstracts(dois: [String]) -> [String: AbstractInfo] { [:] }
    func unpaywall(doi: String) -> OpenAccessInfo? { nil }
}
