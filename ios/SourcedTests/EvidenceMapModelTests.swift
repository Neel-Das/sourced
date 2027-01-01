import Combine
import EvidenceMap
import XCTest
@testable import Sourced

/// Finding and reading every trial on a topic.
@MainActor
final class EvidenceMapModelTests: XCTestCase {
    private struct Broken: Error {}

    /// Gives set answers, noting what was asked and whether on the main thread.
    private actor Reader: TrialReader {
        private(set) var asked: [String] = []
        private let answers: [String: TrialReading]
        private let delay: Duration
        init(_ answers: [String: TrialReading] = [:], delay: Duration = .zero) {
            self.answers = answers
            self.delay = delay
        }

        func read(_ trial: Trial, topic: EvidenceTopic) async throws -> TrialReading {
            asked.append(trial.id)
            if delay > .zero { try await Task.sleep(for: delay) }
            guard trial.id != "broken" else { throw Broken() }
            return answers[trial.id] ?? TrialReading(result: .raised, confidence: 0.95)
        }
    }

    private func topic(_ higherIsBetter: Bool? = true) -> EvidenceTopic {
        EvidenceTopic(treatment: "magnesium", outcome: "sleep", treatmentWords: ["magnesium"],
                      outcomeWords: ["sleep"], higherIsBetter: higherIsBetter)
    }

    private func trial(_ id: String, _ people: Int? = nil) -> Trial {
        Trial(id: id, title: "Trial \(id)", participants: people)
    }

    private func model(_ trials: [Trial], _ reader: Reader) -> EvidenceMapModel {
        EvidenceMapModel(topic: topic(), find: { _ in (trials, true) }, reader: reader,
                         pin: { _, _, _ in
                             XCTAssertFalse(Thread.isMainThread)
                             return (PValue(.below, 0.05), "Quote.")
                         })
    }

