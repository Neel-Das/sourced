import XCTest

class OnboardingUITestCase: XCTestCase {
    let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    /// `step` starts part way in, the way a relaunch would.
    func launch(at step: String = "welcome", _ extra: [String] = []) {
        app.launchArguments = ["-hasOnboarded", "NO", "-onboardingStep", step] + extra
        app.launch()
    }

    var pill: XCUIElement { app.buttons["onboarding.continue"] }
    var back: XCUIElement { app.buttons["onboarding.back"] }
    var skip: XCUIElement { app.buttons["onboarding.skip"] }
    var finish: XCUIElement { app.buttons["onboarding.finish"] }

    static let titles = ["Ask a health question. Get", "Start with", "peer-reviewed", "Every claim",
                         "What are you", "Choose your", "Now ask"]

    func expect(_ step: Int, file: StaticString = #filePath, line: UInt = #line) {
        let format = step == 2 ? "label CONTAINS %@" : "label BEGINSWITH %@"
        let match = app.descendants(matching: .any)
            .matching(NSPredicate(format: format, Self.titles[step])).firstMatch
        XCTAssert(match.waitForExistence(timeout: 8), "step \(step) didn't arrive", file: file, line: line)
    }

    func expectWorkingSearch(file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields["search.field"]
        XCTAssert(field.waitForExistence(timeout: 8), file: file, line: line)
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 8), file: file, line: line)
        field.typeText("creatine")
        XCTAssertEqual(field.value as? String, "creatine", file: file, line: line)
    }
}

final class OnboardingFlowUITests: OnboardingUITestCase {
    func testForwardToWorkingSearch() {
        launch()
        for step in 0..<6 {
            expect(step)
            pill.tap()
        }
        expect(6)
        XCTAssertFalse(pill.exists)
        finish.tap()
        expectWorkingSearch()
        XCTAssertFalse(finish.exists)
    }

    func testBackThroughEveryStep() {
        launch(at: "ready")
        for step in stride(from: 6, to: 0, by: -1) {
            expect(step)
            back.tap()
        }
        expect(0)
        XCTAssertFalse(back.exists)
    }

    func testSkipThenBackThenFinish() {
        launch()
        expect(0)
        skip.tap()
        expect(6)
        XCTAssertFalse(skip.exists)
        back.tap()
        expect(0)
        skip.tap()
        expect(6)
        finish.tap()
        expectWorkingSearch()
    }

    func testDoubleTapsMoveOneStep() {
        launch()
        for step in 0..<5 {
            expect(step)
            pill.doubleTap()
            expect(step + 1)
            Thread.sleep(forTimeInterval: 0.6)
            expect(step + 1)
        }
    }
}

final class OnboardingDetailUITests: OnboardingUITestCase {
    func testSwipesMoveBothWays() {
        launch()
        expect(0)
        app.swipeLeft()
        expect(1)
        app.swipeLeft()
        expect(2)
        app.swipeRight()
        expect(1)
        app.swipeRight()
        expect(0)
    }

    /// Rows span the page, so a sideways swipe begins and ends on the same one.
    func testSwipingAcrossARowDoesNotPressIt() {
        launch(at: "ai")
        expect(5)
        let row = app.buttons["ai.claude"]
        XCTAssert(row.waitForExistence(timeout: 5))
        row.swipeRight()
        expect(4)
        XCTAssertFalse(app.secureTextFields.firstMatch.waitForExistence(timeout: 1.5))
    }

    func testRelaunchPicksUpWhereItWasClosed() {
        launch()
        expect(0)
        for step in 0..<4 { pill.tap(); expect(step + 1) }
        app.terminate()
        app.launchArguments = ["-hasOnboarded", "NO"]
        app.launch()
        expect(4)
    }

    func testFinishingIsRemembered() {
        // The launch arguments only shadow what is stored, so finish once,
        // then launch without them.
        launch(at: "ready")
        expect(6)
        finish.tap()
        XCTAssert(app.textFields["search.field"].waitForExistence(timeout: 8))
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssert(app.textFields["search.field"].waitForExistence(timeout: 8))
        XCTAssertFalse(pill.exists)
    }

    func testOwnQuestionOpensItsPapersAndSources() {
        launch(at: "ask")
        expect(1)
        app.buttons.matching(identifier: "onboarding.question").element(boundBy: 0).tap()
        expect(2)
        app.buttons["onboarding.paper.1"].tap()
        XCTAssert(app.buttons["Close"].waitForExistence(timeout: 5))
        app.buttons["Close"].tap()
        XCTAssert(pill.waitForExistence(timeout: 5))
        pill.tap()
        expect(3)
        let source = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Source:'")).firstMatch
        XCTAssert(source.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.2)
        source.tap()
        XCTAssert(app.buttons["Close"].waitForExistence(timeout: 5))
    }

    func testControlsAreLabelledAndLargeEnough() throws {
        launch()
        for step in 0...6 {
            expect(step)
            Thread.sleep(forTimeInterval: 1.5)
            try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait]) { issue in
                print("AUDIT step \(step): \(issue.compactDescription) \(issue.element?.debugDescription ?? "")")
                return false
            }
            for button in app.buttons.allElementsBoundByIndex where button.isHittable {
                XCTAssertGreaterThanOrEqual(button.frame.height.rounded(), 44, button.label)
            }
            if step < 6 { pill.tap() }
        }
    }

    func testInterestsToggleAndLargestTextStillFinishes() {
        launch(at: "interests", ["-UIPreferredContentSizeCategoryName",
                                 "UICTContentSizeCategoryAccessibilityXXXL"])
        expect(4)
        let sleep = app.buttons["onboarding.interest.sleep"]
        while !sleep.isHittable { app.swipeUp() }
        let wasOn = sleep.isSelected
        sleep.tap()
        XCTAssertNotEqual(sleep.isSelected, wasOn)
        sleep.tap()
        XCTAssertEqual(sleep.isSelected, wasOn)
        pill.tap()
        expect(5)
        pill.tap()
        expect(6)
        finish.tap()
        XCTAssert(app.textFields["search.field"].waitForExistence(timeout: 8))
    }
}
