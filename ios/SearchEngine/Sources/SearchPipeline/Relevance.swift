import Foundation
import SearchModels

/// One thing a question is about, ready to look for in papers.
struct Concept: Sendable {
    let names: [String]
    private let patterns: [TextPattern]

    init(names: [String]) {
        self.names = names
        // Whole words, allowing only ordinary endings. Matching on the start of
        // a word would take creatinine, a kidney marker, for creatine.
        patterns = names.map {
            let name = NSRegularExpression.escapedPattern(for: $0.folded)
            return TextPattern(#"\b\#(name)(?:s|es|ed|ing)?\b"#, ignoringCase: false)
        }
    }

    /// Any one name counts: a paper on dihydrotestosterone is about DHT.
    func isMentioned(in foldedText: String) -> Bool {
        patterns.contains { $0.matches(foldedText) }
    }
}

extension PaperRecord {
    /// What concepts are looked for in.
    var foldedText: String { "\(title) \(abstract ?? "")".folded }
}

/// The share of the question's concepts a paper discusses. Being returned by a
/// database doesn't make a paper on topic: a much cited one about half the
/// question would outrank one about all of it.
func topicalOverlap(_ foldedText: String, _ concepts: [Concept]) -> Double {
    if concepts.isEmpty { return 1 }
    return Double(concepts.count { $0.isMentioned(in: foldedText) }) / Double(concepts.count)
}

/// Leaves out concepts no paper mentions, which are typos or made-up words.
/// They can't tell good papers from bad, and requiring them turned searches
/// that worked into "no results". The rest are still required in full.
func usableConcepts(_ concepts: [Concept], in foldedTexts: [String]) -> [Concept] {
    concepts.filter { concept in foldedTexts.contains(where: concept.isMentioned) }
}

/// The concepts to score against. The question's own words are only for when
/// there are no better ones.
func conceptsToScore(_ question: String, _ concepts: [[String]]) -> [[String]] {
    let useful = concepts
        .map { names in names.filter { !stopwords.contains($0) } }
        .filter { !$0.isEmpty }
    return useful.isEmpty ? contentWords(question).map { [$0] } : useful
}

private func contentWords(_ question: String) -> [String] {
    question.folded.unicodeScalars
        .split { !("a"..."z").contains($0) }
        .map { String($0) }
        .filter { $0.utf8.count > 2 && !stopwords.contains($0) }
}

/// Whether the queries leave out everything asked about. Given nonsense, a
/// model may search for a stand-in like "health", and what that finds is no
/// answer however good the papers are.
func searchedForSomethingElse(_ concepts: [Concept], _ queries: [String]) -> Bool {
    let searched = queries.joined(separator: " ").folded
    return !concepts.isEmpty && !concepts.contains { $0.isMentioned(in: searched) }
}
