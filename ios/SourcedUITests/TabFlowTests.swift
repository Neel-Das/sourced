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
}
