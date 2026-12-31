import SearchModels
import XCTest
@testable import PaperWriting

/// Every answer here was recorded from the Python server by
/// Fixtures/make_goldens.py. Set SOURCED_WRITING_GOLDENS to a folder to check others.
final class GoldenTests: XCTestCase {
    private struct Claimed: Decodable { var text: String; var reading: [Bool]; var tags: [Significance] }

    func testClaimsAreReadTheSame() throws {
        let golden = try JSONDecoder().decode([Claimed].self, from: load("claims"))
        XCTAssertGreaterThan(golden.count, 500)
        let tags: [Significance] = [.significant, .notSignificant, .mixed, .notReported]
        for claim in golden {
            let read = Reading(of: claim.text)
            XCTAssertEqual([read.significant, read.null, read.contradicts, read.bareEffect, read.softNull],
                           claim.reading, claim.text)
            XCTAssertEqual(tags.map { checkedSignificance(claim.text, $0) }, claim.tags, claim.text)
        }
    }

    func testAnswersAreCheckedTheSame() throws {
        let golden = try XCTUnwrap(JSONSerialization.jsonObject(with: load("answers")) as? [[String: Any]])
        XCTAssertGreaterThan(golden.count, 500)
        var disputed = 0
        for expected in golden {
            let papers = try XCTUnwrap(expected["abstracts"] as? [Any]).enumerated().map {
                PaperRecord(id: "\($0)", title: "T", abstract: $1 as? String)
            }
            let answer = try JSONSerialization.data(withJSONObject: expected["answer"]!)
            let found = checkedSynthesis(answer, papers: papers)
            let claims = try JSONDecoder().decode([Claim].self, from: JSONSerialization.data(withJSONObject: expected["claims"]!))
            let about = String(decoding: answer, as: UTF8.self)
            XCTAssertEqual(found.claims, claims, about)
            XCTAssertEqual(found.caveats, expected["caveats"] as? [String], about)
            XCTAssertEqual(found.hasConflicts, expected["conflicts"] as? Bool, about)
            if found.caveats.contains(where: { $0.contains("paper's abstract") }) { disputed += 1 }
        }
        XCTAssertGreaterThan(disputed, 5, "the abstracts were never needed")
    }

    private struct Rules: Decodable { var system, schema: String; var max_tokens: Int }
    private struct Synthesized: Decodable { var papers: [PaperRecord]; var prompt: String }
    private struct Restated: Decodable { var paper: PaperRecord; var full_text, prompt: String? }
    private struct Prompts: Decodable {
        var synthesis, breakdown: Rules
        var syntheses: [Synthesized]
        var breakdowns: [Restated]
    }

    func testPromptsAreTheSame() throws {
        let golden = try JSONDecoder().decode(Prompts.self, from: load("prompts"))
        for expected in golden.syntheses {
            let prompt = synthesisPrompt(question: "does it help?", papers: expected.papers)
            XCTAssertEqual(prompt.user, expected.prompt)
            assertSame(prompt, golden.synthesis)
        }
        for expected in golden.breakdowns {
            let prompt = breakdownPrompt(for: expected.paper, fullText: expected.full_text)
            XCTAssertEqual(prompt?.user, expected.prompt, expected.paper.title)
            if let prompt { assertSame(prompt, golden.breakdown) }
        }
    }

    private func assertSame(_ prompt: WritingPrompt, _ rules: Rules, line: UInt = #line) {
        XCTAssertEqual(prompt.system, rules.system, line: line)
        XCTAssertEqual(prompt.maxTokens, rules.max_tokens, line: line)
        // The order of the fields matters, the spacing between them doesn't.
        let packed = prompt.schema.replacingOccurrences(of: #"\n\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\": ", with: "\":")
        XCTAssertEqual(packed, rules.schema, line: line)
    }

    func testHostileTextIsReadQuickly() {
        for piece in ["(", "[", "p = ", "no ", "but ", "p = 0.01 (", "9", ", and no ", "p=1e-9", "significant ", "\u{2014}"] {
            let start = ContinuousClock.now
            for size in [2_900, 200_000] {
                _ = checkedSignificance("p = 1 x 10-" + String(repeating: piece, count: (size - 11) / piece.count), .mixed)
            }
            XCTAssertLessThan(ContinuousClock.now - start, .seconds(3), piece)
        }
    }

    func testNonsenseIsNotAnAnswer() {
        for answer in ["", "[]", "null", "{\"claims\": 1}"] {
            XCTAssertEqual(checkedSynthesis(Data(answer.utf8), papers: []), Synthesis(claims: [], hasConflicts: false, caveats: []))
            XCTAssertEqual(checkedBreakdown(Data(answer.utf8)), Breakdown(verdict: "", design: "", purpose: ""))
        }
        XCTAssertEqual(checkedBreakdown(Data(#"{"verdict":" It helped. ","design":null,"purpose":3}"#.utf8)),
                       Breakdown(verdict: "It helped.", design: "", purpose: ""))
    }

    private func load(_ name: String) throws -> Data {
        let folder = ProcessInfo.processInfo.environment["SOURCED_WRITING_GOLDENS"].map { URL(filePath: $0) }
            ?? Bundle.module.resourceURL!.appending(path: "Fixtures")
        return try Data(contentsOf: folder.appending(path: name + ".json"))
    }
}
