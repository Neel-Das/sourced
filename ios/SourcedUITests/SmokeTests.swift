import XCTest

final class SmokeTests: XCTestCase {
    func testSearchOpensOnLaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasOnboarded", "YES", "-SOURCED_FRESH_TABS", "YES"] + mockSearch
        app.launch()
        XCTAssert(app.textFields["search.field"].waitForExistence(timeout: 10))
    }
}
