import Foundation
import SearchModels

/// What the ranker needs to know about a paper.
///
/// A score is four parts, each from 0 to 1, added up by weight. Retracted
/// papers are left out before scoring, never just moved down.
struct RankablePaper: Sendable {
    /// Where the paper is in the list being ranked. Ids can repeat.
    var index = 0
    var year: Int?
    var studyType: StudyKind
    var citationCount: Int?
    var isPreprint = false
    var isRetracted = false
    /// Place in the database's own order, from 0, and how many it returned.
    var retrievalRank: Int
    var retrievalPool: Int
}

struct ScoredPaper: Sendable {
    var paper: RankablePaper
    var score: Double
    var components: [String: Double]
    var explanations: [String]
}

struct Weights: Sendable {
    var study, impact, recency, match: Double

    static let standard = Weights(study: 0.35, impact: 0.20, recency: 0.10, match: 0.35)
    /// When papers have been read for what they are about, that decides most:
    /// a strong study of something else is no answer.
    static let byMeaning = Weights(study: 0.25, impact: 0.10, recency: 0.10, match: 0.55)
}

/// Preprints are marked and moved down, never left out.
let preprintPenalty = 0.75
/// Citations a year that already count as a full score.
private let fullCitationsPerYear = 30.0
/// Full score up to 5 years old, then slowly down to a floor at 25, so
/// foundational work keeps its place.
private let recentYears = 5
private let oldYears = 25
private let recencyFloor = 0.30

/// The evidence pyramid. An unknown design sits in the middle, so a paper isn't
/// buried because its abstract didn't name one.
func studyTypeScore(_ kind: StudyKind) -> Double {
    switch kind {
    case .metaAnalysis: 1.00
    case .systematicReview: 0.95
    case .rct: 0.90
    case .cohort: 0.60
    case .caseControl: 0.50
    case .crossSectional: 0.45
    case .narrativeReview: 0.40
    case .unknown: 0.35
    case .caseReport: 0.20
    case .animal: 0.15
    case .inVitro: 0.10
    }
}

/// Citations per year, so a new paper can outrank an old one with more.
func citationImpactScore(_ citations: Int?, year: Int?, currentYear: Int) -> Double {
    // Not being covered by OpenAlex doesn't mean little cited.
    guard let citations else { return 0.30 }
    let age = known(year).map { max(1, currentYear - $0) } ?? 5
    return min(1, log1p(Double(citations) / Double(age)) / log1p(fullCitationsPerYear))
}

func recencyScore(_ year: Int?, currentYear: Int) -> Double {
    guard let year else { return recencyFloor }
    let age = max(0, currentYear - year)
    if age <= recentYears { return 1 }
    if age >= oldYears { return recencyFloor }
    let share = Double(age - recentYears) / Double(oldYears - recentYears)
    return 1 - share * (1 - recencyFloor)
}

/// Falls evenly from 1 for the database's first result to 0 for its last.
func retrievalMatchScore(rank: Int, pool: Int) -> Double {
    if pool <= 1 { return 1 }
    return 1 - Double(min(rank, pool - 1)) / Double(pool - 1)
}

func score(_ paper: RankablePaper, currentYear: Int, weights: Weights = .standard) -> ScoredPaper {
    let study = studyTypeScore(paper.studyType)
    let impact = citationImpactScore(paper.citationCount, year: paper.year, currentYear: currentYear)
    let recency = recencyScore(paper.year, currentYear: currentYear)
    let match = retrievalMatchScore(rank: paper.retrievalRank, pool: paper.retrievalPool)
    var score = weights.study * study + weights.impact * impact
        + weights.recency * recency + weights.match * match

    let year = known(paper.year)
    var explanations = [explanation(of: paper.studyType)]
    if let citations = paper.citationCount {
        explanations.append("\(citations) citations" + (year.map { " since \($0)" } ?? ""))
    } else {
        explanations.append("citation count unavailable (scored neutrally)")
    }
    if let year { explanations.append("published \(year)") }
    if paper.isPreprint {
        score *= preprintPenalty
        explanations.append("preprint — not yet peer-reviewed (score reduced, not excluded)")
    }

    return ScoredPaper(
        paper: paper,
        score: score.rounded(places: 4),
        components: [
            "study_type": study.rounded(places: 3),
            "citation_impact": impact.rounded(places: 3),
            "recency": recency.rounded(places: 3),
            "retrieval_match": match.rounded(places: 3),
        ],
        explanations: explanations)
}

/// The best papers, best first, and how many retracted ones were left out.
func rank(_ papers: [RankablePaper], limit: Int, currentYear: Int, weights: Weights = .standard) -> (top: [ScoredPaper], retracted: Int) {
    let eligible = papers.filter { !$0.isRetracted }
    let ranked = eligible.map { score($0, currentYear: currentYear, weights: weights) }.enumerated()
        // Ties keep the order they came in, which Swift's sort doesn't promise.
        .sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }
        .map(\.element)
    return (Array(ranked.prefix(limit)), papers.count - eligible.count)
}

/// Some records say 0 when they don't know the year.
private func known(_ year: Int?) -> Int? { year == 0 ? nil : year }

private func explanation(of kind: StudyKind) -> String {
    switch kind {
    case .metaAnalysis: "meta-analysis (top of the evidence hierarchy)"
    case .systematicReview: "systematic review (near-top of the evidence hierarchy)"
    case .rct: "randomized controlled trial (high-quality primary evidence)"
    case .cohort: "cohort study (observational — moderate evidence)"
    case .caseControl: "case-control study (observational — moderate evidence)"
    case .crossSectional: "cross-sectional study (observational snapshot)"
    case .narrativeReview: "narrative review (not a systematic synthesis)"
    case .caseReport: "case report (anecdotal-level evidence)"
    case .animal: "animal study (may not translate to humans)"
    case .inVitro: "in-vitro study (cell/lab-level evidence)"
    case .unknown: "study design not identifiable from the abstract"
    }
}
