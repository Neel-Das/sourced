import Foundation

/// A company whose API keys work here. Nearly all of them copy OpenAI's chat
/// format, so one more is a few lines, and any other fits `other`.
struct KeyCompany: Identifiable, Equatable, Sendable {
    let id: String
    /// As readers know it: "Claude", not "Anthropic".
    let name: String
    /// Who receives what is sent.
    let owner: String
    let base: String
    /// How its keys begin, where that tells it apart from the others.
    var prefixes: [String] = []
    /// Good, cheap models, best first. The reader is paying, and this is short
    /// extraction from text the model is handed, which the phone then checks.
    var models: [String] = []
    /// A page that refuses a wrong key without costing anything.
    var checkPath = "models"
    /// What it calls the limit on an answer, if one has to be sent.
    var limitField: String?
    var takesEffort = false
    let keysPage: String
    let privacyPage: String
    /// Something people should know before anything is sent.
    var warning: String?

    static let anthropic = KeyCompany(
        id: "anthropic", name: "Claude", owner: "Anthropic", base: "https://api.anthropic.com/v1",
        prefixes: ["sk-ant-"], models: ["claude-haiku-5-5"], checkPath: "models?limit=1",
        keysPage: "https://platform.claude.com/settings/keys", privacyPage: "https://www.anthropic.com/legal/privacy")

    static let openRouter = KeyCompany(
        id: "openrouter", name: "OpenRouter", owner: "OpenRouter", base: "https://openrouter.ai/api/v1",
        prefixes: ["sk-or-"], models: ["openai/gpt-6-luna", "openai/gpt-oss-120b"],
        // Its list of models is public, so that wouldn't test a key.
        checkPath: "key", limitField: "max_tokens", takesEffort: true,
        keysPage: "https://openrouter.ai/settings/keys", privacyPage: "https://openrouter.ai/privacy",
        warning: "OpenRouter passes it on to the company that runs the model.")

    static let listed: [KeyCompany] = [
        anthropic,
        KeyCompany(id: "openai", name: "OpenAI", owner: "OpenAI", base: "https://api.openai.com/v1",
                   prefixes: ["sk-proj-", "sk-svcacct-"], models: ["gpt-6-luna", "gpt-5.4-mini", "gpt-5-mini"], takesEffort: true,
                   keysPage: "https://platform.openai.com/api-keys", privacyPage: "https://openai.com/policies/privacy-policy/"),
        KeyCompany(id: "google", name: "Gemini", owner: "Google", base: "https://generativelanguage.googleapis.com/v1beta/openai",
                   prefixes: ["AIza", "AQ."], models: ["gemini-3.8-flash", "gemini-3.6-flash", "gemini-3.5-flash-lite"], takesEffort: true,
                   keysPage: "https://aistudio.google.com/api-keys", privacyPage: "https://policies.google.com/privacy",
                   warning: "On Gemini's free plan, Google can use what you send to improve its products, and people there may read it. "
                       + "Google asks you not to send anything personal on that plan. A paid plan doesn't do this."),
        KeyCompany(id: "groq", name: "Groq", owner: "Groq", base: "https://api.groq.com/openai/v1",
                   prefixes: ["gsk_"], models: ["openai/gpt-oss-120b", "openai/gpt-oss-20b"], takesEffort: true,
                   keysPage: "https://console.groq.com/keys", privacyPage: "https://groq.com/privacy-policy"),
        openRouter,
        KeyCompany(id: "xai", name: "Grok", owner: "xAI", base: "https://api.x.ai/v1",
                   prefixes: ["xai-"], models: ["grok-4.3", "grok-4.7"],
                   keysPage: "https://console.x.ai", privacyPage: "https://x.ai/legal/privacy-policy"),
        KeyCompany(id: "mistral", name: "Mistral", owner: "Mistral AI", base: "https://api.mistral.ai/v1",
                   models: ["mistral-large-latest", "mistral-small-latest"],
                   keysPage: "https://console.mistral.ai/api-keys", privacyPage: "https://legal.mistral.ai/terms/privacy-policy"),
        KeyCompany(id: "deepseek", name: "DeepSeek", owner: "DeepSeek", base: "https://api.deepseek.com",
                   models: ["deepseek-flash", "deepseek-v4-pro"], takesEffort: true,
                   keysPage: "https://platform.deepseek.com/api_keys",
                   privacyPage: "https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html"),
        KeyCompany(id: "cerebras", name: "Cerebras", owner: "Cerebras", base: "https://api.cerebras.ai/v1",
                   prefixes: ["csk-"], models: ["gpt-oss-120b"], takesEffort: true,
                   keysPage: "https://cloud.cerebras.ai", privacyPage: "https://www.cerebras.ai/privacy-policy"),
        KeyCompany(id: "together", name: "Together", owner: "Together AI", base: "https://api.together.xyz/v1",
                   prefixes: ["tgp_"], models: ["openai/gpt-oss-120b"],
                   keysPage: "https://api.together.ai/settings/api-keys", privacyPage: "https://www.together.ai/privacy"),
        KeyCompany(id: "fireworks", name: "Fireworks", owner: "Fireworks AI", base: "https://api.fireworks.ai/inference/v1",
                   prefixes: ["fw_"], models: ["accounts/fireworks/models/gpt-oss-120b"],
                   keysPage: "https://app.fireworks.ai/settings/users/api-keys", privacyPage: "https://fireworks.ai/privacy-policy"),
    ]

