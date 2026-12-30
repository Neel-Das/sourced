import Foundation

/// A part of a paper worth reading. Lower rank is more valuable.
struct PaperSection: Equatable {
    var rank: Int
    var title: String
    var text: String
}

// One set of rules for tagged XML and for PDFs, so what the model reads doesn't
// depend on which source answered first.

// A paper states its finding in the conclusion and supports it in the results.
// The introduction and references are left out: they are about other people's
// studies, and a summary built from them would credit this one with their work.
private let priorities = [
    ("conclusion", 1), ("discussion", 2), ("results", 3), ("findings", 3), ("method", 4),
    ("materials", 4), ("design", 4), ("participants", 4), ("intervention", 4),
]
private let skipped = [
    "reference", "acknowledg", "funding", "conflict", "competing interest", "supplementary",
    "author contribution", "abbreviation", "ethics",
]

/// How valuable a section is, or nil to leave it out.
func sectionRank(_ title: String) -> Int? {
    let title = title.lowercased()
    guard !skipped.contains(where: title.contains) else { return nil }
    return priorities.first { title.contains($0.0) }?.1
}

/// Fits the most valuable sections into `limit` characters. They are chosen by
/// value but kept in the paper's own order.
func assemble(_ sections: [PaperSection], limit: Int) -> String {
    var chosen: [(index: Int, text: String)] = []
    var used = 0
    for (index, section) in sections.enumerated().sorted(by: {
        ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset)
    }) {
        let cost = section.title.length + section.text.length + 4
        guard used + cost > limit else {
            chosen.append((index, "\(section.title): \(section.text)"))
            used += cost
            continue
        }
        // Cut the first one that doesn't fit, then stop: part of a conclusion
        // is worth more than a whole methods section.
        let left = limit - used - section.title.length - 4
        if left > 300 {
            let start = section.text.cut(to: left)
            let whole = start.range(of: " ", options: .backwards).map { String(start[..<$0.lowerBound]) }
            chosen.append((index, "\(section.title): \(whole ?? start)…"))
        }
        break
    }
    return chosen.sorted { $0.index < $1.index }.map(\.text).joined(separator: "\n\n")
}

// MARK: Hyphens

// Words that really take a hyphen in a study description. At a line break
// "double-blind" looks just like "anthro-pometric", and these are the words the
// design of a study is described in.
private let compoundPrefixes: Set<String> = [
    "double", "single", "triple", "placebo", "cross", "self", "non", "pre", "post", "long",
    "short", "high", "low", "well", "open", "randomized", "randomised", "blinded", "sham",
    "follow", "within", "between", "age", "sex", "dose", "time", "co", "re", "semi", "multi",
    "inter", "intra",
]

/// Rejoins words a PDF split across lines or columns, which would otherwise
/// reach the model as nonsense in the middle of a finding. For PDFs only: XML
/// has no line breaks to mend, and this would damage real compounds.
func dehyphenated(_ text: String) -> String {
    [#"(\w+?)\s*-\s*\n\s*(\w+)"#, #"(\w+?)-[ \t]+(\w+)"#].reduce(text, rejoin)
}

private func rejoin(_ text: String, _ pattern: String) -> String {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
    let source = text as NSString
    var result = "", position = 0
    for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
        let head = source.substring(with: match.range(at: 1))
        let tail = source.substring(with: match.range(at: 2))
        // A capital usually means a new sentence or a name after a dash.
        guard tail.unicodeScalars.first?.properties.isLowercase == true else { continue }
        result += source.substring(with: NSRange(location: position, length: match.range.location - position))
        result += compoundPrefixes.contains(head.lowercased()) ? "\(head)-\(tail)" : head + tail
        position = NSMaxRange(match.range)
    }
    return result + source.substring(from: position)
}
