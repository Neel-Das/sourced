import Foundation

/// One question for a model, written by Sourced's server.
struct AIPrompt: Sendable, Equatable {
    let system: String
    let user: String
    /// The answer's JSON schema, byte for byte as the server sent it. Models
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

/// Finds the exact bytes of one top-level value in a JSON object.
enum RawJSON {
    static func value(of key: String, in json: Data) -> Data? {
        let bytes = [UInt8](json)
        let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\")
        var depth = 0, i = 0
        var name: String?          // the last top-level string read
        var start: Int?            // where the wanted value begins
        while i < bytes.count {
            let byte = bytes[i]
            if byte == quote {
                let open = i
                i += 1
                while i < bytes.count, bytes[i] != quote { i += bytes[i] == backslash ? 2 : 1 }
                if depth == 1, start == nil, i < bytes.count {
                    name = String(decoding: bytes[(open + 1)..<i], as: UTF8.self)
                }
            } else if byte == UInt8(ascii: "{") || byte == UInt8(ascii: "[") {
                depth += 1
            } else if byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]") {
                depth -= 1
                if depth == 0, let start { return Data(bytes[start..<i]) }
            } else if depth == 1, byte == UInt8(ascii: ":"), name == key, start == nil {
                start = i + 1
            } else if depth == 1, byte == UInt8(ascii: ","), let start {
                return Data(bytes[start..<i])
            }
            i += 1
        }
        return nil
    }
}
