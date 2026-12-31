import Foundation
import PaperWriting

/// One question for a model.
struct AIPrompt: Sendable, Equatable {
    let system: String
    let user: String
    /// The answer's JSON schema, byte for byte as it was written. Models
    /// fill fields in schema order, and Swift's JSON types would shuffle it.
    let schema: Data
    let maxTokens: Int

    /// Stands in for the schema until `body` puts the real one there.
    static let schemaSlot = "__schema__"

    func body(_ fields: [String: Any]) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: fields)
        // Quotes inside any text are escaped, so only the slot itself matches.
        if let slot = data.range(of: Data("\"\(Self.schemaSlot)\"".utf8)) {
            data.replaceSubrange(slot, with: schema)
        }
        return data
    }

    /// The model's answer as a JSON object, or nil if it isn't one.
    static func object(in text: String) -> Data? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"),
              start < end else { return nil }
        let data = Data(text[start...end].utf8)
        return (try? JSONSerialization.jsonObject(with: data)) is [String: Any] ? data : nil
    }
}

extension AIPrompt {
    init(_ prompt: WritingPrompt) {
        self.init(system: prompt.system, user: prompt.user, schema: Data(prompt.schema.utf8), maxTokens: prompt.maxTokens)
    }
}
