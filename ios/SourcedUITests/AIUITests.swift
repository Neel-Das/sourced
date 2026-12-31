import XCTest

/// Connecting an AI and reading what it wrote, against stand-ins for ChatGPT,
/// Claude and Groq. The sign-in goes through the app's real listener.
final class AIUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ connected: String, _ extra: [String] = []) {
        app.launchArguments = ["-hasOnboarded", "YES", "-SOURCED_FRESH_TABS", "YES",
                               "-aiStub", connected] + mockSearch + extra
        app.launch()
    }

    private func openAI() {
        let home = app.buttons["home.settings"]
        XCTAssert(home.waitForExistence(timeout: 15))
        home.tap()
        let row = app.buttons["settings.ai"]
        XCTAssert(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssert(app.buttons["ai.chatGPT"].waitForExistence(timeout: 5))
    }

    private func assertNoneInUse(line: UInt = #line) {
        XCTAssertFalse(app.buttons["ai.chatGPT"].isSelected || app.buttons["ai.key"].isSelected, line: line)
    }

    private func assertInUse(_ id: String, line: UInt = #line) {
        let row = app.buttons["ai.\(id)"]
        let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: row)
        wait(for: [selected], timeout: 10)
        XCTAssertEqual(["chatGPT", "key"].filter { app.buttons["ai.\($0)"].isSelected }, [id], line: line)
    }

    private func snap(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: "\(folder)/ai-\(name).png"))
    }

    func testConnectingAndLeavingChatGPT() {
        launch("none")
        openAI()
        assertNoneInUse()
        snap("none")
        app.buttons["ai.chatGPT"].tap()

        // The first time only, say whose usage this is.
        let notice = app.alerts["You're using your ChatGPT plan"]
        XCTAssert(notice.waitForExistence(timeout: 15))
        snap("notice")
        notice.buttons["Got it"].tap()
        assertInUse("chatGPT")
        XCTAssert(app.buttons["ai.manageUsage"].exists)
        snap("chatgpt")


        app.buttons["ai.chatGPT.options"].tap()
        app.buttons["Disconnect"].tap()
        app.alerts.buttons["Disconnect"].tap()
        XCTAssert(app.buttons["ai.chatGPT.options"].waitForNonExistence(timeout: 10))
        assertNoneInUse()

        // The registration is remembered, so the account is offered again.
        app.buttons["ai.chatGPT"].tap()
        let account = app.buttons["reader@example.com"]
        XCTAssert(account.waitForExistence(timeout: 5))
        snap("accounts")
        account.tap()
        assertInUse("chatGPT")
        XCTAssertFalse(notice.exists)
    }

    func testAddingAClaudeKey() {
        launch("none")
        openAI()
        app.buttons["ai.key"].tap()
        let field = app.secureTextFields["ai.key.field"]
        XCTAssert(field.waitForExistence(timeout: 5))
        snap("key")
        field.tap()
        field.typeText("sk-ant-api03-this-one-is-wrong")
        app.buttons["ai.key.add"].tap()
        XCTAssert(app.staticTexts["ai.key.problem"].waitForExistence(timeout: 10))
        snap("key-wrong")

        app.buttons["ai.key.close"].tap()
        app.buttons["ai.key"].tap()
        XCTAssert(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("sk-ant-api03-stub-key-that-works")
        app.buttons["ai.key.add"].tap()
        XCTAssert(field.waitForNonExistence(timeout: 10))
        assertInUse("key")
        snap("claude")
    }

    /// Any company's key works. Most say whose they are by how they start.
    func testAddingAnotherCompanysKey() {
        launch("none")
        openAI()
        app.buttons["ai.key"].tap()
        let field = app.secureTextFields["ai.key.field"], company = app.buttons["ai.key.company"]
        XCTAssert(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("sk-0123456789abcdefghij")
        app.buttons["ai.key.add"].tap()
        XCTAssertEqual(app.staticTexts["ai.key.problem"].label, "Choose which company this key is from.")
        company.tap()
        snap("companies")
        app.buttons["Another company"].tap()
        XCTAssert(app.textFields["ai.key.address"].waitForExistence(timeout: 5))
        snap("key-other")

        app.buttons["ai.key.close"].tap()
        app.buttons["ai.key"].tap()
        XCTAssert(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("gsk_stub-key-that-works")
        XCTAssertEqual(company.value as? String, "Groq")
        snap("key-groq")
        app.buttons["ai.key.add"].tap()
        XCTAssert(field.waitForNonExistence(timeout: 10))
        assertInUse("key")
        snap("groq")
    }

    // MARK: Permission

    func testASynthesisAsksBeforeSending() {
        launch("chatGPT", ["-aiStubAsks", "YES"])
        synthesize()
        let allow = app.buttons["ai.permission.allow"]
        XCTAssert(allow.waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["Send this to OpenAI?"].exists || app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Send this to OpenAI?'")).firstMatch.exists)
        snap("permission")
        app.buttons["ai.permission.decline"].tap()
        XCTAssert(allow.waitForNonExistence(timeout: 5))
        app.buttons["bar.synthesize"].tap()
        XCTAssert(allow.waitForExistence(timeout: 10), "declining isn't remembered as a yes")
        allow.tap()
        XCTAssert(app.staticTexts["summary.writer"].waitForExistence(timeout: 20))
    }

    func testAPaperAsksBeforeSending() {
        launch("chatGPT", ["-aiStubAsks", "YES"])
        openPaper()
        let ask = app.buttons["explain.permission"]
        XCTAssert(ask.waitForExistence(timeout: 20))
        snap("paper-permission")
        ask.tap()
        let allow = app.buttons["ai.permission.allow"]
        XCTAssert(allow.waitForExistence(timeout: 5))
        snap("paper-permission-sheet")
        allow.tap()
        XCTAssert(app.staticTexts["From the abstract."].firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(ask.exists)
    }

    func testPermissionAtTheLargestText() {
        launch("chatGPT", ["-aiStubAsks", "YES", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        openPaper()
        let ask = app.buttons["explain.permission"]
        XCTAssert(ask.waitForExistence(timeout: 20))
        for _ in 0..<12 where !ask.isHittable { app.swipeUp(velocity: .slow) }
        ask.tap()
        let decline = app.buttons["ai.permission.decline"]
        XCTAssert(decline.waitForExistence(timeout: 5))
        snap("permission-large")
        for _ in 0..<12 where !decline.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssert(decline.isHittable)
        snap("permission-large-end")
    }

    func testLargestTextReachesEverything() {
        launch("chatGPT,claude", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        openAI()
        snap("large")
        let last = app.buttons["ai.key.options"]
        for _ in 0..<12 where !last.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssert(last.isHittable)
        snap("large-end")
    }

    // MARK: Writing

    private func search(_ question: String) {
        let field = app.textFields["search.field"]
        if !field.waitForExistence(timeout: 5) { app.buttons["bar.search"].tap() }
        XCTAssert(field.waitForExistence(timeout: 10))
        field.tap()
        // A question already answered on this simulator would open its saved
        // synthesis instead of asking for a new one.
        field.typeText(question + "\n")
    }

    private func synthesize() {
        search("does creatine affect kidney function \(Int.random(in: 1000...9999))")
        let button = app.buttons["bar.synthesize"]
        XCTAssert(button.waitForExistence(timeout: 20))
        button.tap()
    }

    func testSynthesisSaysWhoWroteIt() {
        launch("chatGPT")
        synthesize()
        let writer = app.staticTexts["summary.writer"]
        XCTAssert(writer.waitForExistence(timeout: 20))
        XCTAssertEqual(writer.label, "Written with your ChatGPT plan.")
        for _ in 0..<6 where !writer.isHittable { app.swipeUp() }
        snap("written")
    }

    /// With no AI connected, asking for a synthesis is where to connect one.
    func testConnectingOnTheWayToASynthesis() {
        launch("none")
        synthesize()
        let connect = app.buttons["ai.chatGPT"]
        XCTAssert(connect.waitForExistence(timeout: 10))
        snap("synthesis-connect")
        connect.tap()
        let notice = app.alerts["You're using your ChatGPT plan"]
        XCTAssert(notice.waitForExistence(timeout: 15))
        notice.buttons["Got it"].tap()
        XCTAssert(app.staticTexts["summary.writer"].waitForExistence(timeout: 20))
    }

    private func openPaper() {
        search("best rep range for hypertrophy")
        let paper = app.buttons["paper.1"]
        XCTAssert(paper.waitForExistence(timeout: 20))
        paper.tap()
    }

    func testConnectingFromAPaper() {
        launch("none")
        openPaper()
        let connect = app.buttons["explain.connect"]
        XCTAssert(connect.waitForExistence(timeout: 20))
        snap("paper-connect")
        connect.tap()
        let chatGPT = app.buttons["ai.chatGPT"]
        XCTAssert(chatGPT.waitForExistence(timeout: 10))
        chatGPT.tap()
        let notice = app.alerts["You're using your ChatGPT plan"]
        XCTAssert(notice.waitForExistence(timeout: 15))
        notice.buttons["Got it"].tap()
        app.buttons["ai.connect.close"].tap()
        XCTAssert(app.staticTexts["From the abstract."].firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(connect.exists)
    }

    func testTheDevicesOwnAIReadsAPaper() {
        launch("none", ["-aiStubDevice", "YES"])
        openPaper()
        let note = app.staticTexts["Written on this device from the abstract. AI can make mistakes."].firstMatch
        XCTAssert(note.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["explain.connect"].exists || app.buttons["explain.permission"].exists)
        snap("paper-device")
    }

    func testPaperPageOffersTheOtherAI() {
        launch("chatGPT,claude", ["-aiStubAnswer", "limit"])
        openPaper()
        let instead = app.buttons["ai.failure.other"]
        XCTAssert(instead.waitForExistence(timeout: 20))
        XCTAssert(app.buttons["ai.failure.usage"].isHittable)
        XCTAssertFalse(app.buttons["ai.failure.retry"].exists)
        snap("paper-limit")
        instead.tap()
        XCTAssert(instead.waitForNonExistence(timeout: 20))
        XCTAssert(app.staticTexts["From the abstract."].firstMatch.waitForExistence(timeout: 10))
    }

    func testUsageLimitOffersTheOtherAI() {
        launch("chatGPT,claude", ["-aiStubAnswer", "limit"])
        synthesize()
        let instead = app.buttons["ai.failure.other"]
        XCTAssert(instead.waitForExistence(timeout: 20))
        XCTAssert(app.buttons["ai.failure.usage"].exists)
        snap("limit")
        instead.tap()
        let writer = app.staticTexts["summary.writer"]
        XCTAssert(writer.waitForExistence(timeout: 20))
        XCTAssertEqual(writer.label, "Written with your Claude API key.")
    }
}
