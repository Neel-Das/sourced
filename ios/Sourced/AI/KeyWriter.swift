import Foundation

/// Answers a prompt with the reader's own API key, from whichever company it is.
///
/// Only a key. Anthropic, for one, doesn't let other apps use its subscription.
struct KeyWriter: Sendable {
    let store: CredentialStore
    let http: ProviderHTTP

    var saved: SavedKey? { store.read(.apiKey).flatMap(SavedKey.init) }

    // MARK: Key

    enum KeyError: LocalizedError, Equatable {
        case notAKey, subscription, admin, whose, notAnAddress, notSaved
        case belongsTo(String), rejected(String), offline(String), busy(String), needsModel(String)

        var errorDescription: String? {
            switch self {
            case .notAKey: return "That doesn't look like an API key. Check that it was copied in full."
            case .subscription:
                return "That's a Claude subscription token, which other apps can't use. Create an API key instead."
            case .admin: return "That's an admin key, which can't write answers. Create a standard API key."
            case .whose: return "Choose which company this key is from."
            case .notAnAddress: return "That address won't work. It has to start with https://."
            case .notSaved: return "This phone couldn't save the key. Please try again."
            case .belongsTo(let name): return "That looks like a key for \(name). Choose \(name), or paste another key."
            case .rejected(let name): return "\(name) didn't accept that key. Check that it was copied in full."
            case .offline(let name): return "Can't reach \(name) to check the key. Check your connection."
            case .busy(let name): return "\(name) couldn't check the key just now. Try again in a moment."
            case .needsModel(let name): return "Type the name of the model to use at \(name)."
            }
        }
    }

