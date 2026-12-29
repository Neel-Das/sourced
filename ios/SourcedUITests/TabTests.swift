import XCTest

final class TabTests: TabTestCase {
    func testOpenSwitchAndClose() {
        openTwo()
        XCTAssertEqual(button("bar.tabs").value as? String, "2 open")

        tap("bar.tabs")
        waitUntilHittable(button("tab.2"))
        XCTAssertEqual(app.staticTexts["tabs.title"].label, "2 tabs")
        tap("tab.2")
        waitUntilHittable(button("bar.synthesize"))
        assertTitle(creatine)

        // Now the newest used, so first.
        tap("bar.tabs")
        waitUntilHittable(button("tab.1"))
        XCTAssertEqual(button("tab.1").label.lowercased(), creatine)
        tap("tab.1.close")
        XCTAssert(button("tab.2").waitForNonExistence(timeout: 5))
        XCTAssertEqual(button("tab.1").label.lowercased(), reps)
        tap("tab.1.close")
        waitUntilHittable(field)
        XCTAssertFalse(button("home.tabs").exists)
    }

    func testSwipingACardAwayAndNotAway() {
        openTwo()
        tap("bar.tabs")
        waitUntilHittable(button("tab.2"))
        let card = button("tab.2")
        let middle = card.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        // A small, slow nudge settles back.
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(.init(dx: 30, dy: 0)),
                     withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssert(button("tab.2").exists)
        waitUntilHittable(button("tab.2"))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(.init(dx: 160, dy: 0)),
                     withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssert(button("tab.2").waitForNonExistence(timeout: 5))
        XCTAssert(button("tab.1").exists)
        XCTAssert(button("tabs.done").exists, "the swipe must not have opened the card")
    }

    func testSwipingAlongTheBarChangesTabs() {
        openTwo()
        let bar = button("bar.search").coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        bar.press(forDuration: 0.05, thenDragTo: bar.withOffset(.init(dx: -190, dy: 0)),
                  withVelocity: .default, thenHoldForDuration: 0)
        waitUntilHittable(button("bar.synthesize"))
        assertTitle(creatine)
        // The last one along: nothing further to go to.
        bar.press(forDuration: 0.05, thenDragTo: bar.withOffset(.init(dx: -190, dy: 0)),
                  withVelocity: .default, thenHoldForDuration: 0)
        waitUntilHittable(button("bar.synthesize"))
        assertTitle(creatine)
        bar.press(forDuration: 0.05, thenDragTo: bar.withOffset(.init(dx: 190, dy: 0)),
                  withVelocity: .default, thenHoldForDuration: 0)
        waitUntilHittable(button("bar.synthesize"))
        assertTitle(reps)
    }

    func testRelaunchRestoresTabsAndTheOpenPaper() {
        openTwo()
        tap("paper.1")
        waitUntilHittable(button("bar.leading"))
        app.terminate()
        launch()
        waitUntilHittable(button("bar.leading"))
        XCTAssertEqual(button("bar.tabs").value as? String, "2 open")
        // Swiping back works on a paper that was there from the start.
        let edge = app.coordinate(withNormalizedOffset: .init(dx: 0, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(.init(dx: 320, dy: 0)))
        waitUntilHittable(button("paper.1"))
        assertTitle(reps)
        tap("bar.tabs")
        tap("tab.2")
        waitUntilHittable(button("paper.1"))
        assertTitle(creatine)
    }

    func testAskingTheSameQuestionSwitchesToItsTab() {
        openTwo()
        tap("bar.search")
        ask(creatine)
        waitUntilHittable(button("bar.synthesize"))
        assertTitle(creatine)
        XCTAssertEqual(button("bar.tabs").value as? String, "2 open")
    }

    func testCloseAll() {
        openTwo()
        tap("bar.tabs")
        tap("tabs.closeAll")
        let confirm = app.buttons.matching(
            NSPredicate(format: "label == 'Close all tabs' AND identifier != 'tabs.closeAll'"))
        waitFor(confirm.firstMatch).tap()
        waitUntilHittable(field)
        XCTAssertFalse(button("home.tabs").exists)
    }

    func testHomeReachesTabsHistoryAndSettings() {
        ask(creatine)
        waitUntilHittable(button("paper.1"))
        tap("bar.tabs")
        tap("tabs.new")
        tap("home.tabs")
        tap("tabs.settings")
        app.swipeDown(velocity: .fast)
        tap("tabs.new")
        tap("home.history")
        let item = app.buttons.matching(identifier: "history.item").firstMatch
        waitUntilHittable(item)
        item.tap()
        waitUntilHittable(button("bar.synthesize"))
        assertTitle(creatine)
        XCTAssertEqual(button("bar.tabs").value as? String, "1 open")
    }
}
