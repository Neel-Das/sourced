import XCTest
@testable import Sourced

/// Using a connected AI: renewing, streaming, failing and stopping.
final class AIWritingTests: XCTestCase {
    /// Counts and answers requests from any thread.
    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [URLRequest] = []
        var requests: [URLRequest] { lock.withLock { seen } }

        func note(_ request: URLRequest) -> Int {
            lock.withLock {
                var copy = request
                copy.httpBody = request.sentBody
                seen.append(copy)
                return seen.filter { $0.url == request.url }.count
            }
        }

        func count(_ path: String) -> Int { requests.filter { $0.url!.path == path }.count }
    }

    private var store: MemoryCredentialStore!
    private var defaults: UserDefaults!
    private var server: Server!
    private let suite = "AIWritingTests"

    override func setUp() {
        store = MemoryCredentialStore()
        server = Server()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        defaults.set(true, forKey: "ai.installed")
    }

    override func tearDown() { StubProtocol.handler = nil }

    private var http: ProviderHTTP { ProviderHTTP(session: StubProtocol.session) }
    private var session: ChatGPTSession { ChatGPTSession(store: store, http: http) }
    private let prompt = AIPrompt(system: "s", user: "say \"__schema__\"",
                                  schema: Data(#"{"type":"object","properties":{"z":1,"a":2}}"#.utf8),
                                  maxTokens: 100)

    private func connectChatGPT(expiresIn: TimeInterval = 3600) {
        var record = ChatGPTRecord(clientID: "mine", issuer: ChatGPT.issuer, subject: "me",
                                   email: "reader@example.com", idToken: "id")
        record.tokens = .init(access: "a0", refresh: "r0", type: "Bearer", scopes: [ChatGPT.planScope],
                              savedAt: .now, expiresAt: .now.addingTimeInterval(expiresIn))
        try? store.write(JSONEncoder().encode([record]), to: .chatGPT)
    }

    private var saved: ChatGPTRecord? { ChatGPTSession.records(in: store).first }

    private static func json(_ text: String, _ status: Int = 200) -> StubProtocol.Reply { (status, Data(text.utf8)) }
    private static func stream(_ events: String...) -> StubProtocol.Reply {
        json(events.map { "data: \($0)\n\n" }.joined())
    }
    private static let models = json(#"""
        {"models":[{"slug":"hidden-mini","visibility":"hide"},{"slug":"big","visibility":"list"},
        {"slug":"small-mini","visibility":"list"}]}
        """#)
    private static let done = stream(
        #"{"type":"response.output_text.delta","output_index":1,"delta":"{\"a\":"}"#,
        #"{"type":"response.output_text.delta","output_index":1,"delta":"1}"}"#,
        #"{"type":"response.completed","response":{}}"#)

    /// A whole answer from ChatGPT.
    private static func written(_ answer: String) -> StubProtocol.Reply {
        let delta = String(decoding: try! JSONEncoder().encode(answer), as: UTF8.self)
        return stream(#"{"type":"response.output_text.delta","delta":\#(delta)}"#, #"{"type":"response.completed","response":{}}"#)
    }

    private func assertFails(_ reason: AIFailure.Reason, line: UInt = #line,
                             _ work: () async throws -> some Any) async {
        do { _ = try await work(); XCTFail("succeeded", line: line) }
        catch { XCTAssertEqual((error as? AIFailure)?.reason, reason, "\(error)", line: line) }
    }

    // MARK: Keychain

    func testKeychainRoundTrip() throws {
        let keychain = Keychain(service: "com.sourced.app.ai.tests")
        defer { CredentialItem.allCases.forEach(keychain.delete) }
        XCTAssertNil(keychain.read(.apiKey))
        try keychain.write(Data("one".utf8), to: .apiKey)
        try keychain.write(Data("two".utf8), to: .apiKey)
        XCTAssertEqual(keychain.read(.apiKey), Data("two".utf8))
        XCTAssertNil(keychain.read(.chatGPT))

        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecReturnAttributes: true,
                                      kSecAttrService: "com.sourced.app.ai.tests"]
        var found: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &found), errSecSuccess)
        XCTAssertEqual((found as? [CFString: Any])?[kSecAttrAccessible] as? String,
                       kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        keychain.delete(.apiKey)
        XCTAssertNil(keychain.read(.apiKey))
    }

    @MainActor
    func testFreshInstallForgetsLeftovers() throws {
        connectChatGPT()
        try store.write(Data("k".utf8), to: .apiKey)
        defaults.removePersistentDomain(forName: suite)
        XCTAssertNil(AIAccount(store: store, defaults: defaults, http: http).savedKey)
        XCTAssertNil(saved)
        try store.write(Data("k".utf8), to: .apiKey)
        XCTAssertNotNil(AIAccount(store: store, defaults: defaults, http: http).savedKey)
    }

    // MARK: Refresh

    func testRefreshRotatesOnceForManyCallers() async throws {
        connectChatGPT(expiresIn: 10)
        let server = server!
        StubProtocol.handler = {
            let n = server.note($0)
            return Self.json(#"{"access_token":"a\#(n)","refresh_token":"r\#(n)","expires_in":3600}"#)
        }
        let session = session
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<20 { group.addTask { try await session.accessToken() } }
            return try await group.reduce(into: Set()) { $0.insert($1) }
        }
        XCTAssertEqual(tokens, ["a1"])
        XCTAssertEqual(server.requests.count, 1)
        XCTAssertEqual(server.requests[0].sentForm, [
            "grant_type": "refresh_token", "client_id": "mine", "refresh_token": "r0",
            "resource": "https://api.openai.com/v1",
        ])
        XCTAssertEqual(saved?.tokens?.refresh, "r1")
        XCTAssertEqual(saved?.tokens?.scopes, [ChatGPT.planScope])

        _ = try await session.accessToken(replacing: "a1")
        XCTAssertEqual(server.requests.last?.sentForm["refresh_token"], "r1")
        // A refusal of the old token doesn't spend the new one.
        _ = try await session.accessToken(replacing: "a1")
        XCTAssertEqual(server.requests.count, 2)
    }

    func testFinishedRefreshTokenSignsOutButKeepsTheRegistration() async {
        for body in [#"{"error":"invalid_grant"}"#, #"{"error":{"code":"refresh_token_reused"}}"#] {
            connectChatGPT(expiresIn: -10)
            StubProtocol.handler = { _ in Self.json(body, 400) }
            await assertFails(.disconnected) { try await self.session.accessToken() }
            XCTAssertNil(saved?.tokens)
            XCTAssertEqual(saved?.clientID, "mine")
        }
    }

    func testTroubleRenewingKeepsTheSignIn() async throws {
        connectChatGPT(expiresIn: 60)
        StubProtocol.handler = { _ in throw URLError(.timedOut) }
        let token = try await session.accessToken()
        XCTAssertEqual(token, "a0")
        StubProtocol.handler = { _ in Self.json("{}", 502) }
        _ = try? await session.accessToken(replacing: "a0")
        XCTAssertEqual(saved?.tokens?.refresh, "r0")
    }

    /// The old refresh token is spent once a new one arrives, so a Keychain
    /// that refuses the write must not cost the reader their sign-in.
    func testRenewalSurvivesAKeychainThatRefusesTheWrite() async throws {
        final class Stubborn: CredentialStore, @unchecked Sendable {
            let inner = MemoryCredentialStore()
            var refuses = false
            func read(_ item: CredentialItem) -> Data? { inner.read(item) }
            func write(_ data: Data, to item: CredentialItem) throws {
                if refuses { throw Keychain.Failure(status: errSecInteractionNotAllowed) }
                try inner.write(data, to: item)
            }
            func delete(_ item: CredentialItem) { inner.delete(item) }
        }
        connectChatGPT(expiresIn: -10)
        let stubborn = Stubborn()
        try stubborn.write(XCTUnwrap(store.read(.chatGPT)), to: .chatGPT)
        stubborn.refuses = true
        let server = server!
        StubProtocol.handler = {
            let n = server.note($0)
            return Self.json(#"{"access_token":"a\#(n)","refresh_token":"r\#(n)","expires_in":3600}"#)
        }
        let session = ChatGPTSession(store: stubborn, http: http)
        let first = try await session.accessToken()
        XCTAssertEqual(first, "a1")
        stubborn.refuses = false
        let second = try await session.accessToken()
        XCTAssertEqual(second, "a1")
        XCTAssertEqual(server.requests.count, 1)
        XCTAssertEqual(ChatGPTSession.records(in: stubborn).first?.tokens?.refresh, "r1")
    }

    func testSigningOutRevokesAndForgets() async {
        connectChatGPT()
        let server = server!
        StubProtocol.handler = {
            _ = server.note($0)
            return $0.url == ChatGPT.discovery
                ? Self.json(#"{"jwks_uri":"https://auth.openai.com/k","revocation_endpoint":"https://auth.openai.com/r"}"#)
                : (200, Data())
        }
        let confirmed = await session.signOut()
        XCTAssertTrue(confirmed)
        XCTAssertEqual(server.requests.last?.sentForm,
                       ["token": "r0", "token_type_hint": "refresh_token", "client_id": "mine"])
        XCTAssertNil(saved?.tokens)
        XCTAssertNil(saved?.idToken)
        XCTAssertEqual(saved?.clientID, "mine")

        // Forgotten before OpenAI is told, in case the app is closed meanwhile.
        connectChatGPT()
        let store = store!
        StubProtocol.handler = { _ in
            XCTAssertNil(ChatGPTSession.records(in: store).first?.tokens)
            throw URLError(.timedOut)
        }
        _ = await session.signOut()

        // Can't be told, or told to send the token elsewhere: still forgotten here.
        for bad in [#"{"jwks_uri":"x","revocation_endpoint":"https://example.com/r"}"#, "broken"] {
            connectChatGPT()
            StubProtocol.handler = { request in
                XCTAssertEqual(request.url, ChatGPT.discovery)
                return Self.json(bad)
            }
            let confirmed = await session.signOut()
            XCTAssertFalse(confirmed)
            XCTAssertNil(saved?.tokens)
        }
    }

    // MARK: Streams

    private func events(_ text: String) -> [String] {
        var parser = EventStreamParser()
        return Array(text.utf8).compactMap { parser.feed($0) }.map { String(decoding: $0, as: UTF8.self) }
    }

    func testEventStream() {
        XCTAssertEqual(events("event: x\ndata: a\n\ndata:b\n\n"), ["a", "b"])
        XCTAssertEqual(events("data: a\r\ndata: é\r\n\r\n: ping\r\n\r\ndata: c\r\r"), ["a\né", "c"])
        XCTAssertEqual(events("data: whole\n\ndata: cut off\n"), ["whole"])
        XCTAssertEqual(events("\n\nid: 1\n\n"), [])
    }

    func testChatGPTStream() throws {
        func read(_ events: String...) throws -> (Bool, String) {
            var reader = ResponsesReader()
            for event in events where try reader.read(Data(event.utf8)) { return (true, reader.text) }
            return (false, reader.text)
        }
        let note = #"{"type":"response.output_text.delta","output_index":0,"delta":"thinking"}"#
        let text = #"{"type":"response.output_text.delta","output_index":1,"delta":"{}"}"#
        XCTAssertTrue(try read(note, text, #"{"type":"response.completed"}"#) == (true, "{}"))
        XCTAssertTrue(try read(text, "not json", #"{"type":"new.event"}"#) == (false, "{}"))
        XCTAssertThrowsError(try read(text, #"{"type":"response.incomplete"}"#)) {
            XCTAssertEqual(($0 as? AIFailure)?.reason, .unfinished)
        }
        XCTAssertThrowsError(try read(#"{"type":"response.refusal.delta"}"#)) {
            XCTAssertEqual(($0 as? AIFailure)?.reason, .declined)
        }
        for failed in [
            #"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#,
            #"{"type":"error","code":"subscription_sharing_usage_limit_exceeded"}"#,
            #"{"type":"error","error":{"code":"subscription_sharing_usage_limit_exceeded"}}"#,
        ] {
            XCTAssertThrowsError(try read(text, failed)) {
                XCTAssertEqual(($0 as? HTTPProblem).map(ChatGPTWriter.failure)?.reason, .limitReached)
            }
        }
    }

    func testClaudeStream() throws {
        func read(stop: String?, extra: String = #"{"type":"ping"}"#) throws -> (Bool, String) {
            var reader = MessagesReader()
            var events = [
                #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#,
                #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"hm"}}"#,
                #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
                #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"{\"a\""}}"#,
                #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":":1}"}}"#,
                extra,
            ]
            if let stop {
                events += [#"{"type":"message_delta","delta":{"stop_reason":"\#(stop)"}}"#, #"{"type":"message_stop"}"#]
            }
            for event in events where try reader.read(Data(event.utf8)) { return (true, reader.text) }
            return (false, reader.text)
        }
        XCTAssertTrue(try read(stop: "end_turn") == (true, #"{"a":1}"#))
        XCTAssertFalse(try read(stop: nil).0)
        for (stop, reason) in [("max_tokens", AIFailure.Reason.unfinished), ("refusal", .declined),
                               ("schema_enforcement_failed", .unfinished)] {
            XCTAssertThrowsError(try read(stop: stop)) { XCTAssertEqual(($0 as? AIFailure)?.reason, reason) }
        }
        XCTAssertThrowsError(try read(stop: nil, extra: #"{"type":"error","error":{"type":"overloaded_error"}}"#)) {
            XCTAssertEqual(($0 as? HTTPProblem).map { KeyWriter.failure(for: $0, from: "Claude") }?.reason, .busy)
        }
    }

    // MARK: ChatGPT requests

    func testChatGPTRequestFollowsThePreviewRules() async throws {
        connectChatGPT()
        let server = server!
        StubProtocol.handler = {
            _ = server.note($0)
            return $0.url == ChatGPT.models ? Self.models : Self.done
        }
        let answer = try await ChatGPTWriter(session: session, http: http).write(prompt)
        XCTAssertEqual(String(decoding: answer, as: UTF8.self), #"{"a":1}"#)

        let request = try XCTUnwrap(server.requests.last)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer a0")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.sentBody) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["model", "instructions", "input", "store", "stream", "reasoning", "text"])
        XCTAssertEqual(body["model"] as? String, "small-mini")
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual(body["stream"] as? Bool, true)
        let input = try XCTUnwrap(body["input"] as? [[String: String]])
        XCTAssertEqual(input, [["role": "user", "content": prompt.user]])
        // The schema keeps the server's order, and only the slot was replaced.
        XCTAssertNotNil(request.sentBody.range(of: prompt.schema))
    }

    func testUnsupportedOptionsAreDropped() async throws {
        connectChatGPT()
        let server = server!
        StubProtocol.handler = { request in
            guard request.url == ChatGPT.responses else { return Self.models }
            let error = #"{"error":{"code":"subscription_sharing_unsupported_capability","param":"PARAM"}}"#
            switch server.note(request) {
            case 1: return Self.json(error.replacingOccurrences(of: "PARAM", with: "reasoning.effort"), 400)
            case 2: return Self.json(error.replacingOccurrences(of: "PARAM", with: "text.format"), 400)
            default: return Self.done
            }
        }
        _ = try await ChatGPTWriter(session: session, http: http).write(prompt)
        let last = try JSONSerialization.jsonObject(with: server.requests.last!.sentBody) as? [String: Any]
        XCTAssertNil(last?["reasoning"])
        XCTAssertNil(last?["text"])
        XCTAssertEqual((last?["instructions"] as? String)?.contains(#""z":1"#), true)
        XCTAssertEqual(server.requests.count, 3)
    }

    /// The same model again would be the same refusal.
    func testAnUnsupportedModelIsReplaced() async throws {
        connectChatGPT()
        let server = server!
        StubProtocol.handler = { request in
            guard request.url == ChatGPT.responses else { return Self.models }
            _ = server.note(request)
            guard String(decoding: request.sentBody, as: UTF8.self).contains("small-mini") else { return Self.done }
            return Self.json(#"{"error":{"code":"subscription_sharing_unsupported_capability","param":"model"}}"#, 400)
        }
        let writer = ChatGPTWriter(session: session, http: http)
        _ = try await writer.write(prompt)
        XCTAssertEqual(server.requests.count, 2)
        _ = try await writer.write(prompt)
        XCTAssertEqual(server.requests.count, 3)
    }

    func testChatGPTFailures() async {
        let cases: [(Int, String, AIFailure.Reason, Int)] = [
            (429, #"{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}"#, .limitReached, 1),
            (403, #"{"error":{"code":"subscription_sharing_user_not_eligible"}}"#, .notAllowed, 1),
            (403, #"{"detail":"region"}"#, .notAllowed, 1),
            (503, #"{"detail":"routing"}"#, .busy, 3),
            (400, #"{"error":{"code":"other"}}"#, .unexpected, 1),
        ]
        for (status, body, reason, sends) in cases {
            connectChatGPT()
            let server = Server()
            StubProtocol.handler = { request in
                guard request.url == ChatGPT.responses else { return Self.models }
                _ = server.note(request)
                return Self.json(body, status)
            }
            await assertFails(reason) { try await ChatGPTWriter(session: self.session, http: self.http).write(self.prompt) }
            XCTAssertEqual(server.requests.count, sends, body)
            XCTAssertNotNil(saved?.tokens, "signed out over \(status)")
        }
        for cut in [Self.stream(#"{"type":"response.output_text.delta","delta":"{}"}"#),
                    Self.stream(#"{"type":"response.completed"}"#)] {
            StubProtocol.handler = { $0.url == ChatGPT.responses ? cut : Self.models }
            await assertFails(.unfinished) { try await ChatGPTWriter(session: self.session, http: self.http).write(self.prompt) }
        }
        StubProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        await assertFails(.offline) { try await ChatGPTWriter(session: self.session, http: self.http).write(self.prompt) }
    }

    func testRefusedTokenIsRenewedOnce() async throws {
        connectChatGPT()
        let server = server!
        StubProtocol.handler = { request in
            _ = server.note(request)
            if request.url == ChatGPT.token { return Self.json(#"{"access_token":"a1","refresh_token":"r1"}"#) }
            if request.url == ChatGPT.models { return Self.models }
            return request.value(forHTTPHeaderField: "Authorization") == "Bearer a1"
                ? Self.done : Self.json(#"{"detail":"no"}"#, 401)
        }
        _ = try await ChatGPTWriter(session: session, http: http).write(prompt)
        XCTAssertEqual(server.count("/v1/responses"), 2)

        StubProtocol.handler = { request in
            request.url == ChatGPT.token ? Self.json(#"{"access_token":"a2","refresh_token":"r2"}"#)
                : request.url == ChatGPT.models ? Self.models : Self.json("{}", 401)
        }
        await assertFails(.notAccepted) { try await ChatGPTWriter(session: self.session, http: self.http).write(self.prompt) }
        XCTAssertEqual(saved?.tokens?.refresh, "r2")
    }

    // MARK: Claude

    func testClaudeKeyChecks() async throws {
        let writer = KeyWriter(store: store, http: http)
        let server = server!
        StubProtocol.handler = { _ = server.note($0); return Self.json("{}", 401) }
        func assertRefuses(_ key: String, _ expected: KeyWriter.KeyError, line: UInt = #line) async {
            do { try await writer.add(key, company: .anthropic); XCTFail("added", line: line) }
            catch { XCTAssertEqual(error as? KeyWriter.KeyError, expected, line: line) }
            XCTAssertNil(store.read(.apiKey), line: line)
        }
        await assertRefuses("sk-proj-somebody-elses-key-entirely", .belongsTo("OpenAI"))
        await assertRefuses("nothing-like-a-claude-key", .notAKey)
        await assertRefuses("sk-ant-api03-with spaces in it here", .notAKey)
        await assertRefuses("sk-ant-oat01-aaaaaaaaaaaaaaaaaaaa", .subscription)
        await assertRefuses("sk-ant-admin01-aaaaaaaaaaaaaaaaaa", .admin)
        XCTAssertEqual(server.requests.count, 0, "a wrong paste was sent")
        await assertRefuses("sk-ant-api03-aaaaaaaaaaaaaaaaaaa", .rejected("Claude"))
        StubProtocol.handler = { _ in Self.json("{}", 529) }
        await assertRefuses("sk-ant-api03-aaaaaaaaaaaaaaaaaaa", .busy("Claude"))
        StubProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        await assertRefuses("sk-ant-api03-aaaaaaaaaaaaaaaaaaa", .offline("Claude"))

        StubProtocol.handler = { _ = server.note($0); return Self.json(#"{"data":[]}"#) }
        try await writer.add("  sk-ant-api03-aaaaaaaaaaaaaaaaaaa\n", company: .anthropic)
        XCTAssertEqual(writer.saved, SavedKey(company: .anthropic, key: "sk-ant-api03-aaaaaaaaaaaaaaaaaaa", model: "claude-haiku-5-5"))
        XCTAssertEqual(server.requests.last?.url?.absoluteString, "https://api.anthropic.com/v1/models?limit=1")
        XCTAssertEqual(server.requests.last?.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
    }

    func testClaudeRequestAndFailures() async throws {
        let writer = KeyWriter(store: store, http: http)
        try store.write(Data("k".utf8), to: .apiKey)
        let server = server!
        StubProtocol.handler = {
            _ = server.note($0)
            return Self.stream(#"{"type":"content_block_delta","delta":{"type":"text_delta","text":"{}"}}"#,
                               #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#, #"{"type":"message_stop"}"#)
        }
        _ = try await writer.write(prompt)
        let request = server.requests[0]
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "k")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.sentBody) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["model", "max_tokens", "stream", "system", "messages", "output_config"])
        XCTAssertEqual((body["output_config"] as? [String: Any])?["effort"] as? String, "low")

        let cases: [(Int, String, AIFailure.Reason)] = [
            (402, "billing_error", .needsCredit), (403, "permission_error", .notAllowed),
            (404, "not_found_error", .notAllowed), (429, "rate_limit_error", .busy),
            (529, "overloaded_error", .busy), (400, "invalid_request_error", .unexpected),
        ]
        for (status, type, reason) in cases {
            StubProtocol.handler = { _ in Self.json(#"{"error":{"type":"\#(type)"}}"#, status) }
            await assertFails(reason) { try await writer.write(self.prompt) }
        }
        StubProtocol.handler = { _ in
            Self.json(#"{"error":{"type":"rate_limit_error","details":{"error_code":"enforced_spend_limit_reached"}}}"#, 429)
        }
        await assertFails(.limitReached) { try await writer.write(self.prompt) }
        XCTAssertNotNil(store.read(.apiKey))
        StubProtocol.handler = { _ in Self.json(#"{"error":{"type":"authentication_error"}}"#, 401) }
        await assertFails(.disconnected) { try await writer.write(self.prompt) }
        XCTAssertNil(store.read(.apiKey))
    }

    /// A refusal of the old key, arriving late, says nothing about the new one.
    func testReplacingAKeyMidRequestKeepsTheNewOne() async throws {
        let store = store!
        try store.write(Data("old".utf8), to: .apiKey)
        StubProtocol.handler = { _ in
            try store.write(Data("new".utf8), to: .apiKey)
            return Self.json(#"{"error":{"type":"authentication_error"}}"#, 401)
        }
        _ = try? await KeyWriter(store: store, http: http).write(prompt)
        XCTAssertEqual(store.read(.apiKey), Data("new".utf8))
    }

    // MARK: Any company's key

    private func company(_ id: String) -> KeyCompany { KeyCompany.with(id: id, address: nil)! }
    private static let reply = json(#"{"choices":[{"finish_reason":"stop","message":{"content":"{}"}}]}"#)

    func testCompaniesAreToldApart() {
        XCTAssertEqual(Set(KeyCompany.listed.map(\.id)).count, KeyCompany.listed.count)
        for company in KeyCompany.listed {
            for page in [company.base, company.keysPage, company.privacyPage] { XCTAssertEqual(URL(string: page)?.scheme, "https", page) }
            for prefix in company.prefixes { XCTAssertEqual(KeyCompany.recognizing(prefix + "abc"), company, prefix) }
        }
        XCTAssertNil(KeyCompany.recognizing("sk-0123456789abcdef"), "several companies' keys start this way")
        for bad in ["http://api.example.com/v1", "example", "https://me:pw@example.com", "ftp://example.com", "https://a.com/?x=1", ""] {
            XCTAssertNil(KeyCompany.other(at: bad), bad)
        }
        XCTAssertEqual(KeyCompany.other(at: " api.example.com/v1/chat/completions/ ")?.base, "https://api.example.com/v1")
        let google = company("google")
        XCTAssertEqual(google.preferred(from: ["models/gemini-3.5-flash-lite", "models/gemini-3.8-flash"]), "gemini-3.8-flash")
        XCTAssertEqual(google.preferred(from: ["models/gemini-9-flash-image", "models/gemini-9-pro", "models/gemini-9-flash"]), "gemini-9-flash")
        XCTAssertNil(google.preferred(from: ["models/gemini-embedding-9"]))
    }

    /// Google and xAI answer 400, not 401, to a wrong key.
    func testAnyCompanysKey() async throws {
        let writer = KeyWriter(store: store, http: http)
        let server = server!
        let refusals = [
            ("google", "AIzaWrongWrongWrongWrong", 400, #"[{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}]"#, "Gemini"),
            ("xai", "xai-WrongWrongWrongWrong", 400, #"{"code":"invalid-argument","error":"Incorrect API key provided: xa***ng."}"#, "Grok"),
            ("mistral", "WrongWrongWrongWrong", 401, #"{"detail":"Unauthorized"}"#, "Mistral"),
        ]
        for (id, key, status, body, name) in refusals {
            StubProtocol.handler = { _ in Self.json(body, status) }
            do { try await writer.add(key, company: company(id)); XCTFail(id) }
            catch { XCTAssertEqual(error as? KeyWriter.KeyError, .rejected(name)) }
        }
        XCTAssertNil(writer.saved)

        StubProtocol.handler = { _ = server.note($0); return Self.json(#"{"data":[{"id":"whisper-large"},{"id":"openai/gpt-oss-20b"}]}"#) }
        try await writer.add("gsk_abcdefghijklmnop", company: company("groq"))
        XCTAssertEqual(writer.saved?.model, "openai/gpt-oss-20b")
        XCTAssertEqual(server.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer gsk_abcdefghijklmnop")
        XCTAssertNil(server.requests.last?.value(forHTTPHeaderField: "x-api-key"))

        // One that doesn't list its models needs to be told which to use.
        let own = KeyCompany.other(at: "https://ai.example.com/v1")!
        StubProtocol.handler = { _ in Self.json("{}", 404) }
        do { try await writer.add("0123456789abcdefgh", company: own); XCTFail("no model") }
        catch { XCTAssertEqual(error as? KeyWriter.KeyError, .needsModel("ai.example.com")) }
        try await writer.add("0123456789abcdefgh", company: own, model: "mine")
        XCTAssertEqual(writer.saved?.company, own)
        StubProtocol.handler = { _ = server.note($0); return Self.reply }
        _ = try await writer.write(prompt)
        XCTAssertEqual(server.requests.last?.url?.absoluteString, "https://ai.example.com/v1/chat/completions")
    }

    func testChatRequestDropsWhatACompanyRefuses() async throws {
        let writer = KeyWriter(store: store, http: http)
        let server = server!
        try store.write(JSONEncoder().encode(SavedKey(company: company("openai"), key: "k", model: "gpt-6-luna")), to: .apiKey)
        StubProtocol.handler = { server.note($0) < 4 ? Self.json(#"{"error":{"message":"Unsupported parameter"}}"#, 400) : Self.reply }
        _ = try await writer.write(prompt)
        let bodies = try server.requests.map { try XCTUnwrap(JSONSerialization.jsonObject(with: $0.sentBody) as? [String: Any]) }
        XCTAssertEqual(bodies.map { ($0["response_format"] as? [String: Any])?["type"] as? String }, ["json_schema", "json_schema", "json_object", nil])
        XCTAssertEqual(bodies.map { $0["reasoning_effort"] != nil }, [true, false, false, false])
        XCTAssertTrue(bodies.allSatisfy { $0["store"] as? Bool == false })
        let system = ((bodies[3]["messages"] as? [[String: Any]])?.first?["content"] as? String) ?? ""
        XCTAssertTrue(system.contains("JSON schema"), "without a format to set, the prompt has to ask for it")
    }

    func testChatFailuresAndRetiredModels() async throws {
        let writer = KeyWriter(store: store, http: http)
        try store.write(JSONEncoder().encode(SavedKey(company: company("groq"), key: "k", model: "retired")), to: .apiKey)
        let cases: [(Int, String, AIFailure.Reason)] = [
            (429, #"{"error":{"code":"insufficient_quota"}}"#, .needsCredit), (429, "{}", .busy), (402, "{}", .needsCredit),
            (403, "{}", .notAllowed), (503, "{}", .busy), (400, "{}", .unexpected), (200, "{}", .unfinished),
            (200, #"{"error":{"code":429}}"#, .busy),
            (200, #"{"choices":[{"finish_reason":"length","message":{"content":"{}"}}]}"#, .unfinished),
            (200, #"{"choices":[{"finish_reason":"stop","message":{"refusal":"no"}}]}"#, .declined),
        ]
        for (status, body, reason) in cases {
            StubProtocol.handler = { _ in Self.json(body, status) }
            await assertFails(reason) { try await writer.write(self.prompt) }
        }
        XCTAssertNotNil(writer.saved)

        StubProtocol.handler = { request in
            if request.url!.path.hasSuffix("models") { return Self.json(#"{"data":[{"id":"retired"},{"id":"openai/gpt-oss-120b"}]}"#) }
            return String(decoding: request.sentBody, as: UTF8.self).contains("retired")
                ? Self.json(#"{"error":{"code":"model_not_found"}}"#, 404) : Self.reply
        }
        _ = try await writer.write(prompt)
        XCTAssertEqual(writer.saved?.model, "openai/gpt-oss-120b")

        StubProtocol.handler = { _ in Self.json(#"{"error":{"code":"invalid_api_key"}}"#, 401) }
        await assertFails(.disconnected) { try await writer.write(self.prompt) }
        XCTAssertNil(writer.saved)
    }

    func testChatAnswersInOtherShapes() throws {
        for content in [#""<think>{\"no\":0}</think>{\"a\":1}""#, #""```json\n{\"a\":1}\n```""#,
                        #"[{"type":"thinking","thinking":[]},{"type":"text","text":"{\"a\":1}"}]"#] {
            let answer = try ChatReply.answer(in: Data(#"{"choices":[{"message":{"content":\#(content)}}]}"#.utf8), from: "x")
            XCTAssertEqual(try JSONSerialization.jsonObject(with: answer) as? [String: Int], ["a": 1])
        }
    }

    // MARK: Permission

    @MainActor
    func testNothingIsSentBeforeItIsAllowed() async throws {
        connectChatGPT()
        try store.write(JSONEncoder().encode(SavedKey(company: company("google"), key: "k", model: "m")), to: .apiKey)
        let account = AIAccount(store: store, defaults: defaults, http: http, findFullText: { _ in XCTFail("looked it up"); return nil })
        account.use(.chatGPT)
        let library = Library(folder: .temporaryDirectory.appending(path: UUID().uuidString), starter: nil)
        serve { _ in Self.limited }
        let vm = SummaryViewModel(library: library, account: account)
        await vm.summarize(query: "q", papers: [paper])
        let recipient = try XCTUnwrap(account.recipient(for: .chatGPT))
        XCTAssertEqual(recipient.owner, "OpenAI")
        XCTAssertEqual(vm.state, .needsPermission(recipient))
        let explainer = ExplanationViewModel(library: library, account: account)
        await explainer.load(paper: paper)
        guard case .needsPermission(recipient) = explainer.state else { return XCTFail("\(explainer.state)") }
        XCTAssertTrue(server.requests.isEmpty)

        // One company's permission isn't another's, and it outlasts the app.
        account.allow(recipient)
        await vm.summarize(query: "q", papers: [paper])
        XCTAssertEqual(vm.aiFailure?.reason, .limitReached)
        await vm.summarize(query: "q", papers: [paper], with: .key)
        guard case .needsPermission(let google) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertEqual(google.owner, "Google")
        XCTAssertNotNil(google.warning)
        XCTAssertFalse(server.requests.contains { $0.url!.host()!.contains("google") })
        let later = SummaryViewModel(library: library, account: AIAccount(store: store, defaults: defaults, http: http))
        await later.summarize(query: "q", papers: [paper])
        XCTAssertEqual(later.aiFailure?.reason, .limitReached)

        // Disconnecting takes it back.
        await account.disconnect(.chatGPT)
        connectChatGPT()
        let again = AIAccount(store: store, defaults: defaults, http: http)
        await vm.summarize(query: "q", papers: [paper], with: .key)
        do { _ = try await again.summarize(query: "q", papers: [paper], with: .chatGPT); XCTFail("sent") }
        catch { XCTAssertTrue(error is PermissionNeeded, "\(error)") }
    }

    // MARK: Choosing and falling back

    @MainActor
    func testChosenProviderPersistsWhileConnected() async throws {
        connectChatGPT()
        try store.write(Data("k".utf8), to: .apiKey)
        let account = AIAccount(store: store, defaults: defaults, http: http)
        XCTAssertNil(account.provider)
        account.use(.key)
        XCTAssertEqual(AIAccount(store: store, defaults: defaults, http: http).provider, .key)
        store.delete(.apiKey)
        let later = AIAccount(store: store, defaults: defaults, http: http)
        XCTAssertNil(later.provider)
        later.use(.key)
        XCTAssertNil(later.provider)
        later.use(.chatGPT)
        StubProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        let confirmed = await later.disconnect(.chatGPT)
        XCTAssertFalse(confirmed)
        XCTAssertNil(later.provider)
        XCTAssertEqual(later.knownChatGPTAccounts.count, 1)
    }

    private let paper = Paper(id: "p1", title: "Creatine and strength", abstract: "Strength did not differ (p = 0.40).", license: "CC BY")
    private let other = Paper(id: "p2", title: "Another")

    private func serve(_ provider: @escaping @Sendable (URLRequest) throws -> StubProtocol.Reply) {
        let server = server!
        StubProtocol.handler = { request in
            _ = server.note(request)
            return try request.url == ChatGPT.models ? Self.models : provider(request)
        }
    }

    @MainActor
    private func makeModel(fullText: String? = nil) -> (SummaryViewModel, AIAccount, Library) {
        connectChatGPT()
        let account = AIAccount(store: store, defaults: defaults, http: http, findFullText: { _ in fullText })
        account.use(.chatGPT)
        AIProvider.allCases.compactMap(account.recipient).forEach(account.allow)
        let library = Library(folder: .temporaryDirectory.appending(path: UUID().uuidString), starter: nil)
        return (SummaryViewModel(library: library, account: account), account, library)
    }

    private static let limited = json(#"{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}"#, 429)

    /// The phone writes the prompt and checks the answer, and only the AI's own
    /// company hears any of it.
    @MainActor
    func testSynthesis() async throws {
        let (vm, _, library) = makeModel()
        serve { _ in Self.written(#"""
            {"sufficient_evidence":true,"claims":[
            {"text":"Creatine did not significantly change strength (study 1).","citation_indexes":[1],"significance":"significant"},
            {"text":"It cures everything.","citation_indexes":[3],"significance":"significant"},
            {"text":"Nobody said this.","citation_indexes":[],"significance":"significant"}],
            "conflicts_noted":true,"caveats":["Small."]}
            """#) }
        await vm.summarize(query: "does it help?", papers: [paper, other])
        guard case .summary(let response) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertEqual(response.claims, [SummaryClaim(text: "Creatine did not significantly change strength.",
                                                      citationIndexes: [1], significance: .notSignificant)])
        XCTAssertTrue(response.conflictsNoted)
        XCTAssertEqual(response.caveats, ["Small."])
        XCTAssertEqual(response.citedPapers, [paper, other], "with their licences")
        XCTAssertEqual(response.writer, "chatGPT")
        XCTAssertEqual(library.summary(for: "does it help?", papers: [paper, other])?.writer, "chatGPT")

        XCTAssertEqual(Set(server.requests.compactMap { $0.url?.host() }), [ChatGPT.models.host()])
        let sent = String(decoding: try XCTUnwrap(server.requests.last).sentBody, as: UTF8.self)
        XCTAssertTrue(sent.contains("does it help?") && sent.contains("[2] Another") && sent.contains("citation_indexes"))
        XCTAssertFalse(sent.contains("CC BY"))
    }

    @MainActor
    func testNoClaimLeftIsNotEnoughEvidence() async {
        let (vm, _, library) = makeModel()
        serve { _ in Self.done }
        await vm.summarize(query: "q", papers: [paper])
        guard case .insufficient = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertNil(library.summary(for: "q", papers: [paper]))
    }

    @MainActor
    func testNothingIsAskedWithoutAnAI() async {
        let account = AIAccount(store: store, defaults: defaults, http: http, findFullText: { _ in XCTFail("looked it up"); return nil })
        let library = Library(folder: .temporaryDirectory.appending(path: UUID().uuidString), starter: nil)
        serve { _ in Self.done }
        let vm = SummaryViewModel(library: library, account: account)
        await vm.summarize(query: "q", papers: [paper])
        XCTAssertEqual(vm.state, .needsAI)
        let explainer = ExplanationViewModel(library: library, account: account)
        await explainer.load(paper: paper)
        guard case .needsAI = explainer.state else { return XCTFail("\(explainer.state)") }
        XCTAssertTrue(server.requests.isEmpty)
    }

    /// Another connected AI steps in only when asked, and only for that one request.
    @MainActor
    func testAnotherAIIsUsedOnlyWhenAsked() async throws {
        try store.write(Data("k".utf8), to: .apiKey)
        let (vm, account, _) = makeModel()
        serve { $0.url!.host()!.contains("anthropic") ? Self.json("{}", 529) : Self.limited }
        await vm.summarize(query: "q", papers: [paper])
        XCTAssertEqual(vm.aiFailure?.usagePage, ChatGPT.usagePage)
        XCTAssertFalse(server.requests.contains { $0.url!.host()!.contains("anthropic") }, "switched without asking")

        await vm.summarize(query: "q", papers: [paper], with: .key)
        XCTAssertEqual(vm.aiFailure?.provider, .key)
        XCTAssertEqual(account.provider, .chatGPT)
    }

    /// Leaving isn't a failure, however the request happened to end.
    @MainActor
    func testClosingWhileItWritesIsNotAFailure() async throws {
        let (vm, _, _) = makeModel()
        let asked = expectation(description: "asked")
        let paper = paper
        serve { request in
            asked.fulfill()
            Thread.sleep(forTimeInterval: 0.5)
            return Self.stream(#"{"type":"response.output_text.delta","delta":"{"}"#)
        }
        let task = Task { await vm.summarize(query: "q", papers: [paper]) }
        await fulfillment(of: [asked], timeout: 5)
        task.cancel()
        await task.value
        XCTAssertEqual(vm.state, .idle)
        XCTAssertNil(vm.aiFailure)
    }

    @MainActor
    func testAccountsWithTheSameEmailCanBeToldApart() throws {
        let twins = ["oaiapp_aaaa1111", "oaiapp_bbbb2222"].map {
            ChatGPTRecord(clientID: $0, issuer: ChatGPT.issuer, subject: "me", email: "reader@example.com")
        }
        try store.write(JSONEncoder().encode(twins), to: .chatGPT)
        let account = AIAccount(store: store, defaults: defaults, http: http)
        XCTAssertEqual(Set(account.knownChatGPTAccounts.map(\.label)).count, 2)
    }

    @MainActor
    func testRevokedSignInIsNoticed() async {
        let (vm, account, _) = makeModel()
        connectChatGPT(expiresIn: -5)
        serve { _ in Self.json(#"{"error":"invalid_grant"}"#, 400) }
        await vm.summarize(query: "q", papers: [paper])
        XCTAssertEqual(vm.aiFailure?.reason, .disconnected)
        XCTAssertFalse(account.isConnected(.chatGPT))
        XCTAssertNil(account.provider)
    }

    @MainActor
    func testBreakdown() async throws {
        let (_, account, library) = makeModel(fullText: "Results. No difference.")
        serve { _ in Self.written(#"{"verdict":" It made no difference. ","design":"Two groups.","purpose":"To see."}"#) }
        let vm = ExplanationViewModel(library: library, account: account)
        await vm.load(paper: paper)
        guard case .loaded(let explanation) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertEqual(explanation.verdict, "It made no difference.")
        XCTAssertEqual(explanation.design, "Two groups.")
        XCTAssertTrue(explanation.readFullText)
        XCTAssertNotNil(library.explanation(for: paper.id))
        let sent = String(decoding: try XCTUnwrap(server.requests.last).sentBody, as: UTF8.self)
        XCTAssertTrue(sent.contains("Results. No difference.") && sent.contains(paper.title))
    }

    @MainActor
    func testBreakdownCanBeTriedAgain() async {
        let (_, account, library) = makeModel()
        serve { _ in Self.limited }
        let vm = ExplanationViewModel(library: library, account: account)
        await vm.load(paper: paper)
        XCTAssertEqual(vm.aiFailure?.reason, .limitReached)
        serve { _ in Self.written(#"{"verdict":"v","design":"","purpose":""}"#) }
        await vm.retry(paper: paper)
        guard case .loaded(let explanation) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertFalse(explanation.readFullText)
        XCTAssertNil(vm.aiFailure)
    }

    // MARK: Formats

    func testSummariesSavedBeforeWritersWereRecordedStillOpen() throws {
        let old = #"{"status":"ok","query":"q","claims":[],"conflicts_noted":false,"caveats":[],"cited_papers":[]}"#
        XCTAssertNil(try JSONDecoder().decode(SummaryResponse.self, from: Data(old.utf8)).credit)
        // By the AI the app once had of its own.
        let included = old.replacingOccurrences(of: #""query""#, with: #""written_by":"included","query""#)
        XCTAssertNil(try JSONDecoder().decode(SummaryResponse.self, from: Data(included.utf8)).credit)
    }
}
