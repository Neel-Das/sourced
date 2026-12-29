import XCTest
@testable import Sourced

@MainActor
final class OnboardingFlowTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "OnboardingFlowTests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    private func flow(resuming: Bool = true) -> OnboardingFlow {
        OnboardingFlow(resuming: resuming, defaults: defaults)
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(500)) }

    private func advance(_ flow: OnboardingFlow, to step: OnboardingFlow.Step) async throws {
        while flow.step < step {
            flow.advance()
            try await settle()
        }
    }

    func testSecondHalfOfADoubleTapIsIgnored() async throws {
        let flow = flow()
        flow.advance()
        flow.advance()
        XCTAssertEqual(flow.step, .ask)
        try await settle()
        flow.advance()
        XCTAssertEqual(flow.step, .papers)
    }

    func testBackWorksStraightAfterMovingForward() {
        let flow = flow()
        flow.advance()
        flow.back()
        XCTAssertEqual(flow.step, .welcome)
    }

    func testBackAfterSkippingReturnsToWhereItWasSkipped() async throws {
        let flow = flow()
        flow.advance()
        try await settle()
        flow.skip()
        XCTAssertEqual(flow.step, .ready)
        flow.back()
        XCTAssertEqual(flow.step, .ask)
        try await settle()
        flow.advance()
        XCTAssertEqual(flow.step, .papers, "going on from there takes in the steps skipped before")
    }

    func testSkippingNeverShowsTheStepsPassedOver() async throws {
        let flow = flow()
        flow.advance()
        try await settle()
        flow.skip()
        flow.follow(-0.5)
        XCTAssertEqual(abs(flow.distance(to: .ai ... .ai)), 1)
        XCTAssertEqual(flow.distance(to: .ask ... .papers), -0.5)
    }

    func testDragFollowsTheFingerAndSettlesByItsHeading() {
        let flow = flow()
        flow.follow(0.3)
        XCTAssertEqual(flow.distance(to: .welcome ... .welcome), -0.3, accuracy: 0.001)
        XCTAssertEqual(flow.distance(to: .ask ... .papers), 0.7, accuracy: 0.001)
        flow.release(heading: 0.1)
        XCTAssertEqual(flow.step, .welcome)
        flow.follow(0.2)
        flow.release(heading: 0.9)
        XCTAssertEqual(flow.step, .ask)
    }

    func testDragResistsPastTheStart() {
        let flow = flow()
        flow.follow(-0.5)
        XCTAssertEqual(flow.pull, -0.09, accuracy: 0.001)
        flow.release(heading: -2)
        XCTAssertEqual(flow.step, .welcome)
    }

    func testResumesWhereItWasClosed() async throws {
        let first = flow()
        try await advance(first, to: .interests)
        XCTAssertEqual(flow().step, .interests)
    }

    func testClosedDuringTheSearchResumesAtTheQuestion() async throws {
        let first = flow()
        try await advance(first, to: .synthesis)
        XCTAssertEqual(flow().step, .ask)
    }

    func testFinishingForgetsThePlace() async throws {
        let first = flow()
        first.skip()
        first.finish()
        XCTAssertEqual(flow().step, .welcome)
    }

    func testReplayStartsOverAndRemembersNothing() async throws {
        let first = flow()
        try await advance(first, to: .ask)
        let replay = flow(resuming: false)
        XCTAssertEqual(replay.step, .welcome)
        replay.skip()
        XCTAssertEqual(flow().step, .ask)
    }

    func testEverySampleHasPapersAndBothKindsOfClaim() {
        let samples = OnboardingSample.all(from: Library.shared.starter)
        XCTAssertEqual(samples.count, 4)
        for sample in samples {
            XCTAssertFalse(sample.papers.isEmpty)
            XCTAssertEqual(sample.claims.map(\.significance), [.significant, .notSignificant])
            for index in sample.claims.flatMap(\.citationIndexes) {
                XCTAssert(sample.citedPapers.indices.contains(index - 1))
            }
        }
    }
}