    private func wait(until ready: () async -> Bool) async throws {
        for _ in 0..<500 {
            if await ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("timed out")
    }

    func testReadsLargestFirstAndUnsizedLast() async {
        let reader = Reader()
        let model = model([trial("a", 20), trial("b"), trial("c", 300), trial("d", 20), trial("e", 1)], reader)
        await model.start()
        let asked = await reader.asked
        XCTAssertEqual(asked, ["c", "a", "d", "e", "b"])
        XCTAssertEqual(model.findings.map(\.id), asked)
        XCTAssertEqual(model.state, .done)
        XCTAssertTrue(model.isPartial)
        XCTAssertEqual(model.findings.first?.pValue, PValue(.below, 0.05))
    }

    func testUnsureAnswersBecomeUnclear() async {
        let trials = [trial("low", 5), trial("exact", 4), trial("none", 3), trial("nan", 2)]
        func answers() -> Reader {
            Reader(["low": TrialReading(result: .lowered, confidence: 0.89),
                    "exact": TrialReading(result: .noDifference, confidence: 0.9),
                    "none": TrialReading(result: .notReported, confidence: 0.2),
                    "nan": TrialReading(result: .raised, confidence: .nan)])
        }
        let strict = model(trials, answers())
        await strict.start()
        XCTAssertEqual(strict.findings.map(\.reading.result), [.unclear, .noDifference, .notReported, .unclear])
        XCTAssertEqual(strict.findings[0].reading.confidence, 0.89)

        let loose = model(trials, answers())
        loose.threshold = 0.5
        await loose.start()
        XCTAssertEqual(loose.findings[0].reading.result, .lowered)
    }

    func testCancellingStopsAndStartingAgainCarriesOn() async throws {
        let reader = Reader(delay: .milliseconds(30))
        let model = model((1...12).map { trial("\($0)", 100 - $0) }, reader)
        let task = Task { await model.start() }
        try await wait { await reader.asked.count >= 3 }
        task.cancel()
        await task.value
        let asked = await reader.asked.count
        let kept = model.findings.count
        XCTAssertLessThan(asked, 12)
        XCTAssertGreaterThanOrEqual(kept, 2)
        XCTAssertEqual(model.state, .reading(done: kept, total: 12))

        try await Task.sleep(for: .milliseconds(120))
        let later = await reader.asked.count
        XCTAssertEqual(later, asked, "kept reading after it was cancelled")

        await model.start()
        XCTAssertEqual(model.findings.map(\.id), (1...12).map(String.init))
        XCTAssertEqual(model.state, .done)
    }

    func testFailingToFindSaysSoAndCanBeRetried() async {
        actor Tries { var count = 0; func next() -> Int { count += 1; return count } }
        let tries = Tries()
        let found = [trial("a", 10)]
        let model = EvidenceMapModel(topic: topic(), find: { _ in
            if await tries.next() == 1 { throw Broken() }
            return (found, false)
        }, reader: Reader(), pin: { _, _, _ in (nil, nil) })
        await model.start()
        guard case .failed(let message) = model.state else { return XCTFail("\(model.state)") }
        XCTAssertFalse(message.isEmpty)
        await model.start()
        XCTAssertEqual(model.state, .done)
        XCTAssertEqual(model.findings.count, 1)
    }

    func testOneUnreadableTrialIsKeptAsUnclear() async {
        let model = model([trial("broken", 50), trial("a", 10)], Reader())
        await model.start()
        XCTAssertEqual(model.state, .done)
        XCTAssertEqual(model.findings.map(\.reading.result), [.unclear, .raised])
    }

    func testFailsWhenNothingCouldBeRead() async {
        let model = model([trial("broken", 50)], Reader())
        await model.start()
        guard case .failed = model.state else { return XCTFail("\(model.state)") }
    }

    func testShowsFindingsInBatches() async {
        let model = model((1...200).map { trial("\($0)", 300 - $0) }, Reader())
        var updates = 0
        let watch = model.$findings.dropFirst().sink { _ in updates += 1 }
        let began = ContinuousClock.now
        await model.start()
        let fifths = (ContinuousClock.now - began) / Duration.milliseconds(200)
        XCTAssertEqual(model.findings.count, 200)
        XCTAssertLessThanOrEqual(Double(updates), fifths + 2)
        watch.cancel()
    }

    // MARK: Plot and words

    private func finding(_ id: String, _ result: TrialResult, _ p: PValue?, people: Int? = 50) -> TrialFinding {
        TrialFinding(trial: trial(id, people), reading: TrialReading(result: result, confidence: 1), pValue: p)
    }

    private func layout(_ findings: [TrialFinding], _ topic: EvidenceTopic) -> AlbatrossLayout {
        AlbatrossLayout(findings: findings, topic: topic, sizes: [10, 1000], width: 300, height: 200)
    }

    func testBetterIsAlwaysOnTheRight() {
        let lowered = finding("a", .lowered, PValue(.equal, 0.01))
        XCTAssertGreaterThan(layout([lowered], topic(false)).dots[0].center.x, 150)
        XCTAssertLessThan(layout([lowered], topic(true)).dots[0].center.x, 150)
        XCTAssertLessThan(layout([lowered], topic(nil)).dots[0].center.x, 150)
        XCTAssertEqual(lowered.resultWords(topic(false)), "Better: less sleep")
        XCTAssertEqual(lowered.resultWords(topic(nil)), "Less sleep")
    }

    func testOnlyExactPValuesSetTheStrength() {
        let dots = layout([finding("a", .raised, PValue(.below, 0.0001), people: 20),
                           finding("b", .raised, nil, people: 800),
                           finding("c", .raised, PValue(.equal, 0.001), people: 100),
                           finding("d", .raised, PValue(.equal, 0), people: nil),
                           finding("e", .unclear, PValue(.equal, 0.01))], topic()).dots
        XCTAssertEqual(dots.map(\.isExact), [false, false, true, true])
        XCTAssertEqual(dots[0].center.x, dots[1].center.x)
        XCTAssertGreaterThan(dots[2].center.x, dots[0].center.x)
        XCTAssertLessThanOrEqual(dots[3].center.x, 300)
        XCTAssertGreaterThan(dots[3].center.y, 200, "no size belongs in the strip")
    }

    func testInexactDotsNeverMoveOutwards() {
        let same = (1...6).map { finding("\($0)", .raised, PValue(.below, 0.05)) }
        let plot = layout(same + [finding("x", .raised, PValue(.equal, 0.04))], topic())
        let line = plot.x(AlbatrossLayout.line)
        XCTAssertTrue(plot.dots.prefix(6).allSatisfy { $0.center.x <= line && $0.center.x > plot.x(0) })
        XCTAssertGreaterThan(plot.dots[6].center.x, line)
    }

    func testPValuesReadAsPrinted() {
        XCTAssertEqual(PValue(.below, 0.05).words, "p < 0.05")
        XCTAssertEqual(PValue(.equal, 0.00001).words, "p = 0.00001")
        XCTAssertNil(trial("sample-1").page)
        XCTAssertEqual(trial("123").page?.absoluteString, "https://pubmed.ncbi.nlm.nih.gov/123/")
    }
}
