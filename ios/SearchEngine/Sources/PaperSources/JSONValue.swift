import Foundation

/// A loose reading of a database's JSON. Records leave fields out, or set them
/// to null, without warning, and one odd field shouldn't cost a page of results.
struct JSONValue {
    private let raw: Any?

    init(_ data: Data) throws {
        do { raw = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) }
        catch { throw PaperSourceError.unreadable }
    }

    private init(raw: Any?) { self.raw = raw }

    subscript(key: String) -> JSONValue { JSONValue(raw: (raw as? NSDictionary)?[key]) }

    var string: String? { raw as? String }
    var int: Int? { (raw as? NSNumber)?.intValue }
    var isTrue: Bool { (raw as? NSNumber)?.boolValue ?? false }
    var isNull: Bool { raw == nil || raw is NSNull }
    var items: [JSONValue] { (raw as? NSArray)?.map { JSONValue(raw: $0) } ?? [] }

    /// An identifier, which some databases send as a number.
    var identifier: String? { string ?? (raw as? NSNumber)?.stringValue }

    /// Keys come straight from the NSDictionary. A Swift dictionary treats two
    /// spellings of "é" as one key, which would lose words from an abstract.
    var entries: [(key: String, value: JSONValue)] {
        guard let fields = raw as? NSDictionary else { return [] }
        var found: [(key: String, value: JSONValue)] = []
        fields.enumerateKeysAndObjects { key, value, _ in
            if let key = key as? String { found.append((key, JSONValue(raw: value))) }
        }
        return found
    }
}
