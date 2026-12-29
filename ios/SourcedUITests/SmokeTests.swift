import XCTest

final class SmokeTests: XCTestCase {
    func testSearchOpensOnLaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasOnboarded", "YES"]
        app.launch()
        XCTAssert(app.textFields["search.field"].waitForExistence(timeout: 10))
    }
}
