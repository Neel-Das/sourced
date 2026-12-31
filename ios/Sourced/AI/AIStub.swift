#if DEBUG
import Foundation
import Security

/// Stand-ins for ChatGPT, Claude and Groq, so tests can run every path without an
/// account. Debug builds only.
///
/// `-aiStub chatGPT,claude` starts with those connected (`none` for neither).
/// `-aiStubAsks YES` hasn't agreed to anything being sent yet.
/// `-aiStubDevice YES` gives the device an AI of its own.
/// `-aiStubAnswer limit` makes ChatGPT report a usage limit.
enum AIStub {
    @MainActor
    static func account() -> AIAccount? {
        let arguments = UserDefaults.standard
        guard let wanted = arguments.string(forKey: "aiStub") else { return nil }
        // An answer already on the phone would be shown instead of asking for one.
        try? Library.shared.removeAll()
        let suite = "ai.stub"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set(true, forKey: "ai.installed")

        let store = MemoryCredentialStore()
        if wanted.contains("chatGPT") {
            var record = ChatGPTRecord(clientID: "oaiapp_stub", issuer: ChatGPT.issuer,
                                       subject: "user-stub", email: "reader@example.com")
            record.tokens = .init(access: "stub", refresh: "stub", type: "Bearer",
                                  scopes: [ChatGPT.planScope], savedAt: .now,
                                  expiresAt: .now.addingTimeInterval(3600))
            try? store.write(JSONEncoder().encode([record]), to: .chatGPT)
            defaults.set(AIProvider.chatGPT.rawValue, forKey: "ai.provider")
        }
        if wanted.contains("claude") { try? store.write(Data("sk-ant-stub".utf8), to: .apiKey) }
        // Tests of anything else have agreed already.
        if !arguments.bool(forKey: "aiStubAsks") { defaults.set(["chatGPT", "anthropic"], forKey: "ai.permitted") }

        let openAI = StubOpenAI()
        openAI.isAtLimit = arguments.string(forKey: "aiStubAnswer") == "limit"
        StubProtocol.handler = { openAI.answer($0) }
        return AIAccount(store: store, defaults: defaults, http: ProviderHTTP(session: StubProtocol.session),
                         findFullText: { _ in nil }) {
            StubBrowser(openAI: openAI)
        }
    }
}

final class MemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [CredentialItem: Data] = [:]

    func read(_ item: CredentialItem) -> Data? { lock.withLock { items[item] } }
    func write(_ data: Data, to item: CredentialItem) throws { lock.withLock { items[item] = data } }
    func delete(_ item: CredentialItem) { lock.withLock { items[item] = nil } }
}

/// Answers requests from a closure instead of the network.
final class StubProtocol: URLProtocol {
    typealias Reply = (status: Int, body: Data)
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> Reply)?

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: config)
    }()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.notConnectedToInternet) }
            let reply = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: reply.status,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

extension URLRequest {
    /// Inside a `URLProtocol` the body has already become a stream.
    var sentBody: Data {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(contentsOf: buffer[..<count])
        }
        return data
    }

    var sentForm: [String: String] {
        let items = URLComponents(string: "?" + String(decoding: sentBody, as: UTF8.self))?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { $1 }
    }
}

/// OpenAI's side of the flow, with a signing key made on the spot.
final class StubOpenAI: @unchecked Sendable {
    var isAtLimit = false
    var nonce = ""
    var scopes = ChatGPT.scopes
    private let key: SecKey

