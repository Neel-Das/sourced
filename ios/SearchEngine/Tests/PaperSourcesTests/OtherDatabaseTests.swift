import XCTest
import SearchModels
@testable import PaperSources

final class OtherDatabaseTests: XCTestCase {
    // MARK: OpenAlex

    func testOpenAlexRecord() async throws {
        let data = try fixture("openalex.json")
        let papers = try await databases { _ in Reply(body: data) }.openAlex("creatine", limit: 20)
        XCTAssertEqual(papers[0], PaperRecord(
            id: "oa:W1", title: "Creatine and kidneys", authors: ["Ann One"], journal: "J", year: 2020,
            doi: "10.1/abc", pmid: "55", url: "https://doi.org/10.1/ABC",
            abstract: "Creatine café was safe. Creatine", citationCount: 7, openAccess: true,
            openAccessURL: "https://j.example/1", scoreComponents: ["oa_retracted": 1]))
        XCTAssertEqual(papers[1].title, "Fallback")
        XCTAssertTrue(papers[1].isPreprint)
        XCTAssertNil(papers[1].abstract)
    }

    /// The address is for Unpaywall alone, and nothing names the app.
    func testNobodyElseIsToldWhoIsAsking() async throws {
        let databases = databases(contact: SourceContact(email: "contact@app.example")) { request in
            switch request.url!.lastPathComponent {
            case "efetch.fcgi": Reply(body: Data("<a/>".utf8))
            case "esearch.fcgi": .json(#"{"esearchresult":{"idlist":["1"]}}"#)
            default: .json("{}")
            }
        }
        _ = try await databases.pubMed("x", limit: 1)
        _ = try await databases.openAlex("x", limit: 1)
        _ = try await databases.openAlexCitations(dois: ["10.1/a"])
        _ = try await databases.semanticScholar("x", limit: 1)
        _ = try await databases.semanticScholarAbstracts(dois: ["10.1/a"])
        _ = await databases.unpaywall(doi: "10.1/a")
        XCTAssertEqual(StubServer.requests.count, 7)
        for request in StubServer.requests {
            let isUnpaywall = request.url!.host() == "api.unpaywall.org"
            XCTAssertEqual(request.url!.absoluteString.contains("app.example"), isUnpaywall)
            XCTAssertFalse(request.url!.absoluteString.contains("mailto"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "PaperSearch/1.0")
        }
    }

    func testCitationsAreAskedForFiftyAtATime() async throws {
        let data = try fixture("openalex.json")
        let found = try await databases { _ in Reply(body: data) }
            .openAlexCitations(dois: (0..<51).map { "10.1/\($0)" })
        XCTAssertEqual(StubServer.requests.count, 2)
        XCTAssertEqual(found, ["10.1/abc": CitationInfo(
            citationCount: 7, isRetracted: true, openAccess: true, openAccessURL: "https://j.example/1")])
    }

    func testTwoSpellingsOfAnAccentAreBothKept() throws {
        let index = try JSONValue(Data(#"{"caf\u00e9": [0], "cafe\u0301": [1]}"#.utf8))
        XCTAssertEqual(OpenAlex.abstract(from: index)?.unicodeScalars.count, 10)
    }

    func testAWholePaperInPlaceOfAnAbstractIsCut() throws {
        let work = try JSONValue(Data(#"{"abstract_inverted_index": {"\#(String(repeating: "a", count: 30_000))": [0]}}"#.utf8))
        XCTAssertEqual(OpenAlex.paper(work).abstract?.count, 20_000)
    }

    // MARK: Semantic Scholar

    func testSemanticScholarRecord() async throws {
        let paper = try await databases { _ in .json("""
            {"data": [{"paperId": "abc", "title": "T", "abstract": null, "venue": "", "year": 2020,
              "authors": [{"name": "Ann"}], "externalIds": {"DOI": "10.1/ABC", "PubMed": "9"},
              "citationCount": 4, "isOpenAccess": true, "openAccessPdf": {"url": "https://x.example"},
              "tldr": {"text": "Short &amp; <b>sweet</b>"}, "publicationTypes": ["CaseReport", "Review"]}]}
            """) }.semanticScholar("x", limit: 1)[0]
        XCTAssertEqual(paper, PaperRecord(
            id: "s2:abc", title: "T", authors: ["Ann"], year: 2020, doi: "10.1/abc", pmid: "9",
            url: "https://www.semanticscholar.org/paper/abc", studyType: .narrativeReview,
            citationCount: 4, openAccess: true, openAccessURL: "https://x.example", tldr: "Short & sweet"))
    }

    func testBatchAnswersAreMatchedByPosition() async throws {
        let found = try await databases { _ in
            .json(#"[{"abstract": "A"}, null, {"abstract": null, "tldr": null}, {"tldr": {"text": "T"}}]"#)
        }.semanticScholarAbstracts(dois: ["a", "b", "c", "d"])
        XCTAssertEqual(found, ["a": AbstractInfo(abstract: "A", tldr: nil),
                               "d": AbstractInfo(abstract: nil, tldr: "T")])
        XCTAssertEqual(StubServer.requests[0].httpMethod, "POST")
    }

    // MARK: Unpaywall

    func testEveryLocationIsCheckedForAPDF() async throws {
        let data = try fixture("unpaywall.json")
        let info = await databases(contact: SourceContact(email: "contact@app.example")) { _ in
            Reply(body: data)
        }.unpaywall(doi: "10.1/a (b)")
        XCTAssertEqual(info, OpenAccessInfo(isOpen: true, url: "https://repo.example/landing",
                                            pdfURL: "https://journal.example/1.pdf"))
        XCTAssertEqual(StubServer.requests[0].url!.absoluteString,
                       "https://api.unpaywall.org/v2/10.1/a%20%28b%29?email=contact%40app.example")
    }

    func testUnpaywallIsNotAskedWithoutAnAddress() async {
        let info = await databases(contact: SourceContact(email: " ")) { _ in .json("{}") }.unpaywall(doi: "10.1/a")
        XCTAssertNil(info)
        XCTAssertTrue(StubServer.requests.isEmpty)
    }

    func testUnpaywallFailuresAreQuiet() async {
        let contact = SourceContact(email: "contact@app.example")
        for reply in [Reply(status: 404), .json("not json")] {
            let info = await databases(contact: contact) { _ in reply }.unpaywall(doi: "10.1/a")
            XCTAssertNil(info)
        }
    }

    // MARK: Failing

    /// A search has to tell an outage from "no research found".
    func testOutagesAreErrorsNotEmptyResults() async {
        for ask in [{ try await $0.pubMed("x", limit: 1) }, { try await $0.openAlex("x", limit: 1) },
                    { try await $0.semanticScholar("x", limit: 1) }]
            as [@Sendable (LiveDatabases) async throws -> [PaperRecord]] {
            await assertThrows(.status(503)) { _ = try await ask(databases { _ in Reply(status: 503) }) }
            await assertThrows(.unreadable) { _ = try await ask(databases { _ in .json("<html>") }) }
        }
    }
}
