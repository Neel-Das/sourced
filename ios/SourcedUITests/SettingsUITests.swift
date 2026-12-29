import XCTest

/// Opens every row in Settings and comes back from each.
final class SettingsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func openSettings(_ extra: [String] = []) {
        // An open tab would be what the app comes back to, not home.
        app.launchArguments = ["-hasOnboarded", "YES", "-SOURCED_FRESH_TABS", "YES"] + extra
        app.launch()
        let gear = app.buttons["home.settings"]
        XCTAssert(gear.waitForExistence(timeout: 15))
        gear.tap()
        XCTAssert(app.buttons["settings.ai"].waitForExistence(timeout: 5))
    }

    /// Any element, because a row may be a button, a link or plain text.
    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func reveal(_ target: XCUIElement) {
        for _ in 0..<25 where !target.exists || !target.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssert(target.isHittable, "\(target) can't be reached")
    }

    private func snap(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: "\(folder)/settings-\(name).png"))
    }

    private func visitEveryPage(_ tag: String) {
        snap("\(tag)-root")
        for (id, title) in [("ai", "AI"), ("topics", "Topics"), ("storage", "Saved on this phone"),
                            ("method", "How Sourced works"), ("privacy", "Privacy"), ("credits", "Credits")] {
            let row = app.buttons["settings.\(id)"]
            reveal(row)
            row.tap()
            let bar = app.navigationBars[title]
            XCTAssert(bar.waitForExistence(timeout: 5), "\(title) didn't open")
            snap("\(tag)-\(id)")
            if ["method", "privacy", "credits", "storage"].contains(id) {
                app.swipeUp()
                snap("\(tag)-\(id)-2")
            }
            bar.buttons.firstMatch.tap()
            XCTAssert(app.navigationBars["Settings"].waitForExistence(timeout: 5), "No way back from \(title)")
        }
        reveal(element("settings.version"))
        snap("\(tag)-root-end")
    }

    func testEveryRowOpensAndComesBack() {
        openSettings()
        visitEveryPage("normal")
    }

    func testLargestTextReachesEverything() {
        openSettings(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        visitEveryPage("large")
    }

    func testTopicsAreRemembered() {
        openSettings()
        let topics = app.buttons["settings.topics"]
        topics.tap()
        let sleep = app.buttons["topics.sleep"]
        XCTAssert(sleep.waitForExistence(timeout: 5))
        let before = sleep.isSelected
        sleep.tap()
        XCTAssertNotEqual(sleep.isSelected, before)
        snap("topics-chosen")
        app.navigationBars["Topics"].buttons.firstMatch.tap()
        XCTAssert(topics.waitForExistence(timeout: 5))
        app.terminate()
        openSettings()
        topics.tap()
        XCTAssert(sleep.waitForExistence(timeout: 5))
        XCTAssertNotEqual(sleep.isSelected, before)
        sleep.tap()
        XCTAssertEqual(sleep.isSelected, before)
    }

    /// Needs the mock backend, to have something to clear.
    func testClearingSaysWhatGoesAndDoesIt() throws {
        app.launchArguments = ["-hasOnboarded", "YES", "-SOURCED_FRESH_TABS", "YES"]
        app.launch()
        let field = app.textFields["search.field"]
        XCTAssert(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText("does creatine affect kidney function\n")
        guard app.buttons["paper.1"].waitForExistence(timeout: 15) else {
            throw XCTSkip("No results. Is the mock backend running?")
        }
        openSettings()
        app.buttons["settings.storage"].tap()
        let clearSaved = app.buttons["storage.clearSaved"], clearHistory = app.buttons["storage.clearHistory"]
        XCTAssert(clearSaved.waitForExistence(timeout: 5))
        guard clearSaved.wait(for: \.isEnabled, toEqual: true, timeout: 8) else {
            throw XCTSkip("Nothing was saved. Is the mock backend running?")
        }
        snap("storage-full")

        clearSaved.tap()
        let savedAlert = app.alerts["Clear saved research?"]
        XCTAssert(savedAlert.waitForExistence(timeout: 5))
        snap("clear-saved")
        savedAlert.buttons["Cancel"].tap()
        XCTAssert(clearSaved.isEnabled)
        clearSaved.tap()
        savedAlert.buttons["Clear"].tap()
        XCTAssert(clearSaved.wait(for: \.isEnabled, toEqual: false, timeout: 5))
        XCTAssert(clearHistory.isEnabled, "Clearing saved research must leave history")

        reveal(clearHistory)
        clearHistory.tap()
        let historyAlert = app.alerts["Clear history?"]
        XCTAssert(historyAlert.waitForExistence(timeout: 5))
        snap("clear-history")
        historyAlert.buttons["Clear"].tap()
        XCTAssert(clearHistory.wait(for: \.isEnabled, toEqual: false, timeout: 5))
        snap("storage-cleared")
    }

    func testIntroductionShowsAgainAndReturns() {
        openSettings()
        let row = app.buttons["settings.introduction"]
        reveal(row)
        row.tap()
        let skip = app.buttons["onboarding.skip"]
        XCTAssert(skip.waitForExistence(timeout: 5))
        snap("introduction")
        skip.tap()
        let finish = app.buttons["onboarding.finish"]
        XCTAssert(finish.waitForExistence(timeout: 5))
        XCTAssert(finish.wait(for: \.isHittable, toEqual: true, timeout: 5))
        finish.tap()
        XCTAssert(row.wait(for: \.isHittable, toEqual: true, timeout: 8), "Didn't come back to Settings")
        app.buttons["settings.close"].tap()
        XCTAssert(app.buttons["home.settings"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    }
}
