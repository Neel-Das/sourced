import XCTest
import SearchModels
@testable import PaperSources

final class EuropePMCTests: XCTestCase {
    private func sections() throws -> [PaperSection] { try EuropePMC.sections(in: fixture("article.xml")) }

    func testOnlyThePapersOwnWorkIsRead() throws {
        XCTAssertEqual(try sections().map(\.title), ["Materials and Methods", "Results", "Conclusions"])
    }

    func testTablesAreDropped() throws {
        let results = try sections()[1].text
        XCTAssertTrue(results.contains("4.2 kg"))
        XCTAssertFalse(results.contains("table numbers"))
    }

    func testConclusionsOutrankMethodsWhenSpaceIsShort() throws {
        let packed = try assemble(sections(), limit: 260)
        XCTAssertTrue(packed.contains("Conclusions"))
        XCTAssertFalse(packed.contains("Materials and Methods"))
    }

    func testSectionsKeepThePapersOrder() throws {
        let titles = try assemble(sections(), limit: 10_000).components(separatedBy: "\n\n")
            .map { $0.prefix { $0 != ":" } }
        XCTAssertEqual(titles, ["Materials and Methods", "Results", "Conclusions"])
    }

    func testTheFirstSectionThatDoesNotFitIsCutAtAWord() {
        let section = PaperSection(rank: 1, title: "Conclusion", text: String(repeating: "word ", count: 200))
        let packed = assemble([section, PaperSection(rank: 4, title: "Methods", text: "Short.")], limit: 400)
        XCTAssertTrue(packed.hasSuffix("word…"))
        XCTAssertLessThanOrEqual(packed.count, 400)
    }

    func testUnreadableXMLYieldsNothing() {
        XCTAssertEqual(EuropePMC.sections(in: Data("<not xml".utf8)), [])
    }

