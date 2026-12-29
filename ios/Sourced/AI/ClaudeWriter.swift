import Foundation

/// Answers a prompt with the reader's own Anthropic API key.
///
/// Only a key. Anthropic doesn't let other apps use a Claude subscription, so
/// there is no sign-in to offer.
struct ClaudeWriter: Sendable {
    let store: CredentialStore
    let http: ProviderHTTP

    /// The fastest current model and the cheapest, which matters when the
    /// reader is paying: this is short extraction from text it is handed, and
    /// the server checks the result.
    static let model = "claude-haiku-5-5"
    static let keysPage = URL(string: "https://platform.claude.com/settings/keys")!
    private static let base = URL(string: "https://api.anthropic.com/v1")!

    // MARK: Key

    enum KeyError: LocalizedError, Equatable {
        case notAKey, subscription, admin, rejected, offline, busy, notSaved

        var errorDescription: String? {
            switch self {
            case .notAKey: return "That isn't a Claude API key. They start with sk-ant-."
            case .subscription:
                return "That's a Claude subscription token, which other apps can't use. "
                    + "Create an API key instead."
            case .admin: return "That's an admin key, which can't write answers. Create a standard API key."
            case .rejected: return "Claude didn't accept that key. Check that it was copied in full."
            case .offline: return "Can't reach Claude to check the key. Check your connection."
            case .busy: return "Claude couldn't check the key just now. Try again in a moment."
            case .notSaved: return "This phone couldn't save the key. Please try again."
            }
        }
    }

    /// Checks a key by listing one model, which costs nothing, then keeps it.
    func add(_ text: String) async throws {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Refuse other secrets here, so a wrong paste is never sent anywhere.
        guard key.hasPrefix("sk-ant-"), key.count > 20,
              key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) })
        else { throw KeyError.notAKey }
        if key.hasPrefix("sk-ant-oat") || key.hasPrefix("sk-ant-ort") { throw KeyError.subscription }
        if key.hasPrefix("sk-ant-admin") { throw KeyError.admin }
        do {
            var request = request("models?limit=1", key: key)
            request.timeoutInterval = 20
            _ = try await http.data(for: request)
        } catch let problem as HTTPProblem {
            throw [400, 401, 403].contains(problem.status) ? KeyError.rejected : KeyError.busy
        } catch let error as URLError where error.code != .cancelled {
            throw KeyError.offline
        }
        try Task.checkCancellation()
        do { try store.write(Data(key.utf8), to: .claudeKey) } catch { throw KeyError.notSaved }
    }

    // MARK: Writing

    func write(_ prompt: AIPrompt) async throws -> Data {
        guard let saved = store.read(.claudeKey) else { throw failure(.disconnected) }
        var request = request("messages", key: String(decoding: saved, as: UTF8.self))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try prompt.body([
            "model": Self.model,
            // The server's limit is for the answer alone; here thinking counts too.
            "max_tokens": prompt.maxTokens + 4096,
            "stream": true,
            "system": prompt.system,
            "messages": [["role": "user", "content": prompt.user]],
            "output_config": ["effort": "low",
                              "format": ["type": "json_schema", "schema": AIPrompt.schemaSlot]],
        ])
        do {
            var waits = [0.6, 1.8]
            while true {
                do { return try await send(request) }
                catch let problem as HTTPProblem where problem.status >= 500 && !waits.isEmpty {
                    try await Task.sleep(for: .seconds(waits.removeFirst()))
                }
            }
        } catch let problem as HTTPProblem {
            // The key is finished, not just refused this once. The reader may
            // have put a new one in its place while this was running.
            if problem.status == 401, store.read(.claudeKey) == saved { store.delete(.claudeKey) }
            throw Self.failure(for: problem)
        } catch let error as URLError where error.code != .cancelled {
            throw failure(.offline)
        }
    }

    private func send(_ request: URLRequest) async throws -> Data {
        var reader = MessagesReader()
        guard try await http.stream(request, onEvent: { try reader.read($0) }),
              let answer = AIPrompt.object(in: reader.text) else { throw failure(.unfinished) }
        return answer
    }

    private func request(_ path: String, key: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "\(Self.base.absoluteString)/\(path)")!)
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        return request
    }

    private func failure(_ reason: AIFailure.Reason) -> AIFailure {
        AIFailure(provider: .claude, reason: reason)
    }

    static func failure(for problem: HTTPProblem) -> AIFailure {
        let reason: AIFailure.Reason
        switch (problem.code ?? "", problem.status) {
        case ("enforced_spend_limit_reached", _): reason = .limitReached
        case ("authentication_error", _), (_, 401): reason = .disconnected
        case ("billing_error", _), (_, 402): reason = .needsCredit
        case ("permission_error", _), (_, 403), ("not_found_error", _), (_, 404): reason = .notAllowed
        case ("rate_limit_error", _), (_, 429), ("overloaded_error", _), ("api_error", _),
             ("timeout_error", _), (_, 500...): reason = .busy
        default: reason = .unexpected
        }
        return AIFailure(provider: .claude, reason: reason)
    }
}

/// Collects a Messages API stream. The answer counts only once the message has
/// stopped, and stopped because it was finished.
struct MessagesReader {
    /// The latest text block. Thinking arrives in blocks of its own.
    private(set) var text = ""
    private var stopReason: String?

    mutating func read(_ event: Data) throws -> Bool {
        guard let json = (try? JSONSerialization.jsonObject(with: event)) as? [String: Any],
              let type = json["type"] as? String else { return false }
        let delta = json["delta"] as? [String: Any]
        switch type {
        case "content_block_start":
            let block = json["content_block"] as? [String: Any]
            if block?["type"] as? String == "text" { text = block?["text"] as? String ?? "" }
        case "content_block_delta":
            if delta?["type"] as? String == "text_delta" { text += delta?["text"] as? String ?? "" }
        case "message_delta":
            stopReason = delta?["stop_reason"] as? String ?? stopReason
        case "message_stop":
            switch stopReason {
            case "end_turn": return true
            case "refusal": throw AIFailure(provider: .claude, reason: .declined)
            default: throw AIFailure(provider: .claude, reason: .unfinished)
            }
        case "error":
            throw HTTPProblem(status: 200, error: json["error"])
        default: break
        }
        return false
    }
}
