import Network
import XCTest
@testable import Sourced

/// Everything between "Continue with ChatGPT" and a stored sign-in.
final class AISignInTests: XCTestCase {
    private var openAI: StubOpenAI!
    private var store: MemoryCredentialStore!
    private let redirect = URL(string: "http://127.0.0.1:1455/auth/callback")!

    override func setUp() {
        let openAI = StubOpenAI()
        self.openAI = openAI
        store = MemoryCredentialStore()
        StubProtocol.handler = { openAI.answer($0) }
    }

    override func tearDown() { StubProtocol.handler = nil }

    private var session: ChatGPTSession {
        ChatGPTSession(store: store, http: ProviderHTTP(session: StubProtocol.session))
    }

    private func record(clientID: String = "oaiapp_stub", subject: String = "user-stub") -> ChatGPTRecord {
        ChatGPTRecord(clientID: clientID, issuer: ChatGPT.issuer, subject: subject,
                      email: "reader@example.com", idToken: "old-token")
    }

    private func query(_ url: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!
            .queryItems!.map { ($0.name, $0.value ?? "") })
    }

    // MARK: Request

    /// The worked example in RFC 7636, appendix B.
    func testPKCEChallengeMatchesTheStandard() {
        XCTAssertEqual(SignInAttempt.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                       "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testEverySecretIsFreshAndLongEnough() {
        let a = SignInAttempt(hostID: "h", redirect: redirect), b = SignInAttempt(hostID: "h", redirect: redirect)
        XCTAssertEqual(Set([a.state, a.nonce, a.verifier, b.state, b.nonce, b.verifier]).count, 6)
        XCTAssertGreaterThanOrEqual(a.verifier.count, 43)
    }

    func testFirstSignInRegisters() {
        let attempt = SignInAttempt(hostID: "urn:uuid:1", redirect: redirect)
        let sent = query(attempt.url)
        XCTAssertTrue(attempt.url.absoluteString.hasPrefix("https://auth.openai.com/api/accounts/authorize?"))
        XCTAssertEqual(sent, [
            "client_id": "dynamic_agent_client", "agent_name_hint": "Sourced",
            "ext_agent_host_id": "urn:uuid:1", "response_type": "code",
            "redirect_uri": redirect.absoluteString,
            "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
            "resource": "https://api.openai.com/v1", "state": attempt.state, "nonce": attempt.nonce,
            "code_challenge_method": "S256", "code_challenge": SignInAttempt.challenge(for: attempt.verifier),
        ])
    }

    func testSigningInAgainReusesTheRegistration() {
        let sent = query(SignInAttempt(hostID: "h", redirect: redirect, record: record()).url)
        XCTAssertEqual(sent["client_id"], "oaiapp_stub")
        XCTAssertEqual(sent["id_token_hint"], "old-token")
        XCTAssertEqual(sent["login_hint"], "reader@example.com")
        XCTAssertNil(sent["agent_name_hint"])
        XCTAssertNil(sent["prompt"])
        var declined = record()
        declined.needsConsent = true
        XCTAssertEqual(query(SignInAttempt(hostID: "h", redirect: redirect, record: declined).url)["prompt"], "consent")
    }

    // MARK: Callback

    private func accept(_ query: String, path: String = "/auth/callback",
                        record: ChatGPTRecord? = nil) throws -> (code: String, clientID: String) {
        try SignInAttempt(hostID: "h", redirect: redirect, record: record, state: "s")
            .accept(URLComponents(string: "\(path)?\(query)")!)
    }

    private func assertRejects(_ query: String, path: String = "/auth/callback", record: ChatGPTRecord? = nil,
                               _ expected: SignInError, line: UInt = #line) {
        XCTAssertThrowsError(try accept(query, path: path, record: record), line: line) {
            XCTAssertEqual($0 as? SignInError, expected, line: line)
        }
    }

    func testCallback() throws {
        let new = try accept("code=c&state=s&client_id=oaiapp_1&scope=openid+email")
        XCTAssertEqual(new.code, "c")
        XCTAssertEqual(new.clientID, "oaiapp_1")
        XCTAssertEqual(try accept("code=c&state=s", record: record()).clientID, "oaiapp_stub")

        assertRejects("code=c&state=other&client_id=x", .stateMismatch)
        assertRejects("code=c&client_id=x", .stateMismatch)
        assertRejects("error=access_denied", .stateMismatch)
        assertRejects("error=access_denied&state=s", .denied)
        assertRejects("error=server_error&state=s", .refused)
        assertRejects("state=s&client_id=x", .invalidReply)
        assertRejects("code=&state=s&client_id=x", .invalidReply)
        assertRejects("code=c&state=s", .invalidReply)
        assertRejects("code=c&state=s&client_id=dynamic_agent_client", .invalidReply)
        assertRejects("code=c&code=d&state=s&client_id=x", .invalidReply)
        assertRejects("code=c&state=s&client_id=other", record: record(), .differentAccount)
        assertRejects("code=c&state=s&client_id=x", path: "/callback", .invalidReply)
    }

    // MARK: ID token

    private func validate(_ token: String, keys: [String: Any]? = nil, now: Date = .now) throws -> IDToken {
        let set = try JSONDecoder().decode(KeySet.self, from: JSONSerialization.data(
            withJSONObject: keys ?? openAI.keySet))
        return try IDToken(validating: token, keys: set, clientID: "me", nonce: "n", now: now)
    }

    private func assertRejects(_ token: String, keys: [String: Any]? = nil,
                               _ expected: IDToken.Rejection, line: UInt = #line) {
        XCTAssertThrowsError(try validate(token, keys: keys), line: line) {
            XCTAssertEqual($0 as? IDToken.Rejection, expected, line: line)
        }
    }

    func testIDToken() throws {
        openAI.nonce = "n"
        let good = openAI.idToken(client: "me")
        XCTAssertEqual(try validate(good).subject, "user-stub")
        XCTAssertEqual(try validate(good).email, "reader@example.com")
        XCTAssertNoThrow(try validate(openAI.idToken(client: "me", changing: ["aud": ["me"]])))
        XCTAssertNoThrow(try validate(openAI.idToken(client: "me", changing: ["aud": ["me", "x"], "azp": "me"])))

        assertRejects(openAI.idToken(client: "someone-else"), .wrongAudience)
        assertRejects(openAI.idToken(client: "me", changing: ["aud": ["me", "x"]]), .wrongAudience)
        assertRejects(openAI.idToken(client: "me", changing: ["iss": "https://example.com"]), .wrongIssuer)
        assertRejects(openAI.idToken(client: "me", changing: ["exp": Date.now.timeIntervalSince1970 - 120]), .expired)
        assertRejects(openAI.idToken(client: "me", changing: ["nonce": "old"]), .wrongNonce)
        assertRejects(openAI.idToken(client: "me", changing: ["sub": ""]), .malformed)
    }

    func testTamperedIDTokenIsRejected() throws {
        openAI.nonce = "n"
        let good = openAI.idToken(client: "me").split(separator: ".").map(String.init)
        let other = openAI.idToken(client: "me", changing: ["sub": "attacker"]).split(separator: ".").map(String.init)
        assertRejects([good[0], other[1], good[2]].joined(separator: "."), .badSignature)
        assertRejects(good.joined(separator: "."), keys: StubOpenAI().keySet, .badSignature)
        assertRejects(good.joined(separator: "."), keys: ["keys": []], .unknownKey)
        let unsigned = Data(#"{"alg":"none"}"#.utf8).base64URL
        assertRejects("\(unsigned).\(good[1]).", .malformed)
        assertRejects("not a token", .malformed)
    }

    // MARK: Listener

    func testListenerAnswersOnceAndClosesThePage() async throws {
        let got = expectation(description: "callback")
        let listener = LoopbackListener(path: "/auth/callback") {
            XCTAssertEqual($0.queryItems?.first?.value, "c d")
            got.fulfill()
        }
        let url = try await listener.start(preferredPort: 0)
        XCTAssertEqual(url.host(), "127.0.0.1")

        let origin = url.absoluteString.replacingOccurrences(of: "/auth/callback", with: "")
        let (_, icon) = try await URLSession.shared.data(from: URL(string: origin + "/favicon.ico")!)
        XCTAssertEqual((icon as? HTTPURLResponse)?.statusCode, 404)

        let (page, reply) = try await URLSession.shared.data(from: URL(string: url.absoluteString + "?code=c%20d")!)
        XCTAssertEqual((reply as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertTrue(String(decoding: page, as: UTF8.self).contains("You can close this page"))
        await fulfillment(of: [got], timeout: 2)
        do {
            _ = try await URLSession.shared.data(from: URL(string: url.absoluteString + "?code=again")!)
            XCTFail("answered twice")
        } catch {}
    }

    func testListenerMovesToAnotherPortWhenOneIsBusy() async throws {
        let first = LoopbackListener(path: "/a") { _ in }, second = LoopbackListener(path: "/a") { _ in }
        defer { first.stop(); second.stop() }
        let taken = try await first.start(preferredPort: 0)
        let other = try await second.start(preferredPort: UInt16(taken.port!))
        XCTAssertNotEqual(taken.port, other.port)
    }

    func testListenerReopensOnTheSamePort() async throws {
        let got = expectation(description: "callback")
        let listener = LoopbackListener(path: "/a") { _ in got.fulfill() }
        let url = try await listener.start(preferredPort: 0)
        await listener.reopen()
        _ = try await URLSession.shared.data(from: url)
        await fulfillment(of: [got], timeout: 2)
    }

    /// Browsers open spare connections, and other apps can too.
    func testIdleConnectionsDoNotBlockTheReply() async throws {
        let got = expectation(description: "callback")
        let listener = LoopbackListener(path: "/a") { _ in got.fulfill() }
        let url = try await listener.start(preferredPort: 0)
        let idle = (0..<12).map { _ in
            NWConnection(host: "127.0.0.1", port: .init(integerLiteral: UInt16(url.port!)), using: .tcp)
        }
        idle.forEach { $0.start(queue: .global()) }
        defer { idle.forEach { $0.cancel() } }
        try await Task.sleep(for: .milliseconds(500))
        _ = try? await URLSession.shared.data(from: url)
        await fulfillment(of: [got], timeout: 3)
    }

    // MARK: End to end

    @MainActor
    func testJunkAtTheListenerDoesNotEndTheSignIn() async throws {
        let (saved, _) = try await signIn(.isInterrupted)
        XCTAssertEqual(saved.subject, "user-stub")
    }

    @MainActor
    private func signIn(_ behaviour: StubBrowser.Behaviour = .allows, record: ChatGPTRecord? = nil,
                        timeout: Duration = .seconds(20)) async throws -> (ChatGPTRecord, StubBrowser) {
        let browser = StubBrowser(openAI: openAI)
        browser.behaviour = behaviour
        defer { XCTAssertTrue(browser.isClosed) }
        let result = try await ChatGPTSignIn(session: session, browser: browser, port: 0, timeout: timeout).run(record)
        return (result, browser)
    }

    @MainActor
    private func assertSignInFails(_ behaviour: StubBrowser.Behaviour, record: ChatGPTRecord? = nil,
                                   timeout: Duration = .seconds(20), _ expected: SignInError,
                                   line: UInt = #line) async {
        do {
            _ = try await signIn(behaviour, record: record, timeout: timeout)
            XCTFail("signed in", line: line)
        } catch { XCTAssertEqual(error as? SignInError, expected, line: line) }
        XCTAssertNil(ChatGPTSession.records(in: store).first { $0.tokens != nil }, line: line)
    }

    @MainActor
    func testSignInEndToEnd() async throws {
        let (saved, browser) = try await signIn()
        XCTAssertEqual(saved.clientID, "oaiapp_stub")
        XCTAssertEqual(saved.subject, "user-stub")
        XCTAssertEqual(saved.tokens?.scopes.contains(ChatGPT.planScope), true)
        XCTAssertEqual(ChatGPTSession.records(in: store), [saved])

        // The host ID is chosen once and stays.
        let host = query(browser.opened!)["ext_agent_host_id"]!
        XCTAssertNotNil(host.wholeMatch(of: /urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/))
        let (_, again) = try await signIn(record: saved)
        XCTAssertEqual(query(again.opened!)["ext_agent_host_id"], host)
    }

    @MainActor
    func testSignInFailures() async {
        await assertSignInFails(.closes, .cancelled)
        await assertSignInFails(.denies, .denied)
        // Not our reply, so it is ignored rather than allowed to end the attempt.
        await assertSignInFails(.forgesState, timeout: .milliseconds(500), .timedOut)
        await assertSignInFails(.waits, timeout: .milliseconds(50), .timedOut)
        await assertSignInFails(.allows, record: record(subject: "someone-else"), .differentAccount)
        StubProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        await assertSignInFails(.waits, .offline)
    }

    /// Signed in, but plan use wasn't allowed: remember who, use nothing.
    @MainActor
    func testMissingPlanPermission() async throws {
        openAI.scopes = "openid profile email"
        await assertSignInFails(.allows, .planUseOff)
        let kept = try XCTUnwrap(ChatGPTSession.records(in: store).first)
        XCTAssertTrue(kept.needsConsent)
        XCTAssertEqual(kept.clientID, "oaiapp_stub")
    }

    @MainActor
    func testLeavingCancelsTheSignIn() async {
        let browser = StubBrowser(openAI: openAI)
        browser.behaviour = .waits
        let signIn = ChatGPTSignIn(session: session, browser: browser, port: 0)
        let task = Task { try await signIn.run(nil) }
        while browser.opened == nil { await Task.yield() }
        task.cancel()
        let result = await task.result
        XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as? SignInError, .cancelled) }
        XCTAssertTrue(browser.isClosed)
    }

    /// Leaving once the browser has answered doesn't throw the answer away.
    @MainActor
    func testLeavingAfterTheBrowserClosesStillConnects() async throws {
        let browser = StubBrowser(openAI: openAI)
        let signIn = ChatGPTSignIn(session: session, browser: browser, port: 0)
        let task = Task { try await signIn.run(nil) }
        while !browser.isClosed { await Task.yield() }
        task.cancel()
        let saved = try await task.value
        XCTAssertNotNil(saved.tokens)
        XCTAssertEqual(ChatGPTSession.records(in: store), [saved])
    }

    /// The ID from a failed registration is good for one more try, not for ever.
    @MainActor
    func testAFailedRegistrationIsReusedOnce() async {
        var ids: [String] = []
        let session = session
        let openAI = openAI!
        StubProtocol.handler = { request in
            if request.url == ChatGPT.token { return (400, Data(#"{"error":"invalid_grant"}"#.utf8)) }
            return openAI.answer(request)
        }
        for _ in 0..<3 {
            let browser = StubBrowser(openAI: openAI)
            _ = try? await ChatGPTSignIn(session: session, browser: browser, port: 0).run(nil)
            ids.append(query(browser.opened!)["client_id"]!)
        }
        XCTAssertEqual(ids, [ChatGPT.registrationClientID, "oaiapp_stub", ChatGPT.registrationClientID])
    }
}
