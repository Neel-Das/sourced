import XCTest

/// The evidence page, on made-up trials.
final class EvidenceUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    override func tearDown() {
        XCUIDevice.shared.appearance = .dark
        app.terminate()
    }

    private func launch(_ arguments: [String] = []) {
        app.launchArguments = ["-evidenceDemo", "YES"] + arguments
        app.launch()
    }

    private func waitUntilRead() {
        let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Read all 40 trials'")).firstMatch
        XCTAssert(done.waitForExistence(timeout: 40))
    }

    private func save(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func scroll(to element: XCUIElement) {
        for _ in 0..<14 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssert(element.isHittable, "\(element) never came on screen")
    }

    func testReadsThenFilters() {
        XCUIDevice.shared.appearance = .dark
        launch()
        let reading = app.staticTexts.matching(NSPredicate(format: "label MATCHES 'Read [0-9]+ of 40 trials'")).firstMatch
        XCTAssert(reading.waitForExistence(timeout: 10))
        save("reading")
        waitUntilRead()
        save("dark-top")

        let plot = app.descendants(matching: .any)["evidence.plot"].firstMatch
        XCTAssert(plot.label.contains("40 trials read"), plot.label)
        XCTAssert(plot.label.contains("Worse: 3"), plot.label)

        let worse = app.buttons["evidence.filter.left"]
        scroll(to: worse)
        worse.tap()
        XCTAssert(worse.isSelected)
        XCTAssertEqual(worse.label, "Worse 3")
        save("dark-worse")
        let unread = app.buttons["evidence.filter.unread"]
        unread.tap()
        XCTAssertEqual(unread.label, "Couldn't read 6")
        save("dark-unread")
    }

    func testTappingADotShowsItsTrial() {
        launch()
        waitUntilRead()
        let plot = app.descendants(matching: .any)["evidence.plot"].firstMatch
        // The largest trial found no difference, so it is top and centre.
        plot.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.14)).tap()
        XCTAssert(app.buttons["evidence.selected"].waitForExistence(timeout: 5))
        save("dark-selected")
    }

    func testLightAppearance() {
        XCUIDevice.shared.appearance = .light
        launch()
        waitUntilRead()
        save("light-top")
    }

    func testLargestTextInDark() { checkLargestText(.dark, "largest-dark") }
    func testLargestTextInLight() { checkLargestText(.light, "largest-light") }

    private func checkLargestText(_ appearance: XCUIDevice.Appearance, _ name: String) {
        XCUIDevice.shared.appearance = appearance
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        waitUntilRead()
        save(name + "-1")
        let worse = app.buttons["evidence.filter.left"]
        for page in 2...9 where !(worse.exists && worse.isHittable) {
            app.swipeUp()
            save("\(name)-\(page)")
        }
        scroll(to: worse)
        worse.tap()
        app.swipeUp()
        save(name + "-list")
    }
}
