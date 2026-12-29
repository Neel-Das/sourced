import XCTest
@testable import Sourced

final class CapsuleMarkTests: XCTestCase {
    func testEndsExactlyOnTheMark() {
        for (pose, home) in zip(CapsulePose.all(at: .once(at: CapsuleMoment.gather)), CapsulePose.mark) {
            XCTAssertLessThan(distance(pose.centre, home.centre), 0.0001)
            XCTAssertLessThan(distance(pose.axis, home.axis), 0.0001)
            XCTAssertEqual(pose.half, home.half, accuracy: 0.0001)
            XCTAssertEqual(pose.radius, home.radius, accuracy: 0.0001)
        }
        XCTAssertEqual(CapsuleMoment.once(at: 60).flat, 1, "stays there")
    }

    /// Covers where the loop meets itself, too.
    func testNothingJumpsBetweenFrames() {
        let frame = 1.0 / 60
        for index in 0...Int(CapsuleMoment.period / frame) + 2 {
            let now = CapsulePose.all(at: .loop(at: Double(index) * frame))
            let next = CapsulePose.all(at: .loop(at: Double(index + 1) * frame))
            for (a, b) in zip(now, next) {
                XCTAssertLessThan(distance(a.centre, b.centre), 0.06, "frame \(index)")
                // An axis and its reverse are the same capsule.
                XCTAssertLessThan(min(distance(a.axis, b.axis), distance(a.axis, -b.axis)), 0.25, "frame \(index)")
            }
        }
    }

    private func distance(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        ((a - b) * (a - b)).sum().squareRoot()
    }
}
