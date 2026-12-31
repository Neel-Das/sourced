import Foundation
import SearchModels

/// Whether a finding met its study's own bar.
public enum Significance: String, Codable, CaseIterable, Sendable {
    case significant
    case notSignificant = "not_significant"
    case mixed
    case notReported = "not_reported"
}

public struct Claim: Codable, Equatable, Sendable {
    public var text: String
    /// Counted from 1, in the order the papers were given.
    public var citations: [Int]
    public var significance: Significance

    enum CodingKeys: String, CodingKey {
        case text, significance
        case citations = "citation_indexes"
    }
}

/// A synthesis that is fit to show. Without claims there wasn't enough to go on.
public struct Synthesis: Equatable, Sendable {
    public var claims: [Claim]
    public var hasConflicts: Bool
    public var caveats: [String]
}

public struct Breakdown: Equatable, Sendable {
    public var verdict: String
    public var design: String
    public var purpose: String
}

private enum Limits {
    static let claims = 12
    static let caveats = 8
}

/// Turns what a model wrote into something fit to show.
///
/// This is where the app's main promise is kept: a claim survives only if it
/// points at a paper the model was really given. A claim that leaves out its
/// p-value is checked against the abstract's.
public func checkedSynthesis(_ answer: Data, papers: [PaperRecord]) -> Synthesis {
    let papers = papers.prefix(mostPapersRead)
    let fields = object(answer)
    var claims: [Claim] = [], seen: Set<String> = []
    var contradictory: [String] = [], disputed: [String] = []

    for case let proposed as [String: Any] in fields["claims"] as? [Any] ?? [] {
        let text = withoutPointers(string(proposed["text"]), paperCount: papers.count)
        guard !text.isEmpty, !seen.contains(text.lowercased()) else { continue }
        // Citing a ninth paper out of eight is making up a source, and an
        // uncited claim is just an assertion. Both are dropped.
        let citations = Set((proposed["citation_indexes"] as? [Any] ?? []).compactMap(wholeNumber)
            .filter { 1...max(1, papers.count) ~= $0 && !papers.isEmpty }).sorted()
        if citations.isEmpty { continue }

        let tag = (proposed["significance"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var significance = checkedSignificance(text, tag.flatMap(Significance.init) ?? .notReported)
        if Reading(of: text).contradicts {
            contradictory.append(text)
        } else if sourceDisagrees(with: text, abstracts: citations.map { papers[$0 - 1].abstract ?? "" }) {
            significance = .notReported
            disputed.append(text)
        }
        seen.insert(text.lowercased())
        claims.append(Claim(text: text, citations: citations, significance: significance))
        if claims.count >= Limits.claims { break }
    }

    let caveats = (fields["caveats"] as? [Any] ?? []).map(string).filter { !$0.isEmpty }
        .map { withoutPointers($0, paperCount: papers.count) }
    // Ours go first, so the cap can only drop the model's.
    return Synthesis(claims: claims, hasConflicts: isTrue(fields["conflicts_noted"]),
                     caveats: Array((wordingCaveat(contradictory) + sourceCaveat(disputed) + caveats).prefix(Limits.caveats)))
}

public func checkedBreakdown(_ answer: Data) -> Breakdown {
    let fields = object(answer)
    return Breakdown(verdict: string(fields["verdict"]), design: string(fields["design"]), purpose: string(fields["purpose"]))
}

// MARK: Caveats

/// One caveat however many claims, so it can't crowd out the model's. It blames
/// the summary, not the study: the slip may be the model's. It quotes the claim
/// because the app lists caveats apart from claims.
private func wordingCaveat(_ claims: [String]) -> [String] {
    caveat(claims, "the wording and the p-value disagree about whether the result was significant")
}

/// The same for claims that left out a p-value the abstract gives.
private func sourceCaveat(_ claims: [String]) -> [String] {
    caveat(claims, "the wording doesn't match a p-value in the paper's abstract")
}

private func caveat(_ claims: [String], _ problem: String) -> [String] {
    if claims.isEmpty { return [] }
    let quoted = claims.map { claim in
        var start = claim.collapsingSpaces.split(separator: " ").prefix(7).joined(separator: " ")
        while let last = start.last, ",.;:".contains(last) { start.removeLast() }
        return "\u{201C}\(start)\u{2026}\u{201D}"
    }.joined(separator: " and ")
    let isOne = claims.count == 1
    return ["In the \(isOne ? "finding that begins" : "findings that begin") \(quoted), \(problem), "
        + "so it isn't labelled either way. Check the \(isOne ? "paper" : "papers")."]
}

// MARK: Reading the answer

/// "(1)", "[2, 3]", "(study 2)": a pointer into the numbered list the model saw.
private let pointer = TextPattern(
    #"\s*[(\[](?:(?:stud(?:y|ies)|papers?)\s*)?(\d{1,2}(?:\s*[,–-]\s*\d{1,2})*)[)\]]"#)
private let number = TextPattern(#"\d+"#)

/// Without references by number, which mean nothing to the reader: the app
/// shows sources by name. Other bracketed numbers are left alone.
private func withoutPointers(_ text: String, paperCount: Int) -> String {
    pointer.replacing(in: text) { match, whole in
        let list = whole.substring(with: match.range(at: 1)) as NSString
        let numbers = number.all(in: list).map { Int(list.substring(with: $0.range)) ?? 0 }
        return numbers.allSatisfy { $0 >= 1 && $0 <= paperCount } ? "" : whole.substring(with: match.range)
    }.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func object(_ answer: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any] ?? [:]
}

/// A text field, or "" when the model sent something else.
private func string(_ value: Any?) -> String {
    (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
}

private func isBoolean(_ value: NSNumber) -> Bool { CFGetTypeID(value) == CFBooleanGetTypeID() }

private func isTrue(_ value: Any?) -> Bool {
    (value as? NSNumber).map { isBoolean($0) && $0.boolValue } ?? false
}

private func wholeNumber(_ value: Any) -> Int? {
    guard let value = value as? NSNumber, !isBoolean(value) else { return nil }
    return Int(exactly: value.doubleValue)
}
