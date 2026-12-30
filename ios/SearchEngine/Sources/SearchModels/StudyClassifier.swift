import Foundation

/// Works out a paper's study design. PubMed's own labels win when they are
/// there. Otherwise the title and abstract are searched for telltale phrases.
public func classifyStudy(title: String, abstract: String, publicationTypes: [String]) -> StudyKind {
    let found = Set(publicationTypes.compactMap { pubMedKinds[$0.lowercased()] })
    if let kind = pubMedPriority.first(where: found.contains) {
        // PubMed files many systematic reviews under plain "Review".
        // A title that names its method is the better witness.
        if kind == .narrativeReview,
           let named = textPatterns.prefix(2).first(where: { $0.pattern.matches(title) }) {
            return named.kind
        }
        return kind
    }

    let text = title + "\n" + abstract
    return textPatterns.first { $0.pattern.matches(text) }?.kind ?? .unknown
}

private let pubMedKinds: [String: StudyKind] = [
    "meta-analysis": .metaAnalysis,
    "systematic review": .systematicReview,
    "randomized controlled trial": .rct,
    "clinical trial": .rct,
    "clinical trial, phase iii": .rct,
    "clinical trial, phase ii": .rct,
    "observational study": .cohort,
    "comparative study": .cohort,
    "case reports": .caseReport,
    "review": .narrativeReview,
]

/// Which label wins when a paper has several, such as "Meta-Analysis" and "Review".
private let pubMedPriority: [StudyKind] = [
    .metaAnalysis, .systematicReview, .rct, .cohort, .caseReport, .narrativeReview,
]

/// Checked in order, most specific first. The first match wins.
private let textPatterns: [(kind: StudyKind, pattern: TextPattern)] = [
    (.metaAnalysis, TextPattern(#"\bmeta-?anal"#)),
    (.systematicReview, TextPattern(#"\bsystematic(?:ally)? review"#)),
    (.rct, TextPattern(
        #"\brandomi[sz]ed(?:,| |\-)*(?:double|single|triple|placebo|controlled|clinical|crossover)"#
            + #"|\bdouble-?blind\b|\bplacebo-?controlled\b|\bRCT\b"#)),
    (.caseControl, TextPattern(#"\bcase[- ]control\b"#)),
    (.cohort, TextPattern(
        #"\b(?:prospective|retrospective|longitudinal)? ?cohort\b|\bfollow-?up study\b"#)),
    (.crossSectional, TextPattern(#"\bcross-?sectional\b|\bsurvey of\b"#)),
    (.caseReport, TextPattern(#"\bcase report\b|\bcase series\b"#)),
    (.animal, TextPattern(
        #"\b(?:in )?(?:mice|mouse|rat|rats|murine|rodent|zebrafish|porcine|canine|rabbit)s?\b"#)),
    (.inVitro, TextPattern(#"\bin vitro\b|\bcell line|\bcultured (?:cells|myotubes)"#)),
    (.narrativeReview, TextPattern(#"\bnarrative review\b|\ba review\b|\breview of the literature\b"#)),
]

/// A pattern that sees word edges where the server does.
/// The system's own `\b` treats characters like "²" and accents differently.
package struct TextPattern: Sendable {
    private let expression: NSRegularExpression

    package init(_ pattern: String, ignoringCase: Bool = true) {
        let letter = #"[\p{L}\p{N}_]"#
        let edge = "(?:(?<=\(letter))(?!\(letter))|(?<!\(letter))(?=\(letter)))"
        let spelledOut = pattern.replacingOccurrences(of: #"\b"#, with: edge)
        // Never fails: patterns are written here, and names in them are escaped.
        expression = try! NSRegularExpression(pattern: spelledOut, options: ignoringCase ? .caseInsensitive : [])
    }

    package func matches(_ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