    init() {
        key = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                     kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)!
    }

    static let answer = """
        {"sufficient_evidence":true,"claims":[{"text":"In adults, the supplement made no \
        significant difference to the main outcome.","citation_indexes":[1],\
        "significance":"not_significant"}],"conflicts_noted":false,"caveats":["Small samples."],\
        "verdict":"It made no significant difference.","design":"Adults were split into two groups.",\
        "purpose":"To test whether it helps."}
        """

    func answer(_ request: URLRequest) -> StubProtocol.Reply {
        switch request.url?.absoluteString ?? "" {
        case ChatGPT.discovery.absoluteString:
            return json(["jwks_uri": "https://auth.openai.com/jwks",
                         "revocation_endpoint": "https://auth.openai.com/revoke"])
        case "https://auth.openai.com/jwks": return json(keySet)
        case "https://auth.openai.com/revoke": return (200, Data())
        case ChatGPT.token.absoluteString:
            let client = request.sentForm["client_id"] ?? ""
            return json(["access_token": "stub", "refresh_token": "stub", "token_type": "Bearer",
                         "expires_in": 3600, "scope": scopes, "id_token": idToken(client: client)])
        case ChatGPT.models.absoluteString:
            return json(["models": [["slug": "stub-mini", "display_name": "Stub", "visibility": "list"]]])
        case ChatGPT.responses.absoluteString:
            if isAtLimit {
                return json(["error": ["code": "subscription_sharing_usage_limit_exceeded"]], status: 429)
            }
            return events([["type": "response.output_text.delta", "output_index": 0, "delta": Self.answer],
                           ["type": "response.completed", "response": [:]]])
        case "https://api.anthropic.com/v1/models?limit=1":
            let isGood = request.value(forHTTPHeaderField: "x-api-key") == "sk-ant-api03-stub-key-that-works"
            return isGood ? json(["data": []]) : json(["error": ["type": "authentication_error"]], status: 401)
        case "https://api.anthropic.com/v1/messages":
            return events([
                ["type": "content_block_start", "index": 0, "content_block": ["type": "text", "text": ""]],
                ["type": "content_block_delta", "index": 0,
                 "delta": ["type": "text_delta", "text": Self.answer]],
                ["type": "message_delta", "delta": ["stop_reason": "end_turn"]],
                ["type": "message_stop"],
            ])
        case "https://api.groq.com/openai/v1/models":
            let isGood = request.value(forHTTPHeaderField: "Authorization") == "Bearer gsk_stub-key-that-works"
            return isGood ? json(["data": [["id": "openai/gpt-oss-120b"]]]) : json(["error": ["code": "invalid_api_key"]], status: 401)
        case "https://api.groq.com/openai/v1/chat/completions":
            return json(["choices": [["finish_reason": "stop", "message": ["content": Self.answer]]]])
        default: return (404, Data())
        }
    }

    private func json(_ value: Any, status: Int = 200) -> StubProtocol.Reply {
        (status, (try? JSONSerialization.data(withJSONObject: value)) ?? Data())
    }

    private func events(_ all: [[String: Any]]) -> StubProtocol.Reply {
        (200, all.reduce(into: Data()) { $0 += Data("data: ".utf8) + json($1).body + Data("\n\n".utf8) })
    }

    // MARK: Signing

    var keySet: [String: Any] {
        // A 2048-bit public key in DER: fixed-size headers, then n, then e.
        let der = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)! as Data
        return ["keys": [["kty": "RSA", "use": "sig", "kid": "stub", "alg": "RS256",
                          "n": der.dropFirst(9).prefix(256).base64URL, "e": der.suffix(3).base64URL]]]
    }

    func idToken(client: String, changing changes: [String: Any] = [:]) -> String {
        let claims: [String: Any] = [
            "iss": ChatGPT.issuer, "aud": client, "sub": "user-stub", "nonce": nonce,
            "email": "reader@example.com", "exp": Date.now.timeIntervalSince1970 + 3600,
        ].merging(changes) { $1 }
        let head = json(["alg": "RS256", "kid": "stub"]).body.base64URL
        let signed = "\(head).\(json(claims).body.base64URL)"
        let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                                              Data(signed.utf8) as CFData, nil)! as Data
        return "\(signed).\(signature.base64URL)"
    }
}

/// A reader who signs in and allows everything, by way of the real listener.
@MainActor
final class StubBrowser: SignInBrowser {
    /// What the reader does, given the address to return to and the state.
    enum Behaviour {
        case allows, denies, closes, forgesState, isInterrupted, waits
    }

    let openAI: StubOpenAI
    var behaviour = Behaviour.allows
    private(set) var opened: URL?
    private(set) var isClosed = false

    init(openAI: StubOpenAI) { self.openAI = openAI }

    func open(_ url: URL, onClose: @escaping @MainActor () -> Void) {
        opened = url
        let sent = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") }) { $1 }
        openAI.nonce = sent["nonce"] ?? ""
        let state = sent["state"] ?? "", redirect = sent["redirect_uri"] ?? ""
        switch behaviour {
        case .waits: break
        case .closes: onClose()
        case .allows, .isInterrupted:
            // Another page guesses at the listener's address before the real reply.
            let junk = behaviour == .isInterrupted ? [redirect, redirect + "?code=x&state=guess"] : []
            var reply = [("code", "stub"), ("state", state)]
            if sent["client_id"] == ChatGPT.registrationClientID { reply.append(("client_id", "oaiapp_stub")) }
            load(redirect, reply, after: junk)
        case .denies: load(redirect, [("error", "access_denied"), ("state", state)])
        case .forgesState: load(redirect, [("code", "stub"), ("state", "forged"), ("client_id", "oaiapp_stub")])
        }
    }

    func close() { isClosed = true }

    private func load(_ redirect: String, _ reply: [(String, String)], after junk: [String] = []) {
        let url = URL(string: redirect + "?" + ProviderHTTP.encode(reply))!
        Task {
            for address in junk { _ = try? await URLSession.shared.data(from: URL(string: address)!) }
            _ = try? await URLSession.shared.data(from: url)
        }
    }
}
#endif