    /// Checks a key in a way that costs nothing, chooses a model, then keeps it.
    func add(_ text: String, company: KeyCompany, model wanted: String = "") async throws {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Refuse other secrets here, so a wrong paste is never sent anywhere.
        guard key.count > 15, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }) else { throw KeyError.notAKey }
        if key.hasPrefix("sk-ant-oat") || key.hasPrefix("sk-ant-ort") { throw KeyError.subscription }
        if key.hasPrefix("sk-ant-admin") || key.hasPrefix("sk-admin-") { throw KeyError.admin }
        if company.id != KeyCompany.otherID {
            if let owner = KeyCompany.recognizing(key), owner != company { throw KeyError.belongsTo(owner.name) }
            if company == .anthropic, !key.hasPrefix("sk-ant-") { throw KeyError.notAKey }
        }

        let wanted = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        var model = wanted.isEmpty ? nil : wanted
        do {
            let reply = try await http.data(for: request(company.checkPath, company, key: key, timeout: 20))
            if company == .anthropic || company == .openRouter {
                model = model ?? company.models[0]
            } else {
                model = model ?? company.preferred(from: Self.models(in: reply))
            }
        } catch let problem as HTTPProblem {
            if problem.isBadKey || problem.status == 403 { throw KeyError.rejected(company.name) }
            // Not every service lists its models. Then the first answer is the test.
            guard company.id == KeyCompany.otherID, [404, 405, 501].contains(problem.status) else { throw KeyError.busy(company.name) }
        } catch let error as URLError where error.code != .cancelled {
            throw KeyError.offline(company.name)
        }
        guard let model else { throw KeyError.needsModel(company.name) }
        try Task.checkCancellation()
        do { try keep(SavedKey(company: company, key: key, model: model)) } catch { throw KeyError.notSaved }
    }

    private func keep(_ key: SavedKey) throws { try store.write(JSONEncoder().encode(key), to: .apiKey) }

    private static func models(in reply: Data) -> [String] {
        let json = try? JSONSerialization.jsonObject(with: reply)
        let list = (json as? [String: Any])?["data"] ?? json
        return (list as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    }

    // MARK: Writing

    func write(_ prompt: AIPrompt) async throws -> Data {
        guard let saved, let company = saved.company else { throw AIFailure(provider: .key, reason: .disconnected) }
        do {
            return try await company == .anthropic ? message(prompt, saved) : chat(prompt, saved, company)
        } catch let problem as HTTPProblem {
            // The key is finished, not just refused this once. The reader may
            // have put a new one in its place while this was running.
            if problem.isBadKey, self.saved?.key == saved.key { store.delete(.apiKey) }
            throw Self.failure(for: problem, from: company.name)
        } catch let error as URLError where error.code != .cancelled {
            throw AIFailure(provider: .key, name: company.name, reason: .offline)
        }
    }

    private func retrying<Answer>(_ work: () async throws -> Answer) async throws -> Answer {
        var waits = [0.6, 1.8]
        while true {
            do { return try await work() }
            catch let problem as HTTPProblem where problem.status >= 500 && !waits.isEmpty {
                try await Task.sleep(for: .seconds(waits.removeFirst()))
            }
        }
    }

    private func message(_ prompt: AIPrompt, _ saved: SavedKey) async throws -> Data {
        var request = request("messages", .anthropic, key: saved.key)
        request.httpMethod = "POST"
        request.httpBody = try prompt.body([
            "model": saved.model,
            // The prompt's limit is for the answer alone; here thinking counts too.
            "max_tokens": prompt.maxTokens + 4096,
            "stream": true,
            "system": prompt.system,
            "messages": [["role": "user", "content": prompt.user]],
            "output_config": ["effort": "low",
                              "format": ["type": "json_schema", "schema": AIPrompt.schemaSlot]],
        ])
        return try await retrying {
            var reader = MessagesReader()
            guard try await http.stream(request, onEvent: { try reader.read($0) }),
                  let answer = AIPrompt.object(in: reader.text) else {
                throw AIFailure(provider: .key, name: KeyCompany.anthropic.name, reason: .unfinished)
            }
            return answer
        }
    }

    /// How much of OpenAI's format to rely on. Each service leaves out a
    /// different part, so after a refusal the next one down is tried.
    private enum Shape: Int { case full, schema, json, plain }

    private func chat(_ prompt: AIPrompt, _ saved: SavedKey, _ company: KeyCompany) async throws -> Data {
        var saved = saved, shape = Shape.full, hasRechosen = false
        while true {
            do {
                return try await retrying { try await chat(prompt, saved, company, shape) }
            } catch let problem as HTTPProblem where !problem.isBadKey {
                if problem.isMissingModel, !hasRechosen, company.id != KeyCompany.otherID,
                   let reply = try? await http.data(for: request("models", company, key: saved.key, timeout: 20)),
                   let model = company.preferred(from: Self.models(in: reply), excluding: [saved.model]) {
                    // Models are retired. The app shouldn't need an update for that.
                    hasRechosen = true
                    saved.model = model
                    if self.saved?.key == saved.key { try? keep(saved) }
                } else if [400, 413, 415, 422].contains(problem.status), !problem.isMissingModel, let next = Shape(rawValue: shape.rawValue + 1) {
                    shape = next
                } else {
                    throw problem
                }
            }
        }
    }

    private func chat(_ prompt: AIPrompt, _ saved: SavedKey, _ company: KeyCompany, _ shape: Shape) async throws -> Data {
        var system = prompt.system
        if shape.rawValue >= Shape.json.rawValue {
            system += "\n\nRespond with one JSON object and nothing else. It must match this JSON schema:\n"
                + String(decoding: prompt.schema, as: UTF8.self)
        }
        // Not streamed: some can't stream an answer that follows a schema.
        var fields: [String: Any] = ["model": saved.model, "messages": [["role": "system", "content": system],
                                                                        ["role": "user", "content": prompt.user]]]
        if let limit = company.limitField { fields[limit] = prompt.maxTokens + 4096 }
        if shape == .full, company.takesEffort { fields["reasoning_effort"] = "low" }
        // OpenAI can otherwise keep a copy in the account's own log.
        if company.id == "openai" { fields["store"] = false }
        switch shape {
        case .full, .schema:
            fields["response_format"] = ["type": "json_schema", "json_schema": [
                "name": "sourced_response", "strict": true, "schema": AIPrompt.schemaSlot]]
        case .json: fields["response_format"] = ["type": "json_object"]
        case .plain: break
        }
        var request = request("chat/completions", company, key: saved.key, timeout: 180)
        request.httpMethod = "POST"
        request.httpBody = try prompt.body(fields)
        return try ChatReply.answer(in: await http.data(for: request), from: company.name)
    }

    private func request(_ path: String, _ company: KeyCompany, key: String, timeout: TimeInterval = 60) -> URLRequest {
        var request = URLRequest(url: URL(string: "\(company.base)/\(path)")!, timeoutInterval: timeout)
        if company == .anthropic {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    static func failure(for problem: HTTPProblem, from name: String) -> AIFailure {
        let reason: AIFailure.Reason
        switch (problem.code ?? "", problem.status) {
        case ("enforced_spend_limit_reached", _): reason = .limitReached
        case ("authentication_error", _), _ where problem.isBadKey: reason = .disconnected
        case ("billing_error", _), ("insufficient_quota", _), (_, 402): reason = .needsCredit
        case ("permission_error", _), (_, 403), ("not_found_error", _), (_, 404): reason = .notAllowed
        case ("rate_limit_error", _), (_, 429), ("overloaded_error", _), ("api_error", _),
             ("timeout_error", _), (_, 500...): reason = .busy
        case (_, 413): reason = .limitReached
        default: reason = .unexpected
        }
        return AIFailure(provider: .key, name: name, reason: reason)
    }
}

/// One whole reply in OpenAI's chat format.
enum ChatReply {
    static func answer(in data: Data, from name: String) throws -> Data {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let choice = (json?["choices"] as? [[String: Any]])?.first
        // A failure can arrive as a success, passed along from another company.
        if choice == nil, let error = json?["error"] {
            throw HTTPProblem(status: (error as? [String: Any])?["code"] as? Int ?? 500, error: error)
        }
        let message = choice?["message"] as? [String: Any], reason = choice?["finish_reason"] as? String
        if reason == "content_filter" || (message?["refusal"] as? String)?.isEmpty == false {
            throw AIFailure(provider: .key, name: name, reason: .declined)
        }
        // Some send parts, with their thinking in ones of its own.
        let parts = message?["content"] as? [[String: Any]] ?? []
        let text = (message?["content"] as? String ?? parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined())
            .replacingOccurrences(of: "(?s)<think>.*?</think>", with: "", options: .regularExpression)
        guard reason != "length", let answer = AIPrompt.object(in: text) else {
            throw AIFailure(provider: .key, name: name, reason: .unfinished)
        }
        return answer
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
            case "refusal": throw AIFailure(provider: .key, name: KeyCompany.anthropic.name, reason: .declined)
            default: throw AIFailure(provider: .key, name: KeyCompany.anthropic.name, reason: .unfinished)
            }
        case "error":
            throw HTTPProblem(status: 200, error: json["error"])
        default: break
        }
        return false
    }
}