    private func openCopy(_ hit: String, pmid: String? = "12345678", doi: String? = nil) async throws -> String? {
        let session = StubServer.session { _ in .json(#"{"resultList": {"result": [\#(hit)]}}"#) }
        return try await EuropePMC(http: HTTPClient(session: session, timeout: 5)).openCopy(pmid: pmid, doi: doi)
    }

    func testADifferentPaperIsRejected() async throws {
        let hit = #"{"pmid": "99999999", "doi": "10.1/x", "pmcid": "PMC1", "inEPMC": "Y", "isOpenAccess": "Y"}"#
        let wrong = try await openCopy(hit)
        XCTAssertNil(wrong)
        let byDOI = try await openCopy(hit, doi: "10.1/X")
        XCTAssertEqual(byDOI, "PMC1")
        XCTAssertTrue(StubServer.requests[1].url!.query(percentEncoded: false)!.contains("DOI:\"10.1/X\""))
    }

    func testAClosedPaperIsNotFetched() async throws {
        let closed = try await openCopy(
            #"{"pmid": "12345678", "pmcid": "PMC1", "inEPMC": "Y", "isOpenAccess": "N"}"#)
        XCTAssertNil(closed)
    }
}

final class OpenAccessPDFTests: XCTestCase {
    private func sections() throws -> [PaperSection] {
        try OpenAccessPDF.sections(in: String(decoding: fixture("paper.txt"), as: UTF8.self))
    }

    func testHeadingsAreFoundAndOtherPeoplesWorkLeftOut() throws {
        XCTAssertEqual(try sections().map(\.title), ["Methods", "Results", "Conclusion"])
    }

    func testSplitWordsAreRejoinedAndCompoundsKept() throws {
        XCTAssertTrue(try sections()[1].text.contains("anthropometric"))
        XCTAssertTrue(try sections()[0].text.contains("double-blind"))
        XCTAssertEqual(dehyphenated("het - \nerogeneous, anthro- pometric, Sjögren-\nBerg"),
                       "heterogeneous, anthropometric, Sjögren-\nBerg")
    }

    func testASentenceAboutResultsIsNotAHeading() {
        let text = "3. Discussion:\nOur results show an effect that was large and clear, "
            + "and the conclusion we draw from these results is set out at "
            + "sufficient length here to count as a real section body.\n"
        XCTAssertEqual(OpenAccessPDF.sections(in: text).map(\.title), ["Discussion"])
    }

    // MARK: Real PDFs

    /// Draws lines of text at points on pages.
    private func pdf(pages: [[(String, CGFloat, CGFloat)]]) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 600, height: 800)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        let font = CTFontCreateWithName("Helvetica" as CFString, 10, nil)
        for page in pages {
            context.beginPDFPage(nil)
            for (text, x, y) in page {
                context.textPosition = CGPoint(x: x, y: y)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
                    string: text, attributes: [.init(kCTFontAttributeName as String): font])), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    func testHeadingsSideBySideKeepTheirOwnColumns() async {
        func column(_ text: String, x: CGFloat) -> [(String, CGFloat, CGFloat)] {
            (0..<5).map { ("\(text) \($0)", x, 680 - CGFloat($0) * 14) }
        }
        let finding = "The drug improved grip strength in adults", thanks = "The authors thank the staff of the clinic"
        for (left, right) in [(("Conclusions", finding), ("Acknowledgments", thanks)),
                              (("Funding", thanks), ("5. Conclusions", finding))] {
            let text = await OpenAccessPDF.text(of: pdf(pages: [
                [("An opening line.", 50, 730), (left.0, 50, 700), (right.0, 320, 700)]
                    + column(left.1, x: 50) + column(right.1, x: 320),
            ]))
            let sections = OpenAccessPDF.sections(in: text)
            XCTAssertEqual(sections.map(\.title), ["Conclusions"], text)
            XCTAssertEqual(sections.first?.text, (0..<5).map { "\(finding) \($0)" }.joined(separator: " "))
            XCTAssertTrue(text.hasPrefix("An opening line."))
        }
    }

    func testReadingStopsAtSixtyPages() async {
        let text = await OpenAccessPDF.text(of: pdf(pages: (1...62).map { [("Page number \($0).", 50, 700)] }))
        XCTAssertTrue(text.contains("number 60."))
        XCTAssertFalse(text.contains("number 61."))
    }

    func testAMalformedPDFIsEmpty() async {
        let text = await OpenAccessPDF.text(of: Data("%PDF-1.7 rest".utf8))
        XCTAssertEqual(text, "")
    }

    // MARK: Where a link may lead

    func testPrivateAddressesAreRefused() async {
        for address in ["http://127.0.0.1/x.pdf", "http://169.254.169.254/latest", "http://10.0.0.8/",
                        "http://192.168.1.1/", "http://172.20.0.1/", "http://100.64.0.1/",
                        "http://[::1]/x.pdf", "http://[::ffff:127.0.0.1]/", "http://[fe80::1]/",
                        "http://[fd00::1]/", "http://[64:ff9b::a00:1]/", "http://0.0.0.0/",
                        "http://localhost/", "file:///etc/passwd", "ftp://93.184.216.34/x.pdf"] {
            let isPublic = await isPublicAddress(URL(string: address)!)
            XCTAssertFalse(isPublic, address)
        }
    }

    func testPublicAddressesAreAllowed() async {
        for address in ["https://93.184.216.34/x.pdf", "https://[2606:4700::1111]/", "https://[64:ff9b::5db8:d822]/"] {
            let isPublic = await isPublicAddress(URL(string: address)!)
            XCTAssertTrue(isPublic, address)
        }
    }

    /// Names resolve without a network: anything "internal" is private.
    private func reader(largestFile: Int = OpenAccessPDF.largestFile,
                        _ answer: @escaping (URLRequest) throws -> Reply) -> OpenAccessPDF {
        OpenAccessPDF(http: HTTPClient(session: StubServer.session(answer), timeout: 5),
                      largestFile: largestFile) { $0.host()?.contains("internal") == false }
    }

    func testARedirectIntoTheNetworkIsNotFollowed() async throws {
        let data = try await reader { _ in Reply(status: 302, headers: ["Location": "http://db.internal/x.pdf"]) }
            .download(URL(string: "https://journal.org/x.pdf")!)
        XCTAssertNil(data)
        XCTAssertEqual(StubServer.requests.map { $0.url!.host() }, ["journal.org"])
    }

    func testAnOrdinaryRedirectWorks() async throws {
        let data = try await reader { request in
            request.url!.path == "/x" ? Reply(status: 302, headers: ["Location": "/x.pdf"])
                : Reply(body: Data("%PDF-1.7 rest".utf8))
        }.download(URL(string: "https://journal.org/x")!)
        XCTAssertEqual(data, Data("%PDF-1.7 rest".utf8))
    }

    func testEndlessRedirectsAndOversizedFilesGiveUp() async throws {
        let small = reader(largestFile: 10) { request in
            request.url!.path == "/loop" ? Reply(status: 302, headers: ["Location": "/loop"])
                : Reply(body: Data("%PDF".utf8) + Data(count: 50))
        }
        let loop = try await small.download(URL(string: "https://journal.org/loop")!)
        XCTAssertNil(loop)
        XCTAssertEqual(StubServer.requests.count, 6)
        let big = try await small.download(URL(string: "https://journal.org/big")!)
        XCTAssertNil(big)
    }

    func testAHoldingPageIsNotAPaper() async throws {
        let html = Reply(headers: ["Content-Type": "text/html"], body: Data("<html>Just a moment…</html>".utf8))
        let data = try await reader { _ in html }.download(URL(string: "https://example.org/paper.pdf")!)
        XCTAssertNil(data)
        XCTAssertFalse(OpenAccessPDF.looksLikePDF(Data("%PDF-1.7".utf8), type: "text/HTML"))
        XCTAssertTrue(OpenAccessPDF.looksLikePDF(Data("\r\n%PDF-1.7".utf8), type: "application/pdf"))
    }
}

final class PaperTextReaderTests: XCTestCase {
    private let deposited = #"{"resultList": {"result": [{"pmid": "1", "pmcid": "PMC1", "inEPMC": "Y", "isOpenAccess": "Y"}]}}"#

    private func read(_ paper: PaperRecord, contact: SourceContact = SourceContact(),
                      _ answer: @escaping (URLRequest) throws -> Reply) async -> String? {
        var reader = PaperTextReader(session: StubServer.session(answer), contact: contact)
        reader.isPublic = { _ in true }
        return await reader.fullText(for: paper)
    }

    func testEuropePMCComesFirst() async throws {
        let xml = try fixture("article.xml"), deposited = deposited
        let paper = PaperRecord(id: "1", title: "T", pmid: "1", openAccessPDFURL: "https://j.example/1.pdf")
        let text = await read(paper) { $0.url!.path.hasSuffix("fullTextXML") ? Reply(body: xml) : .json(deposited) }
        XCTAssertTrue(text?.contains("4.2 kg") == true)
        XCTAssertFalse(StubServer.requests.contains { $0.url!.host() == "j.example" })
    }

    func testThePDFIsLookedForNext() async throws {
        let unpaywall = try fixture("unpaywall.json")
        let paper = PaperRecord(id: "1", title: "T", doi: "10.1/a")
        let text = await read(paper, contact: SourceContact(email: "contact@app.example")) { request in
            switch request.url!.host() {
            // Europe PMC being down is no reason to give up.
            case "www.ebi.ac.uk": throw URLError(.timedOut)
            case "api.unpaywall.org": return Reply(body: unpaywall)
            default: return Reply(status: 403)
            }
        }
        XCTAssertNil(text)
        XCTAssertEqual(StubServer.requests.last?.url?.absoluteString, "https://journal.example/1.pdf")
    }

    func testNoOpenCopyIsNotAnError() async {
        let text = await read(PaperRecord(id: "1", title: "T")) { _ in Reply() }
        XCTAssertNil(text)
        XCTAssertTrue(StubServer.requests.isEmpty)
    }
}
