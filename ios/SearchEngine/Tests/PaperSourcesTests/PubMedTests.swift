import XCTest
import SearchModels
@testable import PaperSources

final class PubMedTests: XCTestCase {
    private func papers() throws -> [PaperRecord] { try PubMed.papers(in: fixture("pubmed.xml")) }

    func testDOIIsTheArticlesOwn() throws {
        XCTAssertEqual(try papers()[0].doi, "10.1/own")
    }

    func testNoDOIRatherThanACitedOne() throws {
        XCTAssertNil(try papers()[1].doi)
    }

    func testNestedMarkupIsReadInOrder() throws {
        let paper = try papers()[0]
        XCTAssertEqual(paper.title, "Effect of H2O and oral creatine on GFR.")
        XCTAssertEqual(paper.abstract, "To test creatine (p < 0.05). No change in 20 adults (n > 10).")
        XCTAssertEqual(paper.journal, "Kidney & Muscle")
        XCTAssertEqual(paper.id, "pmid:101")
        XCTAssertEqual(paper.year, 2019)
        XCTAssertEqual(paper.studyType, .rct)
    }

    func testAuthorsStopAtTwelveAndSkipGroups() throws {
        let authors = try papers()[0].authors
        XCTAssertEqual(authors.prefix(3), ["Ann One", "Two", "L4"])
        XCTAssertEqual(authors.last, "L12")
        XCTAssertEqual(authors.count, 11)
    }

    func testRetractionsAreFlagged() throws {
        let papers = try papers()
        XCTAssertEqual(papers[0].scoreComponents, [:])
        XCTAssertEqual(papers[1].scoreComponents, ["pubmed_retracted": 1])
        XCTAssertEqual(papers[1].year, 1999)
    }

    func testCommentsAndCDATAKeepTheTextWhole() throws {
        let root = try XMLNode.parse(Data("<a>x<!-- no --> &amp; <b>y</b><![CDATA[<z>]]> &#945;</a>".utf8))
        XCTAssertEqual(root.allText, "x & y<z> α")
        XCTAssertEqual(root.text, "x & ")
    }

    func testBrokenXMLIsAnError() async {
        await assertThrows(.unreadable) { _ = try PubMed.papers(in: Data("<PubmedArticleSet><Pub".utf8)) }
    }

    // MARK: Asking

    func testSearchFetchesWhatItFound() async throws {
        let xml = try fixture("pubmed.xml")
        let papers = try await databases { request in
            request.url!.path.hasSuffix("esearch.fcgi")
                ? .json(#"{"esearchresult": {"idlist": ["101", "102"]}}"#) : Reply(body: xml)
        }.pubMed("Ca2+ & kidney", limit: 5)
        XCTAssertEqual(papers.map(\.pmid), ["101", "102"])

        let queries = StubServer.requests.map { $0.url!.query(percentEncoded: true)! }
        // A bare "+" would be read as a space.
        XCTAssertTrue(queries[0].contains("term=Ca2%2B%20%26%20kidney&retmax=5"), queries[0])
        XCTAssertTrue(queries[1].contains("id=101%2C102"), queries[1])
    }

    func testNothingFoundAsksNothingMore() async throws {
        let papers = try await databases { _ in .json(#"{"esearchresult": {"idlist": []}}"#) }.pubMed("x", limit: 5)
        XCTAssertEqual(papers, [])
        XCTAssertEqual(StubServer.requests.count, 1)
    }

    func testARefusalIsTriedAgain() async throws {
        let xml = try fixture("pubmed.xml")
        let papers = try await databases { _ in
            StubServer.requests.count < 3 ? Reply(status: 429) : Reply(body: xml)
        }.pubMed(pmids: ["101"])
        XCTAssertEqual(papers.count, 2)
        XCTAssertEqual(StubServer.requests.count, 3)
    }

    func testRepeatedRefusalsGiveUp() async {
        await assertThrows(.status(429)) {
            _ = try await databases { _ in Reply(status: 429) }.pubMed(pmids: ["1"])
        }
        XCTAssertEqual(StubServer.requests.count, 3)
    }

    func testTheWaitFollowsRetryAfterWithinReason() {
        func wait(_ header: String?, _ attempt: Int = 1) -> Duration {
            PubMed.wait(retryAfter: header, attempt: attempt, interval: .milliseconds(400))
        }
        XCTAssertEqual(wait("2"), .seconds(2))
        XCTAssertEqual(wait("600"), .seconds(5))
        XCTAssertEqual(wait(nil), .milliseconds(800))
        XCTAssertEqual(wait("soon", 2), .milliseconds(1200))
        XCTAssertEqual(wait("nan"), .milliseconds(800))
    }

    func testRequestsSentTogetherAreSpacedOut() async throws {
        let pacer = RequestPacer(interval: .milliseconds(40))
        let times = try await withThrowingTaskGroup(of: ContinuousClock.Instant.self) { group in
            for _ in 0..<6 { group.addTask { try await pacer.waitForTurn(); return .now } }
            return try await group.reduce(into: []) { $0.append($1) }.sorted()
        }
        XCTAssertGreaterThanOrEqual(times[5] - times[0], .milliseconds(190))
        XCTAssertGreaterThan(RequestPacer.pubMed.interval, .milliseconds(334))
    }
}
