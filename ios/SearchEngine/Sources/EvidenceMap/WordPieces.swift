import Foundation

/// Splits text into the pieces the reading model knows, exactly as it was taught.
public struct WordPieces: Sendable {
    public static let padding: Int32 = 0
    private let ids: [String: Int32]
    private let unknown: Int32
    let start: Int32
    let end: Int32

    /// One piece a line, in the model's order.
    public init?(vocabulary: String) {
        var ids: [String: Int32] = [:]
        for (index, piece) in vocabulary.split(separator: "\n", omittingEmptySubsequences: false).enumerated() where !piece.isEmpty {
            ids[String(piece)] = Int32(index)
        }
        guard let unknown = ids["[UNK]"], let start = ids["[CLS]"], let end = ids["[SEP]"] else { return nil }
        self.ids = ids
        self.unknown = unknown
        self.start = start
        self.end = end
    }

    public func pieces(_ text: String) -> [Int32] {
        words(text).flatMap(split)
    }

    /// The question and the abstract together. The abstract loses its beginning
    /// if it is too long: results come at the end.
    public func input(treatment: String, outcome: String, abstract: String, length: Int) -> (ids: [Int32], isAbstract: [Int32], count: Int) {
        let question = Array(pieces("\(treatment) ; \(outcome)").prefix(60))
        let text = pieces(abstract).suffix(length - question.count - 3)
        let used = [start] + question + [end] + text + [end]
        let spare = length - used.count
        return (used + Array(repeating: Self.padding, count: spare),
                Array(repeating: 0, count: question.count + 2) + Array(repeating: 1, count: text.count + 1) + Array(repeating: 0, count: spare),
                used.count)
    }

    private func words(_ text: String) -> [String] {
        var words: [String] = [], word = String.UnicodeScalarView()
        func finish() {
            if !word.isEmpty { words.append(String(word)) }
            word = String.UnicodeScalarView()
        }
        for scalar in text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .nonspacingMark: continue
            case .spaceSeparator: finish()
            case .control, .format, .surrogate, .privateUse, .unassigned:
                if scalar == "\n" || scalar == "\t" || scalar == "\r" { finish() }
            default:
                if Self.isPunctuation(scalar) || Self.isIdeograph(scalar) {
                    finish()
                    words.append(String(scalar))
                } else {
                    word.append(scalar)
                }
            }
        }
        finish()
        return words
    }

    private static func isPunctuation(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 33...47, 58...64, 91...96, 123...126: return true
        default: break
        }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation: return true
        default: return false
        }
    }

    private static func isIdeograph(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x20000...0x2CEAF, 0xF900...0xFAFF, 0x2F800...0x2FA1F: return true
        default: return false
        }
    }

    /// The longest known piece each time; a word with any unknown part is unknown.
    private func split(_ word: String) -> [Int32] {
        let letters = Array(word.unicodeScalars)
        guard letters.count <= 100 else { return [unknown] }
        var found: [Int32] = [], from = 0
        while from < letters.count {
            var to = letters.count, match: Int32?
            while to > from {
                var piece = String.UnicodeScalarView(letters[from..<to])
                if from > 0 { piece.insert(contentsOf: "##".unicodeScalars, at: piece.startIndex) }
                if let id = ids[String(piece)] { match = id; break }
                to -= 1
            }
            guard let match else { return [unknown] }
            found.append(match)
            from = to
        }
        return found
    }
}
