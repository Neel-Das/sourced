import XCTest

/// The way in from a search, and that it stays away when a question has no
/// clear treatment and outcome.
final class EvidenceOfferTests: XCTestCase {
    private func search(_ question: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-hasOnboarded", "YES", "-SOURCED_FRESH_TABS", "YES", "-aiStub", "none"] + mockSearch
        app.launch()
        let field = app.textFields["search.field"]
        if !field.waitForExistence(timeout: 5) { app.buttons["bar.search"].tap() }
        XCTAssert(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(question + "\n")
        XCTAssert(app.buttons["paper.1"].waitForExistence(timeout: 20))
        return app
    }

    func testAClearQuestionOffersEveryTrial() throws {
        // The model isn't kept in git, and without it nothing is offered.
        let model = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sourced/Evidence/Model/TrialLabels.mlpackage")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: model.path), "no model on this computer")
        let app = search("does creatine help memory")
        let offer = app.buttons["evidence.open"]
        XCTAssert(offer.waitForExistence(timeout: 5))
        offer.tap()
        let close = app.buttons["evidence.close"]
        XCTAssert(close.waitForExistence(timeout: 10))
        // Real trials from PubMed, kept as a picture to look at.
        if let folder = ProcessInfo.processInfo.environment["SHOTS"] {
            _ = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Read all'")).firstMatch.waitForExistence(timeout: 60)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/real.png"))
        }
        close.tap()
        XCTAssert(offer.waitForExistence(timeout: 5))
    }

    func testAVagueQuestionDoesNot() {
        XCTAssertFalse(search("best rep range hypertrophy").buttons["evidence.open"].exists)
    }
}
