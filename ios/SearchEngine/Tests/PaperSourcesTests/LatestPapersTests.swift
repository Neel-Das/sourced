import XCTest
import SearchModels
@testable import PaperSources

final class LatestPapersTests: XCTestCase {
    private func papers() throws -> [LatestPaper] { try LatestPapers.papers(in: fixture("latest.xml")) }

    private func latest(_ answer: @escaping (URLRequest) throws -> Reply) -> LatestPapers {
        LatestPapers(session: StubServer.session(answer), pacer: RequestPacer(interval: .milliseconds(1)))
    }

    /// URLSession hands a stub the body as a stream.
    private func fields(_ request: URLRequest) -> [String: String] {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
                body.append(contentsOf: buffer[..<count])
            }
        }
        var parts = URLComponents()
        parts.percentEncodedQuery = String(decoding: body, as: UTF8.self)
        return Dictionary(uniqueKeysWithValues: parts.queryItems!.map { ($0.name, $0.value ?? "") })
    }

    // MARK: Reading records

    func testDatesAreWhenPubMedAddedThem() throws {
        let zulu = ISO8601DateFormatter()
        let papers = try papers()
        // 09:32 in Maryland.
        XCTAssertEqual(papers[0].added, zulu.date(from: "2026-12-29T14:32:00Z"))
        // Its issue is dated February 2027.
        let early = try XCTUnwrap(papers.first { $0.record.pmid == "43249287" })
        XCTAssertLessThan(early.added, zulu.date(from: "2026-12-29T00:00:00Z")!)
        XCTAssertEqual(early.record.year, 2026)
    }

    func testAnOldPaperAddedLateIsNotNew() throws {
        // Added in December 2026, published in December 2024.
        let late = try XCTUnwrap(papers().first { $0.record.pmid == "43197550" })
        XCTAssertEqual(late.added, ISO8601DateFormatter().date(from: "2024-12-30T05:00:00Z"))
    }

    func testNoticesAreLeftOutAndPreprintsMarked() throws {
        let papers = try papers()
        XCTAssertEqual(papers.map(\.record.pmid), ["43253053", "43255336", "43249287", "43197550", "43249572"])
        XCTAssertEqual(papers.filter(\.record.isPreprint).map(\.record.pmid), ["43255336"])
        XCTAssertEqual(papers.last?.record.studyType, .systematicReview)
    }

    func testAFreeCopyIsLinked() throws {
        let papers = try papers()
        XCTAssertFalse(papers[0].record.openAccess)
        XCTAssertEqual(papers[2].record.openAccessURL, "https://pmc.ncbi.nlm.nih.gov/articles/PMC13915172/")
    }

    func testPapersSurviveBeingSaved() throws {
        let papers = try papers()
        XCTAssertEqual(try JSONDecoder().decode([LatestPaper].self, from: JSONEncoder().encode(papers)), papers)
    }

    // MARK: Building searches

    func testATopicLooksInTitlesAndLeavesOutNoise() {
        let searches = LatestQuery(topic: .lifting).searches
        XCTAssertEqual(searches.count, 1)
        XCTAssertTrue(searches[0].hasPrefix("(\"resistance training\"[ti] OR "))
        for wanted in ["\"retracted publication\"[pt]", "\"retraction notice\"[pt]", "\"editorial\"[pt]",
                       "\"letter\"[pt]", "\"published erratum\"[pt]", "\"mice\"[ti]", "\"surgery\"[ti]"] {
            XCTAssertTrue(searches[0].contains(wanted), wanted)
        }
        XCTAssertFalse(searches[0].contains("[ti]\"") || searches[0].contains("()"))
    }

    func testAllCoversEveryTopic() {
        let all = LatestQuery(topic: .all).searches[0]
        for topic in LatestTopic.allCases {
            for words in topic.titleWords { XCTAssertTrue(all.contains("\"\(words)\"[ti]"), words) }
        }
    }

    func testWordsAndTopicCombine() {
        let searches = LatestQuery(topic: .sleep, concepts: [["caffeine", "coffee"], ["teens"]]).searches
        XCTAssertEqual(searches.count, 2)
        XCTAssertTrue(searches[0].hasPrefix(
            "(\"caffeine\"[ti] OR \"coffee\"[ti]) AND (\"teens\"[ti]) AND (\"sleep\"[ti] OR \"insomnia\"[ti]) AND "))
        // Abstracts too, when no title has it.
        XCTAssertTrue(searches[1].hasPrefix("(\"caffeine\"[tiab] OR \"coffee\"[tiab])"))
        // Typed searches may be about hospital care.
        XCTAssertFalse(searches[0].contains("\"surgery\"[ti]"))
    }

    func testTypingAnExcludedWordFindsIt() {
        let searches = LatestQuery(topic: .all, concepts: [["mice"]]).searches
        XCTAssertFalse(searches[0].contains("NOT (\"mice\"[ti]"))
        XCTAssertTrue(searches[0].contains("\"mouse\"[ti]"))
    }

    func testTypedSyntaxCannotChangeTheSearch() {
        XCTAssertEqual(LatestQuery(topic: .all, concepts: [["x\"[au] OR (y*"], ["\"[]"]]).concepts, [["x au OR y"]])
    }

    // MARK: Asking

    func testFindPostsTheSearchAndSortsByNothingElse() async throws {
        let found = try await latest { _ in .json(#"{"esearchresult": {"idlist": ["3", "2"]}}"#) }
            .find(LatestQuery(topic: .all, concepts: [["ca2+ & sleep"]]))
        XCTAssertEqual(found, ["3", "2"])
        let request = try XCTUnwrap(StubServer.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertNil(request.url?.query, "what was typed stays out of the address")
        let sent = fields(request)
        XCTAssertTrue(sent["term"]!.hasPrefix("(\"ca2+ & sleep\"[ti])"), sent["term"]!)
        XCTAssertEqual(sent["retmax"], "300")
        XCTAssertNil(sent["sort"])
        XCTAssertEqual(Set(sent.keys), ["db", "term", "retmax", "retmode"])
    }

    func testTitlesFirstThenAbstracts() async throws {
        let found = try await latest { [self] request in
            .json(fields(request)["term"]!.contains("\"zinc\"[tiab]")
                ? #"{"esearchresult": {"idlist": ["9"]}}"# : #"{"esearchresult": {"idlist": []}}"#)
        }.find(LatestQuery(topic: .all, concepts: [["zinc"]]))
        XCTAssertEqual(found, ["9"])
        XCTAssertEqual(StubServer.requests.count, 2)
    }

    func testAnErrorIsNotAnEmptyAnswer() async {
        await assertThrows(.unreadable) {
            _ = try await latest { _ in .json(#"{"esearchresult": {"ERROR": "down"}}"#) }.find(LatestQuery(topic: .all))
        }
        await assertThrows(.status(500)) {
            _ = try await latest { _ in Reply(status: 500) }.find(LatestQuery(topic: .all))
        }
    }

    func testARefusalIsTriedAgain() async throws {
        let xml = try fixture("latest.xml")
        let papers = try await latest { _ in
            StubServer.requests.count < 3 ? Reply(status: 429) : Reply(body: xml)
        }.papers(["43253053"])
        XCTAssertEqual(papers.map(\.record.pmid), ["43255336", "43253053", "43249572", "43249287", "43197550"])
        XCTAssertEqual(papers.map(\.added), papers.map(\.added).sorted(by: >))
        XCTAssertEqual(StubServer.requests.count, 3)
        XCTAssertEqual(try fields(XCTUnwrap(StubServer.requests.last))["id"], "43253053")
    }

    func testItKeepsPaceWithTheRestOfTheApp() {
        XCTAssertTrue(LatestPapers().pacer === RequestPacer.pubMed)
    }
}
