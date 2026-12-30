import Foundation
import SearchModels

extension String {
    /// Lowercase and without accents, so "Sjögren" and "sjogren" are one word.
    var folded: String {
        let letters = serverLowercased.decomposedStringWithCompatibilityMapping.unicodeScalars
            .filter { $0.properties.canonicalCombiningClass == .notReordered }
        return String(String.UnicodeScalarView(letters))
    }

    /// Swift's own version misses that a capital sigma ending a Greek word
    /// becomes "ς" rather than "σ".
    var serverLowercased: String {
        guard unicodeScalars.contains("Σ") else { return lowercased() }
        let letters = Array(unicodeScalars)
        var result = ""
        for (index, letter) in letters.enumerated() {
            if letter == "Σ" {
                let before = letters[..<index].last { !$0.properties.isCaseIgnorable }
                let after = letters[(index + 1)...].first { !$0.properties.isCaseIgnorable }
                let endsWord = before?.properties.isCased == true && after?.properties.isCased != true
                result += endsWord ? "ς" : "σ"
            } else {
                result += letter.properties.lowercaseMapping
            }
        }
        return result
    }

    /// The same question however it was spaced or capitalised.
    var normalizedQuery: String { serverLowercased.collapsingSpaces }

    var trimmed: String {
        let letters = unicodeScalars.drop(while: \.isSpace)
        guard let last = letters.lastIndex(where: { !$0.isSpace }) else { return "" }
        return String(letters[...last])
    }

    /// The first so many characters, counted as the server counts them.
    func cut(to length: Int) -> String { String(unicodeScalars.prefix(length)) }
}

extension String? {
    /// Nil when there is nothing in it, since databases send both.
    var filled: String? { self?.isEmpty == false ? self : nil }
}

extension [String] {
    /// Without repeats, first ones kept. Compared by bytes, because Swift
    /// calls two spellings of "é" equal and the server does not.
    var withoutRepeats: [String] {
        var seen: Set<[UInt8]> = []
        return filter { seen.insert([UInt8]($0.utf8)).inserted }
    }
}

extension Double {
    /// Rounded by its printed digits, as Python does. Multiplying and dividing
    /// instead gets some last digits wrong.
    func rounded(places: Int) -> Double {
        Double(String(format: "%.\(places)f", self)) ?? self
    }
}
