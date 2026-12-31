import XCTest

/// The latest papers page, on made-up papers: nothing here reaches PubMed.
final class LatestUITests: TabTestCase {
    private let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    private func open(_ mode: String = "papers", _ extra: [String] = []) {
        launch(fresh: true, ["-SOURCED_LATEST", mode] + extra)
        tap("home.latest")
        waitUntilHittable(button("latest.close"))
    }

    private var search: XCUIElement { app.searchFields.firstMatch }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func snap(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        // Let whatever is moving arrive.
        Thread.sleep(forTimeInterval: 1)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }

    /// Topics off to the side have to be scrolled to.
    private func choose(_ topic: String) {
        let chip = button("latest.topic.\(topic)")
        waitFor(button("latest.topic.all"))
        // Asked whether it can be tapped, one that is off screen fails the test.
        for _ in 0..<8 where chip.frame.maxX > app.frame.maxX {
            let row = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(.init(dx: app.frame.width * 0.85, dy: chip.frame.midY))
            row.press(forDuration: 0.05, thenDragTo: row.withOffset(.init(dx: -app.frame.width * 0.7, dy: 0)))
        }
        chip.tap()
    }

    func testHomeOpensThePageAndAPaper() {
        launch(fresh: true, ["-SOURCED_LATEST", "papers"])
        waitUntilHittable(field)
        let icon = button("home.latest")
        waitUntilHittable(icon)
        XCTAssertEqual(icon.label, "Latest papers")
        XCTAssertGreaterThanOrEqual(min(icon.frame.width, icon.frame.height), 44)
        XCTAssertFalse(icon.frame.intersects(button("home.settings").frame))
        XCTAssertGreaterThan(icon.frame.midX, button("home.settings").frame.maxX, "in the corner")
        snap("home")
        tap("home.latest")
        waitUntilHittable(button("latest.paper.1"))
        waitFor(element("latest.note"))
        XCTAssertTrue(button("latest.paper.1").label.contains("Today"))
        XCTAssertTrue(button("latest.paper.2").label.contains("Preprint, not peer reviewed"))
        snap("all")
        tap("latest.paper.1")
        waitFor(app.buttons["Verdict"])
        waitUntilHittable(button("bar.read"))
        waitFor(button("paper.pickLibrary"))
        snap("paper")
        app.navigationBars.buttons.firstMatch.tap()
        waitUntilHittable(button("latest.paper.1"))
        tap("latest.close")
        waitUntilHittable(field)
    }

    func testTheIconIsOnlyOnHome() {
        ask(creatine)
        waitUntilHittable(button("paper.1"))
        XCTAssertFalse(button("home.latest").exists)
        tap("bar.tabs")
        waitUntilHittable(button("tabs.new"))
        XCTAssertFalse(button("home.latest").exists)
    }

    func testTopicsAndWordsCombine() {
        open()
        choose("lifting")
        waitFor(app.staticTexts.firstMatch)
        waitUntilHittable(button("latest.paper.1"))
        XCTAssertTrue(button("latest.paper.1").label.contains("resistance training"))
        XCTAssertTrue(button("latest.paper.2").label.contains("resistance training"))
        snap("topic")
        search.tap()
        search.typeText("insomnia\n")
        waitFor(button("latest.widen"))
        snap("empty")
        tap("latest.widen")
        waitUntilHittable(button("latest.paper.1"))
        XCTAssertTrue(button("latest.paper.1").label.contains("insomnia"))
    }

    func testAnEverydayWordFindsTheNewest() {
        open()
        waitUntilHittable(search)
        search.tap()
        search.typeText("lifting")
        waitUntilHittable(button("latest.paper.1"))
        let found = button("latest.paper.1")
        XCTAssert(found.wait(for: \.label, toEqual: found.label, timeout: 1))
        let first = expectation(for: NSPredicate(format: "label CONTAINS 'resistance training'"), evaluatedWith: found)
        wait(for: [first], timeout: 10)
        let second = expectation(for: NSPredicate(format: "label CONTAINS 'resistance training'"),
                                 evaluatedWith: button("latest.paper.2"))
        wait(for: [second], timeout: 10)
        snap("keyword")
    }

    func testMoreArriveAtTheEnd() {
        open()
        waitUntilHittable(button("latest.paper.1"))
        for _ in 0..<40 where !button("latest.paper.30").exists { app.swipeUp(velocity: .fast) }
        XCTAssert(button("latest.paper.30").exists)
    }

    func testOfflineSaysSoAndKeepsTheSavedList() {
        open()
        waitUntilHittable(button("latest.paper.1"))
        open("offline")
        waitFor(button("latest.retry"))
        waitUntilHittable(button("latest.paper.1"))
        waitFor(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH \"You're offline\"")).firstMatch)
        snap("offline-saved")
        // Nothing is kept for what is typed.
        search.tap()
        search.typeText("zinc\n")
        XCTAssert(button("latest.paper.1").waitForNonExistence(timeout: 10))
        waitUntilHittable(button("latest.retry"))
        snap("offline")
    }

    func testFailureAndLoading() {
        open("failed")
        search.tap()
        search.typeText("zinc\n")
        waitUntilHittable(button("latest.retry"))
        snap("failed")
        open("slow")
        search.tap()
        search.typeText("zinc\n")
        waitFor(element("latest.loading"))
        snap("loading")
    }

    func testLargestText() {
        launch(fresh: true, ["-SOURCED_LATEST", "papers"] + largest)
        waitUntilHittable(button("home.latest"))
        waitUntilHittable(button("home.settings"))
        snap("large-home")
        tap("home.latest")
        waitUntilHittable(button("latest.paper.1"))
        snap("large-all")
        choose("mentalHealth")
        waitUntilHittable(button("latest.paper.1"))
        XCTAssertTrue(button("latest.paper.1").label.contains("depressive"))
        let chosen = button("latest.topic.mentalHealth").frame
        XCTAssert(chosen.minX >= 0 && chosen.maxX <= app.frame.maxX, "the chosen topic went out of sight")
        snap("large-topic")
        search.tap()
        search.typeText("zinc\n")
        for _ in 0..<5 where !button("latest.widen").isHittable { app.swipeUp() }
        XCTAssertTrue(button("latest.widen").isHittable)
        snap("large-empty")
        open("offline", largest)
        waitFor(button("latest.retry"))
        snap("large-offline")
    }
}
