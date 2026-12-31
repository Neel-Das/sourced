import Foundation
import SearchModels

/// Suggests what to search for, such as a model on the reader's own account.
/// The answer is tidied before use, and any error falls back to the lexicon.
public protocol SearchTermWriter: Sendable {
    func terms(for question: String) async throws -> SearchTerms
}

/// The lexicon's reading of a question, without a model.
public func lexiconTerms(for question: String) -> SearchTerms {
    let (concepts, plainWords) = readConcepts(in: question)
    let queries = [concepts.query, plainWords.joined(separator: " ")]
        .filter { !$0.isEmpty }.withoutRepeats
    return SearchTerms(queries: queries.isEmpty ? [question] : queries,
                       broadened: broaden(question), concepts: concepts)
}

/// A model's answer made safe to use, or nil when it has no queries.
///
/// Searching and scoring must share these terms. When only the search had the
/// corrected spelling, papers were scored against the typo and all failed.
func tidied(_ answer: SearchTerms, for question: String) -> SearchTerms? {
    let queries = answer.queries.map(\.trimmed).filter { !$0.isEmpty }.prefix(3)
    if queries.isEmpty { return nil }
    let read = readConcepts(in: question).concepts
    // The server answers with this same reading when it has no model. That one
    // is kept whole: cutting it short would score papers on half the question.
    let concepts = answer.concepts == read ? read : tidiedConcepts(answer.concepts)
    return SearchTerms(
        queries: withLiteralQuery(question, Array(queries)),
        broadened: broaden(question, suggested: answer.broadened.trimmed),
        concepts: concepts.isEmpty ? read : concepts)
}

func tidiedConcepts(_ concepts: [[String]]) -> [[String]] {
    concepts.prefix(4).compactMap { names in
        let usable = names.map(\.trimmed.serverLowercased)
            // Single characters and stray punctuation match far too much.
            .filter { $0.unicodeScalars.count > 1 }
            .withoutRepeats
        return usable.isEmpty ? nil : Array(usable.prefix(8))
    }
}

/// Splits a question into concepts, in the order asked, and its plain words.
/// A word the lexicon doesn't know becomes a concept with only that name.
func readConcepts(in question: String) -> (concepts: [[String]], plainWords: [String]) {
    let kept = question.folded.unicodeScalars.map { letter -> UInt8 in
        switch letter {
        case "a"..."z", "0"..."9", "'", "-": UInt8(ascii: letter)
        case "\u{2019}": UInt8(ascii: "'")
        default: space
        }
    }
    let plain = kept.split(separator: space)
    var rest = Array(plain.joined(separator: [space]))
    var found: [(position: Int, names: [String])] = []

    for (phrase, names) in phrases {
        let places = wholeWordPlaces(of: phrase, in: rest)
        guard let first = places.first else { continue }
        // Blanked at the same length, so later positions stay true.
        for place in places {
            for index in place..<place + phrase.count { rest[index] = space }
        }
        if !found.contains(where: { $0.names[0] == names[0] }) { found.append((first, names)) }
    }

    for word in rest.indices.split(whereSeparator: { rest[$0] == space }) {
        // Leading dashes and quotes are not part of a word.
        let word = word.drop { !isLetterOrDigit(rest[$0]) }
        guard let start = word.first, word.count > 1 else { continue }
        let name = String(decoding: rest[start..<start + word.count], as: UTF8.self)
        if !filler.contains(name) { found.append((start, [name])) }
    }

    let words = plain.map { String(decoding: $0, as: UTF8.self) }
    // Every find has its own position, so the order is never in doubt.
    return (found.sorted { $0.position < $1.position }.map(\.names),
            words.filter { !filler.contains($0) })
}

private let space = UInt8(ascii: " ")

/// Longest first, so "kidney function" is claimed before "kidney". Equal
/// lengths keep the lexicon's order.
private let phrases: [(phrase: [UInt8], names: [String])] = lexicon
    .flatMap { entry in entry.typed.map { (phrase: Array($0.utf8), names: entry.paperForms) } }
    .enumerated()
    .sorted { ($1.element.phrase.count, $0.offset) < ($0.element.phrase.count, $1.offset) }
    .map(\.element)

private func isLetterOrDigit(_ byte: UInt8) -> Bool {
    (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
}

private func wholeWordPlaces(of phrase: [UInt8], in text: [UInt8]) -> [Int] {
    var places: [Int] = []
    var start = 0
    while start + phrase.count <= text.count {
        let end = start + phrase.count
        if text[start..<end].elementsEqual(phrase),
           start == 0 || !isLetterOrDigit(text[start - 1]),
           end == text.count || !isLetterOrDigit(text[end]) {
            places.append(start)
            start = end
        } else {
            start += 1
        }
    }
    return places
}

/// Puts the lexicon's reading ahead of the model's, which tends to elaborate:
/// asked about lifting every day it searched for overtraining, and the papers
/// on training frequency never turned up. Only when the lexicon knows every
/// word, since an unknown one may be a typo the model already corrected.
func withLiteralQuery(_ question: String, _ queries: [String]) -> [String] {
    let concepts = readConcepts(in: question).concepts
    if concepts.count < 2 || concepts.contains(where: { $0.count == 1 }) { return queries }
    return Array(([concepts.query] + queries).withoutRepeats.prefix(3))
}

/// Whether two questions ask the same thing, ignoring phrasing.
func isSameTopic(_ one: String, _ other: String) -> Bool {
    func names(_ question: String) -> Set<String> { Set(readConcepts(in: question).concepts.map { $0[0] }) }
    return names(one) == names(other)
}

/// A broader question, or "" when there isn't one. Offering the same question
/// back gives a button that seems to do nothing, so a suggestion that only
/// rewords it is replaced by the question without its narrowest part.
func broaden(_ question: String, suggested: String = "") -> String {
    if !suggested.isEmpty, !isSameTopic(question, suggested) { return suggested }
    var concepts = readConcepts(in: question).concepts
    if concepts.count < 2 { return "" }
    // Words the lexicon doesn't know are the likeliest to be over-specific.
    concepts.remove(at: concepts.lastIndex { $0.count == 1 } ?? concepts.count - 1)
    return concepts.query
}

private extension [[String]] {
    var query: String { map { $0[0] }.joined(separator: " ") }
}
