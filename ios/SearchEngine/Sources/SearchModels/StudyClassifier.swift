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
    let kind = textPatterns.first { $0.pattern.matches(text) }?.kind ?? .unknown
    // An abstract can mention trials that aren't this study, as in
    // "randomized controlled trials are needed".
    return kind == .rct ? observationalDesign(namedIn: title) ?? .rct : kind
}

/// The observational design a title names, if it names one and no trial.
private func observationalDesign(namedIn title: String) -> StudyKind? {
    if trialInTitle.matches(title) { return nil }
    return titleDesigns.first { $0.pattern.matches(title) }?.kind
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

/// Designs a title can name outright. "In a cohort of athletes" doesn't: trials
/// say that too.
private let titleDesigns: [(kind: StudyKind, pattern: TextPattern)] = [
    (.caseControl, TextPattern(#"\bcase[- ]control (?:study|analysis)\b"#)),
    (.cohort, TextPattern(
        #"\bcohort (?:study|analysis)\b|\bretrospective (?:cohort|study|analysis|review)\b"#)),
    (.crossSectional, TextPattern(#"\bcross-?sectional (?:study|analysis|survey)\b"#)),
    (.caseReport, TextPattern(#"\bcase (?:report|series)\b"#)),
]
private let trialInTitle = TextPattern(#"\brandomi[sz]ed\b|\btrials?\b|\bRCTs?\b"#)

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

    /// Every match, reading only between two places. What lies before them can
    /// still be looked back at; nothing after `end` can be looked ahead to.
    package func all(in text: NSString, from start: Int = 0, to end: Int? = nil) -> [NSTextCheckingResult] {
        let end = end ?? text.length
        guard start <= end else { return [] }
        return expression.matches(in: end == text.length ? text as String : text.substring(to: end),
                                  options: .withTransparentBounds, range: NSRange(location: start, length: end - start))
    }

    /// The match that starts exactly there, if there is one.
    package func match(in text: NSString, at start: Int = 0) -> NSTextCheckingResult? {
        expression.firstMatch(in: text as String, options: [.anchored, .withTransparentBounds],
                              range: NSRange(location: start, length: text.length - start))
    }

    /// The pieces between the matches.
    package func split(_ text: String) -> [String] {
        let text = text as NSString
        var pieces: [String] = [], start = 0
        for match in all(in: text) {
            pieces.append(text.substring(with: NSRange(location: start, length: match.range.location - start)))
            start = match.range.upperBound
        }
        return pieces + [text.substring(from: start)]
    }

    package func replacing(in text: String, with other: (NSTextCheckingResult, NSString) -> String) -> String {
        let whole = text as NSString
        var result = "", start = 0
        for match in all(in: whole) {
            result += whole.substring(with: NSRange(location: start, length: match.range.location - start)) + other(match, whole)
            start = match.range.upperBound
        }
        return result + whole.substring(from: start)
    }

    package func replacing(in text: String, with other: String) -> String {
        expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: other)
    }
}
