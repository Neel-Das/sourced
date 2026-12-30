import XCTest
@testable import Sourced

final class CollegeLibraryTests: XCTestCase {
    private func paper(doi: String?, free: Bool = false) -> Paper {
        Paper(id: "1", title: "T", doi: doi, url: "https://pubmed.ncbi.nlm.nih.gov/1/", openAccess: free)
    }

    private func link(_ template: String, _ doi: String) -> String? {
        CollegeLibrary(name: "C", template: template).link(to: paper(doi: doi))?.absoluteString
    }

    func testLinksGoToTheDOIThroughTheLibrary() {
        XCTAssertEqual(link("https://proxy.c.edu/login?url=$@", "10.1016/s0140-6736(05)61511-5"),
                       "https://proxy.c.edu/login?url=https://doi.org/10.1016/s0140-6736(05)61511-5")
        // Takes one encoded value.
        XCTAssertEqual(link("https://proxy.c.edu/login?qurl=$@", "10.1/a"),
                       "https://proxy.c.edu/login?qurl=https%3A%2F%2Fdoi.org%2F10.1%2Fa")
        XCTAssertEqual(link("https://go.openathens.net/redirector/c.edu?url=$@", "10.1/a"),
                       "https://go.openathens.net/redirector/c.edu?url=https%3A%2F%2Fdoi.org%2F10.1%2Fa")
    }

    func testAwkwardDOIsCannotChangeTheLink() {
        XCTAssertEqual(link("https://p.c.edu/login?url=$@", "10.1002/(sici)1<1::aid>3.0.co;2-#&x=?"),
                       "https://p.c.edu/login?url=https://doi.org/10.1002/(sici)1%3C1::aid%3E3.0.co;2-%23%26x%3D%3F")
    }

    func testOnlyOfferedWhenItCouldHelp() {
        XCTAssertTrue(paper(doi: "10.1/a").needsLibrary)
        XCTAssertFalse(paper(doi: "10.1/a", free: true).needsLibrary)
        XCTAssertFalse(paper(doi: nil).needsLibrary)
        XCTAssertFalse(paper(doi: "javascript:alert(1)").needsLibrary)
    }

    func testPastedLinks() {
        XCTAssertEqual(CollegeLibrary(pasted: " https://proxy.c.edu/login?url=https://www.jstor.org/?a=1 ")?.template,
                       "https://proxy.c.edu/login?url=$@")
        XCTAssertEqual(CollegeLibrary(pasted: "https://p.c.edu/login?auth=x&qurl=https%3A%2F%2Fa.org")?.template,
                       "https://p.c.edu/login?auth=x&qurl=$@")
        for wrong in ["", "https://www.jstor.org", "proxy.c.edu/login?url=x", "javascript:x?url=1",
                      "https://localhost/login?url=x", "https://c.edu@evil.example/login?url=x"] {
            XCTAssertNil(CollegeLibrary(pasted: wrong), wrong)
        }
    }

    func testEveryListedLibraryMakesALink() {
        let all = CollegeLibrary.all
        XCTAssertGreaterThan(all.count, 500)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "two rows would share an id")
        for library in all {
            XCTAssertEqual(library.template.components(separatedBy: "$@").count, 2, library.name)
            XCTAssertTrue(library.host.contains("."), library.name)
            XCTAssertEqual(library.link(to: paper(doi: "10.1/a"))?.host(), library.host, library.name)
        }
    }

    func testSearchFindsNamesAndAddresses() {
        let some = [CollegeLibrary(name: "Mitchell College", template: "https://p.mitchell.edu/login?url=$@"),
                    CollegeLibrary(name: "Massachusetts Institute of Technology", template: "https://libproxy.mit.edu/login?url=$@"),
                    CollegeLibrary(name: "Université de Montréal", template: "https://p.umontreal.ca/login?url=$@")]
        XCTAssertEqual(CollegeLibrary.matching("MIT", in: some).map(\.host), ["libproxy.mit.edu", "p.mitchell.edu"])
        XCTAssertEqual(CollegeLibrary.matching("montreal univ", in: some).count, 1)
        XCTAssertEqual(CollegeLibrary.matching(" ", in: some).count, 3)
        XCTAssertTrue(CollegeLibrary.matching("zzz", in: some).isEmpty)
    }

    @MainActor func testChoiceIsRemembered() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "library-test"))
        defer { defaults.removePersistentDomain(forName: "library-test") }
        let library = CollegeLibrary(name: "C", template: "https://p.c.edu/login?url=$@")
        Preferences(defaults: defaults).library = library
        XCTAssertEqual(Preferences(defaults: defaults).library, library)
        Preferences(defaults: defaults).library = nil
        XCTAssertNil(Preferences(defaults: defaults).library)
    }
}
