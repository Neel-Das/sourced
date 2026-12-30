import Foundation

// Lengths and cuts count Unicode scalars, as the server does, so both send the
// model the same text.

extension Optional where Wrapped == String {
    /// Databases use "" and null for the same thing.
    var nonEmpty: String? { self?.isEmpty == false ? self : nil }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
    var length: Int { unicodeScalars.count }

    func cut(to limit: Int) -> String {
        limit > 0 ? String(String.UnicodeScalarView(unicodeScalars.prefix(limit))) : ""
    }

    /// Without surrounding white space.
    var trimmed: String {
        let scalars = unicodeScalars
        guard let first = scalars.firstIndex(where: { !$0.isSpace }),
              let last = scalars.lastIndex(where: { !$0.isSpace }) else { return "" }
        return String(scalars[first...last])
    }

    /// Trimmed, with every run of white space made a single space.
    var collapsed: String {
        unicodeScalars.split(whereSeparator: \.isSpace)
            .map { String($0) }.joined(separator: " ")
    }

    /// What follows the last slash: databases give identifiers as links.
    var lastPathPart: String {
        String(split(separator: "/", omittingEmptySubsequences: false).last ?? "")
    }
}

extension Unicode.Scalar {
    var isSpace: Bool { properties.isWhitespace || (0x1c...0x1f).contains(value) }
}

/// Some indexed "abstracts" are really a whole paper. The server cuts titles,
/// abstracts and summaries here too.
let longestAbstract = 20_000
