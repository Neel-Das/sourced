import Foundation

/// Answers a prompt with the reader's ChatGPT plan.
actor ChatGPTWriter {
    private let session: ChatGPTSession
    private let http: ProviderHTTP
    /// Chosen from the account's own list and kept for the life of the app, so
    /// a synthesis doesn't wait for the list every time.
    private var model: String?
    /// Models this account was told it can't use here.
    private var refused: Set<String> = []

    init(session: ChatGPTSession, http: ProviderHTTP) {
        self.session = session
        self.http = http
    }

    /// Gets the token and model ready while the server is still writing the prompt.
    func warmUp() async {
        guard let token = try? await session.accessToken() else { return }
        _ = try? await currentModel(token)
    }

    /// Another account may have other models.
    func reset() {
        model = nil
        refused = []
    }

    func write(_ prompt: AIPrompt) async throws -> Data {
        do { return try await attempt(prompt) }
        catch let problem as HTTPProblem { throw Self.failure(for: problem) }
        catch let error as URLError where error.code != .cancelled {
            throw AIFailure(provider: .chatGPT, reason: .offline)
        }
    }

    private func attempt(_ prompt: AIPrompt) async throws -> Data {
        var token = try await session.accessToken()
        var shape = Shape()
        var hasRenewed = false, hasRechosen = false
        var waits = [0.6, 1.8]
        while true {
            do {
                return try await send(prompt, model: currentModel(token), token: token, shape: shape)
            } catch let problem as HTTPProblem {
                if problem.status == 401, !hasRenewed {
                    hasRenewed = true
                    token = try await session.accessToken(replacing: token)
                } else if problem.param?.hasPrefix("reasoning") == true, shape.asksForLowEffort {
                    shape.asksForLowEffort = false
                } else if problem.param?.hasPrefix("text") == true, shape.sendsSchema {
                    shape.sendsSchema = false
                } else if problem.param == "model" || problem.code == "model_not_found", !hasRechosen {
                    hasRechosen = true
                    if let model { refused.insert(model) }
                    model = nil
                } else if problem.isTemporary, !waits.isEmpty {
                    try await Task.sleep(for: .seconds(waits.removeFirst()))
                } else {
                    throw problem
                }
            }
        }
    }

    /// Extras that not every model accepts, dropped if one says so.
    private struct Shape {
        var asksForLowEffort = true
        var sendsSchema = true
    }

    private func send(_ prompt: AIPrompt, model: String, token: String, shape: Shape) async throws -> Data {
        var instructions = prompt.system
        if !shape.sendsSchema {
            instructions += "\n\nRespond with one JSON object and nothing else. It must match this "
                + "JSON schema:\n" + String(decoding: prompt.schema, as: UTF8.self)
        }
        var fields: [String: Any] = [
            "model": model,
            "instructions": instructions,
            "input": [["role": "user", "content": prompt.user]],
            "store": false,
            "stream": true,
        ]
        // Restating what a paper says takes little thought, and thought is slow.
        if shape.asksForLowEffort { fields["reasoning"] = ["effort": "low"] }
        if shape.sendsSchema {
            fields["text"] = ["format": ["type": "json_schema", "name": "sourced_response",
                                         "strict": true, "schema": AIPrompt.schemaSlot]]
        }
        var request = URLRequest(url: ChatGPT.responses)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try prompt.body(fields)

        var reader = ResponsesReader()
        guard try await http.stream(request, onEvent: { try reader.read($0) }),
              let answer = AIPrompt.object(in: reader.text) else {
            throw AIFailure(provider: .chatGPT, reason: .unfinished)
        }
        return answer
    }

    // MARK: Models

    struct Catalog: Decodable {
        struct Model: Decodable {
            let slug: String
            var display_name: String?
            var visibility: String?
        }
        let models: [Model]

        /// The first quick model OpenAI lists for this account, or its first
        /// choice if none is marked as quick.
        func preferred(excluding refused: Set<String> = []) -> String? {
            let listed = models.filter { $0.visibility == "list" && !refused.contains($0.slug) }
            let quick = listed.first { model in
                let words = "\(model.slug) \(model.display_name ?? "")".lowercased()
                    .components(separatedBy: CharacterSet.alphanumerics.inverted)
                return words.contains { ["mini", "instant", "fast", "flash", "lite"].contains($0) }
            }
            return (quick ?? listed.first)?.slug
        }
    }

    private func currentModel(_ token: String) async throws -> String {
        if let model { return model }
        var request = URLRequest(url: ChatGPT.models, timeoutInterval: 20)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let reply = try await http.data(for: request)
        let catalog = try? JSONDecoder().decode(Catalog.self, from: reply)
        guard let found = catalog?.preferred(excluding: refused) else { throw HTTPProblem(status: 200, code: "no_models") }
        model = found
        return found
    }

    // MARK: Failures

    static func failure(for problem: HTTPProblem) -> AIFailure {
        let reason: AIFailure.Reason
        switch (problem.code ?? "", problem.status) {
        case ("subscription_sharing_usage_limit_exceeded", _): reason = .limitReached
        case ("subscription_sharing_user_not_eligible", _),
             ("chatpass_v2_scope_not_authorized", _),
             ("chatpass_v2_invalid_authorization_context", _): reason = .notAllowed
        case _ where problem.isTemporary: reason = .busy
        case (_, 401): reason = .notAccepted
        case (_, 403): reason = .notAllowed
        case (_, 429), (_, 500...): reason = .busy
        default: reason = .unexpected
        }
        return AIFailure(provider: .chatGPT, reason: reason)
    }
}

private extension HTTPProblem {
    /// Worth a second try on its own: OpenAI couldn't look something up.
    var isTemporary: Bool {
        status == 503 || ["subscription_sharing_usage_unavailable",
                          "subscription_sharing_user_unavailable",
                          // Reported part way through an answer, these come without a status.
                          "rate_limit_exceeded", "server_error", "server_is_overloaded",
                          "slow_down"].contains(code)
    }
}

/// Collects a Responses API stream. Only `response.completed` counts as an answer.
struct ResponsesReader {
    private var parts: [Int: String] = [:]

    /// The last message, since earlier ones can be the model's running notes.
    var text: String { parts.max { $0.key < $1.key }?.value ?? "" }

    /// True once the answer is complete.
    mutating func read(_ event: Data) throws -> Bool {
        guard let json = (try? JSONSerialization.jsonObject(with: event)) as? [String: Any],
              let type = json["type"] as? String else { return false }
        let response = json["response"] as? [String: Any]
        switch type {
        case "response.output_text.delta":
            parts[json["output_index"] as? Int ?? 0, default: ""] += json["delta"] as? String ?? ""
        case "response.refusal.delta", "response.refusal.done":
            throw AIFailure(provider: .chatGPT, reason: .declined)
        case "response.completed":
            return true
        case "response.incomplete":
            throw AIFailure(provider: .chatGPT, reason: .unfinished)
        case "response.failed":
            throw HTTPProblem(status: 200, error: response?["error"])
        case "error":
            // Some versions nest the details and some don't.
            throw HTTPProblem(status: 200, error: json["error"] ?? json)
        default: break
        }
        return false
    }
}
