import PaperWriting
import XCTest
@testable import Sourced

/// The device's own AI: what it reads first, and what it does when it can't.
@MainActor
final class OnDeviceReaderTests: XCTestCase {
    /// Answers each prompt, noting which paper it was about and in what order.
    private actor Model {
        private(set) var asked: [String] = []
        private let answer: String
        private let delay: Duration
        init(_ answer: String = "This trial looked at strength.", delay: Duration = .zero) {
            self.answer = answer
            self.delay = delay
        }

        func write(_ prompt: ShortPrompt) async throws -> String {
            asked.append(String(prompt.user.firstMatch(of: /Paper \d+/)?.output ?? "?"))
            if delay > .zero { try await Task.sleep(for: delay) }
            return answer
        }
    }

    private let library = Library(folder: .temporaryDirectory.appending(path: UUID().uuidString), starter: nil)
    private var defaults: UserDefaults!
    private let suite = "OnDeviceReaderTests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        defaults.set(true, forKey: "ai.installed")
    }

    private func reader(_ model: Model, _ status: OnDeviceReader.Status = .ready) -> OnDeviceReader {
        OnDeviceReader(library: library, status: { status }) { prompt, _ in try await model.write(prompt) }
    }

    private func paper(_ n: Int) -> Paper {
        Paper(id: "p\(n)", title: "Paper \(n)", abstract: "Strength was measured in a trial.")
    }

    private func page(_ device: OnDeviceReader) -> ExplanationViewModel {
        ExplanationViewModel(library: library, account: AIAccount(store: MemoryCredentialStore(), defaults: defaults), device: device)
    }

    func testReadingAheadSavesTheFirstFew() async {
        let model = Model()
        await reader(model).readAhead((1...8).map(paper))
        let asked = await model.asked
        let first = (1...OnDeviceReader.headStart).map { "Paper \($0)" }
        XCTAssertEqual(asked, first + first, "every verdict comes before any design")
        XCTAssertNotNil(library.explanation(for: "p5"))
        XCTAssertNil(library.explanation(for: "p6"))
    }

    func testAnOpenedPaperGoesFirst() async throws {
        let model = Model(delay: .seconds(0.3))
        let device = reader(model)
        let ahead = Task { await device.readAhead((1...3).map(paper)) }
        try await Task.sleep(for: .seconds(0.1))
        let opened = page(device)
        await opened.load(paper: paper(9))
        guard case .loaded(let explanation) = opened.state else { return XCTFail("\(opened.state)") }
        XCTAssertEqual(explanation.isOnDevice, true)
        let asked = await model.asked
        XCTAssertEqual(asked.prefix(3), ["Paper 1", "Paper 9", "Paper 9"])
        await ahead.value
        for id in ["p1", "p2", "p3"] { XCTAssertNotNil(library.explanation(for: id), "\(id) is picked up again") }
    }

    func testOpeningOneBeingReadDoesNotStartAgain() async throws {
        let model = Model(delay: .seconds(0.3))
        let device = reader(model)
        let ahead = Task { await device.readAhead([paper(1)]) }
        try await Task.sleep(for: .seconds(0.1))
        await page(device).load(paper: paper(1))
        await ahead.value
        let asked = await model.asked
        XCTAssertEqual(asked.count, 2)
    }

    func testAnswersThatDoNotMatchThePaperAreNotShown() async {
        let model = Model("Strength rose by 47% (p = 0.001).")
        let opened = page(reader(model))
        await opened.load(paper: paper(1))
        XCTAssertTrue(opened.deviceFailed)
        guard case .failed = opened.state else { return XCTFail("\(opened.state)") }
        XCTAssertNil(library.explanation(for: "p1"))
        let asked = await model.asked
        XCTAssertEqual(asked.count, 2, "one more try, then stop")
    }

    func testDevicesWithoutOneAskForAnAI() async {
        let model = Model()
        let device = reader(model, .unsupported)
        await device.readAhead([paper(1)])
        let opened = page(device)
        await opened.load(paper: paper(1))
        guard case .needsAI = opened.state else { return XCTFail("\(opened.state)") }
        let asked = await model.asked
        XCTAssertEqual(asked, [])
    }

    func testOlderSavedBreakdownsStillOpen() throws {
        let old = Data(#"{"paper_id":"a","verdict":"v","design":"d","purpose":"","read_full_text":false}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(PaperExplanation.self, from: old).isOnDevice)
    }
}
