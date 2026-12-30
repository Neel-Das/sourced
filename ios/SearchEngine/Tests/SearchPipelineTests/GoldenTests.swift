import Foundation
import SearchModels
import XCTest
@testable import SearchPipeline

/// Every answer here was recorded from the Python server by
/// Fixtures/make_goldens.py. Set SOURCED_GOLDENS to a folder to check others.
final class GoldenTests: XCTestCase {
    private struct Reading: Decodable {
        var question, broadened, fold, normalized, quoted: String
        var queries: [String]
        var concepts, content: [[String]]
    }
    private struct Cleaning: Decodable { var text: String; var clean, error: String? }
    private struct ModelAnswer: Decodable { var question: String; var answer, expected: SearchTerms }
    private struct Questions: Decodable {
        var readings: [Reading]
        var cleaning: [Cleaning]
        var model: [ModelAnswer]
    }

    func testQuestionsAreReadTheSame() throws {
        let golden = try load("questions", as: Questions.self)
        XCTAssertGreaterThan(golden.readings.count, 60)
        for reading in golden.readings {
            let question = reading.question
            let terms = lexiconTerms(for: question)
            assertSame(terms.queries, reading.queries, question)
            assertSame(terms.broadened, reading.broadened, question)
            assertSame(terms.concepts, reading.concepts, question)
            assertSame(question.folded, reading.fold, question)
            assertSame(question.normalizedQuery, reading.normalized, question)
            assertSame(conceptsToScore(question, []), reading.content, question)
            assertSame(question.encodedForQuery, reading.quoted, question)
        }
    }

    func testQuestionsAreCleanedTheSame() throws {
        for golden in try load("questions", as: Questions.self).cleaning {
            do {
                assertSame(try cleanedQuestion(golden.text), golden.clean ?? "an error", golden.text)
            } catch {
                XCTAssertEqual(error.localizedDescription, golden.error, golden.text)
            }
        }
    }

    func testModelAnswersAreTidiedTheSame() throws {
        for golden in try load("questions", as: Questions.self).model {
            let terms = tidied(golden.answer, for: golden.question) ?? lexiconTerms(for: golden.question)
            assertSame(terms.queries, golden.expected.queries, golden.question)
            assertSame(terms.broadened, golden.expected.broadened, golden.question)
            assertSame(terms.concepts, golden.expected.concepts, golden.question)
        }
    }

    func testStudiesAreClassifiedTheSame() throws {
        struct Study: Decodable { var title, abstract: String; var types: [String]; var expected: StudyKind }
        for study in try load("studies", as: [Study].self) {
            XCTAssertEqual(classifyStudy(title: study.title, abstract: study.abstract, publicationTypes: study.types),
                           study.expected, "\(study)")
        }
    }

    func testMarkupIsCleanedTheSame() throws {
        struct Markup: Decodable { var text, unescaped, clean: String }
        for markup in try load("markup", as: [Markup].self) {
            assertSame(unescapedHTML(markup.text), markup.unescaped, String(markup.text.prefix(80)))
            assertSame(cleanedText(markup.text), markup.clean, String(markup.text.prefix(80)))
        }
    }

    func testNumbersComeOutTheSame() throws {
        struct Numbers: Decodable { var rounding: [[Double]]; var scores: [[Double?]]; var sentences: [[String?]] }
        let golden = try load("numbers", as: Numbers.self)
        for row in golden.rounding {
            XCTAssertEqual(row[0].rounded(places: 3), row[1], "\(row[0])")
            XCTAssertEqual(row[0].rounded(places: 4), row[2], "\(row[0])")
        }
        for row in golden.scores {
            let year = row[1].map { Int($0) }
            XCTAssertEqual(citationImpactScore(row[0].map { Int($0) }, year: year, currentYear: 2026),
                           try XCTUnwrap(row[2]), accuracy: 1e-9)
            XCTAssertEqual(recencyScore(year, currentYear: 2026), try XCTUnwrap(row[3]), accuracy: 1e-9)
        }
        for row in golden.sentences {
            assertSame(firstSentence(row[0]) ?? "nil", row[1] ?? "nil", row[0] ?? "nil")
        }
    }

    // MARK: Whole searches

    private struct Citation: Decodable {
        var citation_count: Int?
        var is_retracted, open_access: Bool
        var open_access_url: String?
    }
    private struct Abstract: Decodable { var abstract, tldr: String? }
    private struct FreeCopy: Decodable { var is_oa: Bool; var oa_url, pdf_url: String? }
    private struct Search: Decodable {
        var question: String
        var model: SearchTerms?
        var pubmed, openalex: [String: [PaperRecord]?]
        var s2, by_pmid: [PaperRecord]?
        var citations: [String: Citation]?
        var abstracts: [String: Abstract]?
        var unpaywall: [String: FreeCopy]
        var calls: [String]
        var kept: Bool

