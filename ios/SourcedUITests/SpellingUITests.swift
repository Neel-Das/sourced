import XCTest

final class SpellingUITests: TabTestCase {
    private let typed = "does creatin affect kidney function"
    private var bubble: XCUIElement { button("search.correction") }

    private func offer(_ question: String) {
        ask(question)
        waitUntilHittable(bubble)
    }

    func testTappingCorrectsAndSearches() {
        waitUntilHittable(field)
        let place = field.frame
        offer(typed)
        XCTAssertEqual(bubble.label, "Did you mean \(creatine)? Correct and search")
        XCTAssertEqual(field.value as? String, typed)
        XCTAssert(app.keyboards.firstMatch.exists)
        XCTAssertGreaterThanOrEqual(bubble.frame.height, 44)
        XCTAssertLessThanOrEqual(bubble.frame.maxY, field.frame.minY)
        XCTAssertEqual(field.frame.minY, place.minY, accuracy: 1, "the field moved")
        bubble.tap()
        waitUntilHittable(button("paper.1"))
        assertTitle(creatine)
        XCTAssertFalse(bubble.exists)
    }

    /// Every word is spelled right, so only reading the sentence finds it.
    func testAWrongWordIsCorrectedToo() {
        offer("foes magnesium help sleep")
        XCTAssertEqual(bubble.label, "Did you mean does magnesium help with sleep? Correct and search")
        picture("grammar")
        launch(fresh: true)
        offer("foes creatine affect kidney function")
        bubble.tap()
        waitUntilHittable(button("paper.1"))
        assertTitle(creatine)
    }

    func testSearchingAgainKeepsWhatWasTyped() {
        offer(typed)
        Thread.sleep(forTimeInterval: 1)
        field.typeText("\n")
        waitUntilHittable(button("bar.search"))
        assertTitle(typed)
    }

    func testEditingDismisses() {
        offer(typed)
        field.typeText("s")
        XCTAssert(bubble.waitForNonExistence(timeout: 3))
        XCTAssert(app.keyboards.firstMatch.exists)
        tap("search.clear")
        XCTAssertFalse(bubble.exists)
    }

    func testClosingDismisses() {
        ask(creatine)
        waitUntilHittable(button("paper.1"))
        tap("bar.search")
        offer(typed)
        app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.12)).tap()
        waitUntilHittable(button("paper.1"))
        XCTAssertFalse(bubble.exists)
        tap("bar.search")
        waitUntilHittable(field)
        XCTAssertFalse(bubble.exists)
    }

    func testASheetDismisses() {
        offer(typed)
        tap("home.history")
        waitFor(app.buttons["Close"]).tap()
        waitUntilHittable(field)
        XCTAssertFalse(bubble.exists)
        XCTAssertEqual(field.value as? String, typed)
    }

    func testACorrectQuestionGoesStraightThrough() {
        ask(creatine)
        waitUntilHittable(button("paper.1"))
        assertTitle(creatine)
    }

    func testSuggestionsNeverAsk() {
        waitUntilHittable(button("suggestion.1"))
        tap("suggestion.1")
        waitUntilHittable(button("bar.search"))
        XCTAssertFalse(bubble.exists)
    }

    func testFastDoubleTaps() {
        // Two quick presses of search: the second must not skip the offer.
        ask(typed + "\n")
        waitUntilHittable(bubble)
        bubble.doubleTap()
        waitUntilHittable(button("paper.1"))
        assertTitle(creatine)
        XCTAssertFalse(button("bar.leading").exists, "the second tap opened a paper")
        XCTAssertEqual(button("bar.tabs").value as? String, "1 open")
    }

    // MARK: Pictures

    private func picture(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "bubble-" + name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testPictures() {
        offer("how much protien per day")
        picture("one")
        launch(fresh: true)
        offer("does excercise reduce anxeity and improve slepe")
        picture("several")
        launch(fresh: true)
        offer("i have been lifting for ten years and want to know whether taking protien before bed every night "
              + "would help me build more muscle and get better slepe or whether that is a myth")
        picture("long")
        launch(fresh: true)
        ask(creatine)
        waitUntilHittable(button("paper.1"))
        tap("bar.search")
        offer("is ashwaganda safe")
        picture("over-page")
    }

    func testPicturesAtTheLargestText() {
        launch(fresh: true, ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        offer("does excercise reduce anxeity")
        picture("largest")
        XCTAssertGreaterThan(bubble.frame.minY, button("home.settings").frame.maxY)
    }
}
