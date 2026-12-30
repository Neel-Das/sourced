import XCTest

/// Picking a college library and reading through it.
final class LibraryUITests: TabTestCase {
    /// Closed access in the mock results, so a library could help.
    private func openPaidPaper() {
        ask(creatine)
        for number in 1...4 {
            tap("paper.\(number)")
            waitFor(app.buttons["Verdict"])
            if button("paper.pickLibrary").exists || button("paper.library").exists { return }
            tap("bar.leading")
        }
        XCTFail("No paper offers a library")
    }

    private func pickFirst() {
        let row = app.buttons.matching(identifier: "library.row").firstMatch
        waitUntilHittable(row)
        row.tap()
    }

    private func leaveSettings() {
        app.navigationBars["College library"].buttons.firstMatch.tap()
        tap("settings.close")
    }

    override func tearDown() {
        // The choice outlives the test, and other suites expect none.
        launch(fresh: true)
        tap("home.settings")
        tap("settings.library")
        if button("library.remove").waitForExistence(timeout: 2) { button("library.remove").tap() }
        super.tearDown()
    }

    func testPickFromAPaperThenReadThroughIt() {
        openPaidPaper()
        tap("paper.pickLibrary")
        let search = app.searchFields.firstMatch
        waitUntilHittable(search)
        search.tap()
        search.typeText("harvard")
        pickFirst()
        tap("paper.library")
        waitFor(app.webViews.firstMatch)
    }

    func testPickAndRemoveInSettings() {
        tap("home.settings")
        tap("settings.library")
        pickFirst()
        waitUntilHittable(button("settings.library"))
        XCTAssertFalse(button("settings.library").label.contains("None"))
        tap("settings.library")
        waitFor(button("library.chosen"))
        tap("library.remove")
        XCTAssert(button("library.remove").waitForNonExistence(timeout: 5))
        leaveSettings()
        openPaidPaper()
        waitFor(button("paper.pickLibrary"))
    }

    func testAddingALink() {
        tap("home.settings")
        tap("settings.library")
        tap("library.addLink")
        let link = app.textFields["library.link"]
        waitUntilHittable(link)
        link.typeText("https://www.jstor.org\n")
        waitFor(app.staticTexts["library.problem"])
        link.tap()
        link.typeText("/login?url=https://a.org\n")
        waitUntilHittable(button("settings.library"))
        XCTAssert(button("settings.library").label.contains("www.jstor.org"))
    }
}