        var databases: ScriptedDatabases {
            ScriptedDatabases(
                pubMed: pubmed, openAlex: openalex, semanticScholar: s2,
                citations: citations?.mapValues {
                    CitationInfo(citationCount: $0.citation_count, isRetracted: $0.is_retracted,
                                 openAccess: $0.open_access, openAccessURL: $0.open_access_url)
                },
                abstracts: abstracts?.mapValues { AbstractInfo(abstract: $0.abstract, tldr: $0.tldr) },
                byPMID: by_pmid,
                freeCopies: unpaywall.mapValues { OpenAccessInfo(isOpen: $0.is_oa, url: $0.oa_url, pdfURL: $0.pdf_url) })
        }
    }

    func testSearchesAnswerTheSame() async throws {
        struct Searches: Decodable { var year: Int; var cases: [Search] }
        let data = try data("searches")
        let golden = try JSONDecoder().decode(Searches.self, from: data)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let expected = try XCTUnwrap(raw["cases"] as? [[String: Any]])
        XCTAssertEqual(golden.cases.count, expected.count)

        for (index, search) in golden.cases.enumerated() {
            let databases = search.databases
            let engine = SearchEngine(databases: databases, termWriter: ScriptedWriter(answer: search.model)) { golden.year }
            var response: Any = NSNull()
            do {
                let result = try await engine.search(search.question)
                response = try JSONSerialization.jsonObject(with: JSONEncoder().encode(result))
            } catch SearchError.databasesUnavailable {}

            if let difference = difference(response, expected[index]["response"] ?? NSNull(), at: "response") {
                XCTFail("Search \(index), \(search.question): \(difference)")
            }
            let calls = await databases.calls
            XCTAssertEqual(calls.sorted { $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) },
                           search.calls, "Search \(index)")
            let kept = await !engine.recent.questions.isEmpty
            XCTAssertEqual(kept, search.kept, "Search \(index)")
        }
    }

    // MARK: Helpers

    private func data(_ name: String) throws -> Data {
        let folder = ProcessInfo.processInfo.environment["SOURCED_GOLDENS"].map { URL(filePath: $0) }
            ?? Bundle.module.resourceURL!.appending(path: "Fixtures")
        return try Data(contentsOf: folder.appending(path: name + ".json"))
    }

    private func load<Value: Decodable>(_ name: String, as type: Value.Type) throws -> Value {
        try JSONDecoder().decode(type, from: data(name))
    }

    /// By bytes, since Swift calls two spellings of "é" equal.
    private func assertSame(_ found: String, _ expected: String, _ about: String, line: UInt = #line) {
        XCTAssertTrue(found.utf8.elementsEqual(expected.utf8), "\(about): \(found) is not \(expected)", line: line)
    }
    private func assertSame(_ found: [String], _ expected: [String], _ about: String, line: UInt = #line) {
        XCTAssertEqual(found.map { Array($0.utf8) }, expected.map { Array($0.utf8) },
                       "\(about): \(found) is not \(expected)", line: line)
    }
    private func assertSame(_ found: [[String]], _ expected: [[String]], _ about: String, line: UInt = #line) {
        XCTAssertEqual(found.map { $0.map { Array($0.utf8) } }, expected.map { $0.map { Array($0.utf8) } },
                       "\(about): \(found) is not \(expected)", line: line)
    }

    /// The first place two pieces of JSON differ, or nil. A missing field
    /// differs from a null one.
    private func difference(_ found: Any, _ expected: Any, at path: String) -> String? {
        switch (found, expected) {
        case let (found as [String: Any], expected as [String: Any]):
            if Set(found.keys) != Set(expected.keys) { return "\(path) has \(found.keys.sorted())" }
            return found.keys.sorted().lazy
                .compactMap { self.difference(found[$0]!, expected[$0]!, at: "\(path).\($0)") }.first
        case let (found as [Any], expected as [Any]):
            if found.count != expected.count { return "\(path) has \(found.count), not \(expected.count)" }
            return found.indices.lazy
                .compactMap { self.difference(found[$0], expected[$0], at: "\(path)[\($0)]") }.first
        case let (found as String, expected as String):
            return found.utf8.elementsEqual(expected.utf8) ? nil : "\(path) is \(found), not \(expected)"
        case let (found as NSNumber, expected as NSNumber):
            return abs(found.doubleValue - expected.doubleValue) <= 1e-9 ? nil : "\(path) is \(found), not \(expected)"
        case (is NSNull, is NSNull):
            return nil
        default:
            return "\(path) is \(found), not \(expected)"
        }
    }
}
