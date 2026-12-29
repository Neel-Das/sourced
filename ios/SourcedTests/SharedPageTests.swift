import XCTest
@testable import Sourced

final class SharedPageTests: XCTestCase {
    private func paper(_ id: String, title: String = "A trial", url: String? = "https://example.org/a") -> Paper {
        Paper(id: id, title: title, authors: ["Ann Lee", "Bo Ek"], journal: "BMJ", year: 2020,
              url: url, studyType: .rct, relevanceBlurb: "It helped.")
    }

    private func summary(_ claims: String, cited: [Paper]) throws -> SummaryResponse {
        let json = #"{"status":"ok","query":"q","claims":\#(claims),"caveats":["Small <b>trials</b>"],"conflicts_noted":false,"cited_papers":\#(String(decoding: try JSONEncoder().encode(cited), as: UTF8.self))}"#
        return try JSONDecoder().decode(SummaryResponse.self, from: Data(json.utf8))
    }

    func testNothingFromOutsideBecomesMarkup() {
        let page = SharedPage(question: "<script>alert(1)</script> & \"zinc\"", papers: [
            paper("1", title: "p < 0.05 <img src=x onerror=alert(1)>", url: "javascript:alert(1)"),
            paper("2", url: "https://example.org/?a=1&b=\"><script>"),
        ]).html
        XCTAssertFalse(page.contains("<script"))
        XCTAssertFalse(page.contains("<img"))
        XCTAssertFalse(page.contains("javascript:"))
        XCTAssertTrue(page.contains("p &lt; 0.05"))
    }

    func testClaimsLinkToThePapersTheyRestOn() throws {
        let (a, b, c) = (paper("1"), paper("2"), paper("3"))
        // Cited in another order than listed, one not listed, and one that doesn't exist.
        let found = try summary(#"[{"text":"X","citation_indexes":[1,2,9],"significance":"not_significant"}]"#,
                                cited: [b, c])
        let page = SharedPage(question: "q", papers: [a, b], summary: found).html
        XCTAssertTrue(page.contains(##"<p class="sources"><a href="#paper-2">Ann Lee et al. 2020</a><a href="#paper-3">Ann Lee et al. 2020</a></p>"##))
        XCTAssertTrue(page.contains(#"id="paper-3""#))
        XCTAssertTrue(page.contains("3 peer-reviewed papers"))
        XCTAssertTrue(page.contains("Not statistically significant"))
        XCTAssertTrue(page.contains("Small &lt;b&gt;trials"))
    }

    func testWithoutASynthesisItIsJustThePapers() {
        let page = SharedPage(question: "q", papers: [paper("1")]).html
        XCTAssertFalse(page.contains("What they found"))
        XCTAssertTrue(page.contains("1 peer-reviewed paper,"))
    }

    func testFileIsNamedAfterTheQuestion() throws {
        XCTAssertEqual(SharedPage(question: "is 5g/day of zinc ok?", papers: []).fileName,
                       "Is 5g day of zinc ok.html")
        XCTAssertEqual(SharedPage(question: "../..", papers: []).fileName, "Sourced.html")
        let long = SharedPage(question: String(repeating: "肌", count: 300), papers: [paper("1")])
        let file = try long.write()
        XCTAssertLessThan(file.lastPathComponent.utf8.count, 100)
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).hasPrefix("<!doctype html>"))
    }
}
