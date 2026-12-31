import XCTest

/// Every launch needs this, or its searches go to the real databases.
let mockSearch = ["-SOURCED_SERVER_SEARCH", "YES"]

/// Drives the app against the mock backend (`SOURCED_MOCK=1`).
class TabTestCase: XCTestCase {
    let app = XCUIApplication()
    let creatine = "does creatine affect kidney function"
    let reps = "best rep range for hypertrophy"
    let nothing = "does purple moonlight quinoa cure telekinesis"

    override func setUp() {
        continueAfterFailure = false
        launch(fresh: true)
    }

    /// Other suites expect to start at the home screen.
    override func tearDown() {
        launch(fresh: true)
        app.terminate()
    }

    func launch(fresh: Bool = false, _ arguments: [String] = []) {
        app.launchArguments = ["-hasOnboarded", "YES"] + mockSearch + arguments
            + (fresh ? ["-SOURCED_FRESH_TABS", "YES"] : [])
        app.launch()
    }

    var field: XCUIElement { app.textFields["search.field"] }

    func button(_ id: String) -> XCUIElement { app.buttons[id] }

    @discardableResult
    func waitFor(_ element: XCUIElement, _ message: String = "",
                 file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssert(element.waitForExistence(timeout: 10), "\(element) \(message)", file: file, line: line)
        return element
    }

    func waitUntilHittable(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let ready = expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed,
                       "\(element) never became tappable", file: file, line: line)
    }

    func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        waitUntilHittable(button(id), file: file, line: line)
        button(id).tap()
    }

    /// Types into whichever search is up.
    func ask(_ question: String) {
        waitUntilHittable(field)
        field.tap()
        field.typeText(question + "\n")
    }

    func assertTitle(_ question: String, file: StaticString = #filePath, line: UInt = #line) {
        let title = question.prefix(1).uppercased() + question.dropFirst()
        let shown = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@ AND NOT identifier BEGINSWITH 'tab.'", title))
        waitFor(shown.firstMatch, "title", file: file, line: line)
    }

    /// Leaves two tabs open, on the second.
    func openTwo() {
        ask(creatine)
        waitUntilHittable(button("paper.1"))
        tap("bar.tabs")
        tap("tabs.new")
        ask(reps)
        waitUntilHittable(button("paper.1"))
    }
}
