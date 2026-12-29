import CryptoKit
import Foundation

/// Addresses and names from OpenAI's "Sign in with ChatGPT" guide for
/// open-source apps: https://developers.openai.com/siwc/token-sharing-open-source
enum ChatGPT {
    static let issuer = "https://auth.openai.com"
    static let discovery = URL(string: "https://auth.openai.com/.well-known/openid-configuration")!
    static let authorize = URL(string: "https://auth.openai.com/api/accounts/authorize")!
    static let token = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
    static let resource = "https://api.openai.com/v1"
    static let models = URL(string: "https://api.openai.com/v1/models")!
    static let responses = URL(string: "https://api.openai.com/v1/responses")!
    static let usagePage = URL(string: "https://chatgpt.com/settings/usage")!

    /// Starts a first registration. OpenAI answers with an ID of the reader's own.
    static let registrationClientID = "dynamic_agent_client"
    static let appName = "Sourced"
    static let planScope = "chatgpt.tokens.use.direct"
    static let scopes = "openid profile email offline_access resource.invoke \(planScope)"
}

/// One ChatGPT account that has registered Sourced. It outlives signing out,
/// so signing in again reuses the registration instead of making another.
struct ChatGPTRecord: Codable, Equatable, Identifiable, Sendable {
    struct Tokens: Codable, Equatable, Sendable {
        var access: String
        var refresh: String?
        var type: String
        var scopes: [String]
        var savedAt: Date
        var expiresAt: Date
    }

    let clientID: String
    let issuer: String
    let subject: String
    var email: String?
    /// Kept only while signed in, to skip the account picker next time.
    var idToken: String?
    var tokens: Tokens?
    /// Signed in but didn't allow plan use, so ask for consent again next time.
    var needsConsent = false

    var id: String { clientID }
    /// Tells apart two registrations that share an email, once there are two.
    var needsSuffix: Bool?
    var label: String {
        (email ?? "ChatGPT account") + (needsSuffix == true ? " (\(clientID.suffix(4)))" : "")
    }
}

/// The secrets behind one sign-in attempt, fresh every time.
struct SignInAttempt: Sendable {
    let state: String
    let nonce: String
    let verifier: String
    let hostID: String
    let redirect: URL
    /// The account being signed in to again, if it isn't a new one.
    let record: ChatGPTRecord?
    /// An ID issued by an earlier attempt that never got as far as an account.
    let issuedClientID: String?

    init(hostID: String, redirect: URL, record: ChatGPTRecord? = nil, issuedClientID: String? = nil,
         state: String = Self.random(), nonce: String = Self.random(), verifier: String = Self.random()) {
        self.hostID = hostID
        self.redirect = redirect
        self.record = record
        self.issuedClientID = issuedClientID
        self.state = state
        self.nonce = nonce
        self.verifier = verifier
    }

    private var knownClientID: String? { record?.clientID ?? issuedClientID }

    var url: URL {
        var fields = [
            ("client_id", knownClientID ?? ChatGPT.registrationClientID),
            ("ext_agent_host_id", hostID),
            ("response_type", "code"),
            ("redirect_uri", redirect.absoluteString),
            ("scope", ChatGPT.scopes),
            ("resource", ChatGPT.resource),
            ("state", state),
            ("nonce", nonce),
            ("code_challenge_method", "S256"),
            ("code_challenge", Self.challenge(for: verifier)),
        ]
        if knownClientID == nil { fields.append(("agent_name_hint", ChatGPT.appName)) }
        if let token = record?.idToken { fields.append(("id_token_hint", token)) }
        if let email = record?.email { fields.append(("login_hint", email)) }
        if record?.needsConsent == true { fields.append(("prompt", "consent")) }
        return URL(string: ChatGPT.authorize.absoluteString + "?" + ProviderHTTP.encode(fields))!
    }

    /// The code and client ID from OpenAI's reply, or why it can't be used.
    func accept(_ callback: URLComponents) throws -> (code: String, clientID: String) {
        let items = callback.queryItems ?? []
        // A repeated field is ambiguous, and ambiguity here is an attack.
        func value(_ name: String) throws -> String? {
            let all = items.filter { $0.name == name }
            guard all.count < 2 else { throw SignInError.invalidReply }
            return all.first?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard callback.path == redirect.path else { throw SignInError.invalidReply }
        guard try value("state") == state else { throw SignInError.stateMismatch }
        if let error = try value("error") {
            throw error == "access_denied" ? SignInError.denied : SignInError.refused
        }
        guard let code = try value("code") else { throw SignInError.invalidReply }
        let returned = try value("client_id")
        if let knownClientID {
            guard returned == nil || returned == knownClientID else { throw SignInError.differentAccount }
            return (code, knownClientID)
        }
        guard let returned, returned != ChatGPT.registrationClientID else {
            throw SignInError.invalidReply
        }
        return (code, returned)
    }

    static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
    }

    private static func random() -> String {
        // The generator is the system's cryptographic one.
        Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }).base64URL
    }
}

enum SignInError: LocalizedError, Equatable {
    /// The reader closed the browser. Nothing to explain.
    case cancelled
    case denied
    case planUseOff
    case stateMismatch
    case differentAccount
    case invalidReply
    case refused
    case noListener
    case timedOut
    case offline
    case notSaved

    var errorDescription: String? {
        switch self {
        case .cancelled: return nil
        case .denied: return "ChatGPT wasn't connected because access wasn't allowed."
        case .planUseOff:
            return "You're signed in, but Sourced isn't allowed to use your ChatGPT plan. "
                + "Continue again and allow it."
        case .stateMismatch, .invalidReply:
            return "That sign-in couldn't be verified, so it wasn't used. Please try again."
        case .differentAccount:
            return "That's a different ChatGPT account from the one you picked. "
                + "Try again and choose Use a different account."
        case .refused: return "ChatGPT couldn't finish signing you in. Please try again."
        case .noListener: return "This phone couldn't open the sign-in page. Please try again."
        case .timedOut: return "Signing in took too long. Please try again."
        case .offline: return "Can't reach ChatGPT. Check your connection."
        case .notSaved: return "This phone couldn't save the sign-in. Please try again."
        }
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL text: String) {
        guard !text.contains(where: { "+/=".contains($0) }) else { return nil }
        var text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        self.init(base64Encoded: text)
    }
}