    static let otherID = "other"

    /// Any service in OpenAI's format, at an address the reader typed. Nil
    /// unless it is a plain https one: a key must not cross the network bare.
    static func other(at address: String) -> KeyCompany? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix("/chat/completions") { text.removeLast("/chat/completions".count) }
        guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              let host = parts.host?.lowercased(), host.contains("."), parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, parts.url != nil else { return nil }
        return KeyCompany(id: otherID, name: host, owner: host, base: text, keysPage: "https://\(host)", privacyPage: "https://\(host)")
    }

    static func with(id: String, address: String?) -> KeyCompany? {
        id == otherID ? address.flatMap(other) : listed.first { $0.id == id }
    }

    /// Whose key this is, when the way it starts says so. "sk-" alone doesn't:
    /// several use it, and guessing would send a key to the wrong company.
    static func recognizing(_ key: String) -> KeyCompany? {
        listed.first { $0.prefixes.contains(where: key.hasPrefix) }
    }

    /// The best of the models a key can use.
    func preferred(from offered: [String], excluding refused: Set<String> = []) -> String? {
        let offered = offered.map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }.filter { !refused.contains($0) }
        if let known = models.first(where: offered.contains) { return known }
        func words(_ id: String) -> Set<String> { Set(id.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)) }
        // Newer than this app: a quick one that writes text.
        let writers = offered.filter {
            words($0).isDisjoint(with: ["embedding", "embed", "embeddings", "image", "audio", "tts", "whisper", "realtime", "live", "moderation", "guard",
                                        "safeguard", "transcribe", "speech", "video", "vision", "ocr", "search", "rerank", "code", "codex"])
        }
        return writers.first { !words($0).isDisjoint(with: ["mini", "flash", "haiku", "small", "fast", "lite", "instant"]) } ?? writers.first
    }
}

/// The reader's key with everything needed to use it, kept in the Keychain.
struct SavedKey: Codable, Equatable, Sendable {
    let companyID: String
    let key: String
    var address: String?
    var model: String

    var company: KeyCompany? { KeyCompany.with(id: companyID, address: address) }

    init(company: KeyCompany, key: String, model: String) {
        companyID = company.id
        self.key = key
        address = company.id == KeyCompany.otherID ? company.base : nil
        self.model = model
    }

    /// Before other companies' keys worked, a Claude key was stored bare.
    init?(_ data: Data) {
        if let saved = try? JSONDecoder().decode(SavedKey.self, from: data), saved.company != nil {
            self = saved
        } else {
            let text = String(decoding: data, as: UTF8.self)
            guard !text.isEmpty, !text.hasPrefix("{") else { return nil }
            self.init(company: .anthropic, key: text, model: KeyCompany.anthropic.models[0])
        }
    }
}
