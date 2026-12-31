import XCTest

final class TabFlowTests: TabTestCase {
    func testDoubleTapsDoOneThing() {
        ask(creatine)
        waitUntilHittable(button("paper.1"))

        button("paper.1").doubleTap()
        waitUntilHittable(button("bar.leading"))
        button("bar.leading").doubleTap()
        waitUntilHittable(button("paper.1"))
        XCTAssertFalse(button("tabs.done").isHittable, "the second tap opened the tabs")

        button("bar.search").doubleTap()
        waitUntilHittable(field)
        XCTAssert(button("search.dismiss").exists || app.otherElements["search.dismiss"].exists)
        app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.12)).doubleTap()
        waitUntilHittable(button("paper.1"))
        XCTAssertFalse(button("bar.leading").exists, "the second tap opened a paper")

        button("bar.tabs").doubleTap()
        waitUntilHittable(button("tabs.done"))
        XCTAssertFalse(app.navigationBars["History"].exists)
        button("tabs.done").doubleTap()
        waitUntilHittable(button("bar.synthesize"))

        button("bar.synthesize").doubleTap()
        waitFor(app.buttons["Close"]).tap()
        waitUntilHittable(button("bar.synthesize"))
        XCTAssertEqual(button("bar.tabs").value as? String, "1 open")
    }

    func testTooShortAndTooLongKeepTheKeyboard() {
        ask("ab")
        waitFor(app.staticTexts["search.problem"])
        XCTAssert(app.keyboards.firstMatch.exists)
        field.typeText("c")
        XCTAssert(app.staticTexts["search.problem"].waitForNonExistence(timeout: 3))
        tap("search.clear")
        field.typeText(String(repeating: "why ", count: 76) + "\n")
        waitFor(app.staticTexts["search.problem"])
        XCTAssertFalse(button("bar.search").isHittable)
    }

    func testPullingSearchDown() {
        ask(creatine)
        waitUntilHittable(button("paper.1"))
        tap("bar.search")
        waitUntilHittable(field)
        let grip = field.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        // Not far enough: it stays.
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(.init(dx: 0, dy: 40)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        waitUntilHittable(field)
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(.init(dx: 0, dy: 220)))
        waitUntilHittable(button("paper.1"))
        XCTAssertFalse(field.exists)
        // Home has its own search, in its usual place and not where that one was left.
        tap("bar.tabs")
        tap("tabs.new")
        waitUntilHittable(button("suggestion.3"))
        ask(reps)
        // And works again afterwards.
        tap("bar.search")
        waitUntilHittable(field)
    }

    func testAskingWhileLoadingAndWithNoResults() {
        ask(creatine)
        tap("bar.search")
        ask(nothing)
        waitUntilHittable(button("broaden"))
        XCTAssertFalse(button("bar.synthesize").exists)
        XCTAssertEqual(button("bar.tabs").value as? String, "1 open")
        // A wider question takes this one's place.
        let wider = button("broaden").label.replacingOccurrences(of: "Broaden to ", with: "")
        tap("broaden")
        tap("bar.tabs")
        waitUntilHittable(button("tab.1"))
        XCTAssertEqual(button("tab.1").label.lowercased(), wider)
        XCTAssertEqual(app.staticTexts["tabs.title"].label, "1 tab")
    }

    func testKeyboardFollowsSheets() {
        waitFor(app.keyboards.firstMatch)
        tap("home.history")
        XCTAssert(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        waitFor(app.buttons["Close"]).tap()
        waitFor(app.keyboards.firstMatch)
    }

    func testClearingHistoryLeavesTabsOpen() {
        ask(creatine)
        waitUntilHittable(button("paper.1"))
        tap("bar.tabs")
        tap("tabs.history")
        tap("history.clear")
        let confirm = app.buttons.matching(
            NSPredicate(format: "label == 'Clear all' AND identifier != 'history.clear'"))
        waitFor(confirm.firstMatch).tap()
        waitFor(app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH 'Nothing here yet.'")).firstMatch)
        app.buttons["Close"].tap()
        tap("tab.1")
        waitUntilHittable(button("paper.1"))
    }

    func testLaunchQuery() {
        launch(fresh: true, ["-SOURCED_LAUNCH_QUERY", creatine, "-SOURCED_LAUNCH_SUMMARY", "1"])
        waitFor(app.buttons["Close"]).tap()
        waitUntilHittable(button("paper.1"))
        assertTitle(creatine)
    }

    func testDoubleTappingACloseButtonClosesOneTab() {
        openTwo()
        tap("bar.tabs")
        tap("tabs.new")
        ask("does caffeine affect sleep")
        tap("bar.tabs")
        waitUntilHittable(button("tab.1.close"))
        button("tab.1.close").doubleTap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(app.staticTexts["tabs.title"].label, "2 tabs")
        XCTAssert(button("tabs.done").isHittable, "the second tap opened something")
    }

    func testDoneKeepsAHalfTypedQuestion() {
        ask(creatine)
        tap("bar.tabs")
        tap("tabs.new")
        waitUntilHittable(field)
        field.tap()
        field.typeText("does zinc")
        tap("home.tabs")
        tap("tabs.done")
        waitUntilHittable(field)
        XCTAssertEqual(field.value as? String, "does zinc")
    }

    func testLargestTextReachesEverySuggestion() {
        launch(fresh: true, ["-UIPreferredContentSizeCategoryName",
                             "UICTContentSizeCategoryAccessibilityXXXL"])
        waitUntilHittable(button("suggestion.1"))
        let last = button("suggestion.3")
        let grip = button("suggestion.1").coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        for _ in 0..<4 where !last.isHittable {
            grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(.init(dx: 0, dy: -90)))
        }
        XCTAssert(last.isHittable)
    }

    /// The bar floats over the page, so the page has to end above it.
    func testTheEndOfAPageClearsTheBar() {
        ask(creatine)
        waitUntilHittable(button("paper.1"))
        app.swipeUp()
        app.swipeUp()
        assertClearsBar(app.staticTexts["1 retracted paper left out"])
        app.swipeDown()
        tap("paper.1")
        let last = app.buttons["Why this ranks here"]
        waitFor(last)
        app.swipeUp()
        app.swipeUp()
        assertClearsBar(last)
    }

    func testASourceOfASynthesisCanBeRead() {
        launch(fresh: true, ["-aiStub", "chatGPT"])
        ask(creatine)
        tap("bar.synthesize")
        let source = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Source: '")).firstMatch
        waitUntilHittable(source)
        source.tap()
        tap("bar.read")
        waitFor(app.webViews.firstMatch)
    }

    func testSharingResultsAndASynthesis() {
        launch(fresh: true, ["-aiStub", "chatGPT"])
        ask(creatine)
        waitUntilHittable(button("bar.synthesize"))
        tap("bar.share")
        let sheet = app.otherElements["ActivityListView"]
        waitFor(sheet)
        app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.2)).tap()
        XCTAssert(sheet.waitForNonExistence(timeout: 10))
        tap("bar.synthesize")
        tap("summary.share")
        waitFor(sheet)
    }

    private func assertClearsBar(_ element: XCUIElement, line: UInt = #line) {
        waitFor(element, line: line)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertLessThanOrEqual(element.frame.maxY, button("bar.tabs").frame.minY, line: line)
    }
}
