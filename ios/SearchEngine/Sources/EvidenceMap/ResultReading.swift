import Foundation

/// The sentence that best backs up a result already decided for this outcome,
/// and the p-value that belongs to the outcome in it. Either is nil when
/// nothing fits: a wrong quote is worse than none.
public func pinned(_ result: TrialResult, in trial: Trial, topic: EvidenceTopic) -> (pValue: PValue?, quote: String?) {
    guard [.raised, .lowered, .noDifference].contains(result) else { return (nil, nil) }
    let words = Words(topic)
    let pieces = trial.sentences.enumerated().flatMap { index, sentence in
        plainText(sentence).has(notAResult) ? [] : readPieces(of: sentence, at: index, words)
    }
    // A change since the start says nothing about the other group, so it is
    // only quoted when the trial offers no comparison for this outcome.
    let hasComparison = pieces.contains { $0.comparison == .betweenGroups }
    let fitting = pieces.filter { piece in
        piece.supports(result, higherIsBetter: topic.higherIsBetter)
            && !(hasComparison && piece.comparison == .sinceTheStart)
    }
    // The first of equals, as results come in order of importance.
    guard let best = fitting.max(by: { ($0.score, $1.sentenceIndex) < ($1.score, $0.sentenceIndex) }) else { return (nil, nil) }
    return (best.comparison == .sinceTheStart ? nil : best.pValue, trial.sentences[best.sentenceIndex])
}

/// Aims, methods, background and how the groups started out.
private let notAResult = #"(?i)\b(?:(?:aim|aims|aimed|objective|purpose|goal) (?:of|was|is|were|to)|we (?:sought|hypothesi[sz]ed|investigated|examined whether|tested whether)|hypothesi[sz]ed that|to (?:investigate|determine|examine|evaluate|assess|explore|compare|test) (?:the|whether|if|how)|little is known|remains? (?:unclear|unknown)|(?:has|have) been (?:shown|reported|suggested|associated|used)|previous (?:studies|research|trials)|studies have|at baseline|baseline characteristics|(?:was|were) (?:measured|recorded|collected|administered|randomi[sz]ed|randomly|assigned|used to)|(?:was|were) assessed (?:using|by|with|at|before)|significance (?:was|level)|primary (?:outcome|endpoint|end point) (?:was|is|were) (?:the |a |an )?(?!not|significantly|similar|lower|higher|reduced|improved)|will be|is a common|future (?:studies|research))\b"#

private struct Words {
    let treatment, outcome, otherTreatments, otherOutcomes: String

    init(_ topic: EvidenceTopic) {
        treatment = matcher(topic.treatmentWords)
        outcome = matcher(topic.outcomeWords)
        // Left out when they share a word with the topic: "walking" and "exercise".
        func others(_ subjects: [Subject], _ own: [String]) -> String {
            matcher(subjects.filter { Set($0.words).isDisjoint(with: own) }.flatMap(\.words))
        }
        otherTreatments = others(treatmentSubjects, topic.treatmentWords)
        otherOutcomes = others(outcomeSubjects, topic.outcomeWords)
    }
}

/// The part of a sentence holding one result.
private struct Piece {
    enum Comparison { case betweenGroups, sinceTheStart, unstated }
    enum Direction { case up, down, better, worse, mixed }

    var sentenceIndex: Int
    var comparison: Comparison
    var saysNone: Bool
    var saysChange: Bool
    var direction: Direction?
    /// Only when it clearly belongs to this outcome.
    var pValue: PValue?
    var score: Int

    func supports(_ result: TrialResult, higherIsBetter: Bool?) -> Bool {
        if result == .noDifference {
            if let pValue { return pValue.isNotSignificant && (saysNone || !saysChange || comparison != .sinceTheStart) }
            return saysNone
        }
        if saysNone || !saysChange { return false }
        if let pValue, !pValue.isSignificant { return false }
        let wentUp: Bool? = switch direction {
        case .up: true
        case .down: false
        case .better: higherIsBetter
        case .worse: higherIsBetter.map { !$0 }
        case .mixed, nil: nil
        }
        return wentUp == nil || wentUp == (result == .raised)
    }
}

extension PValue {
    var isSignificant: Bool { sign != .above && value <= 0.05 }
    /// "p < 0.1" and "p > 0.01" settle nothing either way.
    var isNotSignificant: Bool { sign == .equal ? value > 0.05 : sign == .above && value >= 0.05 }
}

private let none = #"\b(?:no (?:\w+ ){0,3}?(?:differen\w+|effects?|changes?|improvements?|benefits?|reductions?|increases?|decreases?|impact|influence|evidence|association)|(?:did|do|does|was|were|is|are|had) not\b|didn't|wasn't|weren't|not (?:\w+ )?(?:significant\w*|differ\w*|statistically|improve\w*|change\w*|affect\w*|superior|better)|non-?significant\w*|insignificant\w*|failed to|similar\w*|comparable|unchanged|unaffected|neither|without (?:\w+ )?(?:effect|change|difference)\w*|no more|no better|n\.?s\.?(?=[);,]))\b|\bnor\b"#
private let change = #"\b(?:increas\w+|improv\w+|enhanc\w+|rose|rise|higher|greater|longer|more|better|gain\w*|decreas\w+|reduc\w+|lower\w*|fewer|shorte\w+|less|declin\w+|fell|drop\w*|alleviat\w+|reliev\w+|ameliorat\w+|attenuat\w+|worse\w*|effective\w*|superior|differ\w*|prolong\w+|extend\w+|benefi\w+|significant(?:ly)? effect)\b"#
private let between = #"\b(?:compared (?:with|to)|in comparison|versus|vs|than|placebo|controls?|between[- ](?:the )?(?:\w+ )?(?:groups?|arms?|treatments|conditions|trials)|group differences?|the groups|(?:both|two|all|three) (?:groups|arms|conditions)|group (?:x|×|by|\*) time|time (?:x|×|by|\*) group|relative to|superior|interaction)\b"#
private let sinceStart = #"\b(?:(?:from|to|than|with|versus|vs|over) (?:the )?baseline|baseline values?|within[- ](?:the )?(?:\w+ )?groups?|pre- ?(?:to|and|vs)|before and after|pre-?(?:treatment|intervention|test)|over time|in both groups|(?:both|all) groups)\b"#

/// Cuts a sentence after each p-value and at words like "but", so that each
/// part holds one result, then reads the parts that name the outcome.
private func readPieces(of sentence: String, at index: Int, _ words: Words) -> [Piece] {
    let text = plainText(sentence).replacingOccurrences(of: #"(?<=\d)\x{00b7}(?=\d)"#, with: ".", options: .regularExpression)
    let namesTreatment = text.has(words.treatment)
    // "Melatonin improved sleep" in a trial of both isn't about magnesium.
    if !namesTreatment, text.has(words.otherTreatments) { return [] }
    // Two p-values listed in order can't be safely matched up.
    let inOrder = text.has("respectively")

    return parts(of: text).compactMap { part in
        guard part.has(words.outcome) else { return nil }
        // "compared with placebo" may sit in the next part, but "from
        // baseline" counts only where it is said.
        let comparison: Piece.Comparison = part.replacingOccurrences(of: sinceStart, with: " ", options: .regularExpression).has(between)
            ? .betweenGroups : part.has(sinceStart) ? .sinceTheStart : text.has(between) && !text.has(sinceStart) ? .betweenGroups : .unstated
        let found = pValues(in: part)
        let tied = inOrder || found.count != 1 ? nil : isTied(part, words) ? found.first : nil
        let saysNone = part.has(none)
        var score = comparison == .betweenGroups ? 4 : comparison == .sinceTheStart ? -4 : 0
        if tied != nil { score += 3 }
        if namesTreatment { score += 2 }
        if text.has(#"\b(?:significant\w*|primary)\b"#) { score += 1 }
        if text.has(#"\b(?:may|might|could|suggests?|appears?|seems?|conclusions?)\b"#) { score -= 2 }
        if text.has(#"\b(?:subgroup|among those|in (?:the )?(?:women|men|patients with|participants with))\b"#) { score -= 2 }
        return Piece(sentenceIndex: index, comparison: comparison, saysNone: saysNone, saysChange: part.has(change),
                     direction: direction(of: part), pValue: tied, score: score)
    }
}

private func parts(of text: String) -> [String] {
    let whole = text as NSString
    var cuts: [Int] = []
    for match in matches(pValue, in: text) {
        // Through the rest of its bracket, and "for sleep" if that follows.
        let rest = whole.substring(from: match.range.upperBound) as NSString
        let tail = matches(#"^[^()\[\]]{0,80}[)\]]|^"#, in: rest as String).first?.range.length ?? 0
        let after = rest.substring(from: tail)
        let owned = matches(#"^ (?:for|in) (?:(?!\band\b|\bp ?[=<>])[^,;])*"#, in: after).first?.range.length ?? 0
        cuts.append(match.range.upperBound + tail + owned)
    }
    cuts += matches(#";|,? \b(?:but|whereas|while|although|though|however|yet|nor)\b|,? and (?=(?:no|did not|there (?:was|were)|(?:\w+ ){1,5}?(?:was|were|did|increased|decreased|improved|fell|rose)\b))"#, in: text).map(\.range.location)
    var found: [String] = [], start = 0
    for cut in (cuts + [whole.length]).sorted() where cut > start {
        let part = whole.substring(with: NSRange(location: start, length: cut - start))
        // Two p-values in one bracket, or a bare leftover, belong to the part before.
        if !found.isEmpty, !part.has("[a-z]{4}") { found[found.count - 1] += part } else { found.append(part) }
        start = cut
    }
    return found
}

/// Whether the p-value is about this outcome and not another beside it.
private func isTied(_ part: String, _ words: Words) -> Bool {
    if part.has(#"\b(?:trend|heterogeneity|non-?inferior\w*|correlat\w+|associated with|set at|sex|gender)\b"#) { return false }
    return !part.has(words.otherOutcomes)
}

private let pValue = #"(?<![a-z])p(?:s|[- ]?values?)?(?:[- ]?(?:adjusted|adj|corrected|for interaction|interaction|between))? ?(?:(?<sign><=|>=|[=<>≤≥≦≧⩽⩾])|(?:of|was|is)) ?(?<value>\d?[.,] ?\d+|[01](?![\d.,]))"#

private func pValues(in text: String) -> [PValue] {
    let whole = text as NSString
    return matches(pValue, in: text).compactMap { match in
        let digits = whole.substring(with: match.range(withName: "value")).replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: " ", with: "")
        guard let value = Double(digits.hasPrefix(".") ? "0" + digits : digits), value <= 1 else { return nil }
        let place = match.range(withName: "sign")
        let sign = place.location == NSNotFound ? "=" : whole.substring(with: place)
        return PValue("<≤≦⩽".contains(sign.prefix(1)) ? .below : ">≥≧⩾".contains(sign.prefix(1)) ? .above : .equal, value)
    }
}

/// Which way the outcome itself went, when the words settle it.
private func direction(of part: String) -> Piece.Direction? {
    var text = part
    // "A greater reduction" is a reduction, and "than" comparisons stay as they are.
    text = text.replacingOccurrences(of: #"\b(?:greater|larger|more|higher|bigger|significant) (?=(?:\w+ ){0,2}?(?:reduc|decreas|declin|improv|drop))"#, with: "", options: .regularExpression)
    let better = text.has(#"\b(?:improv\w+|better|enhanc\w+|alleviat\w+|reliev\w+|ameliorat\w+|benefi\w+|effective\w*|superior)\b"#)
    let worse = text.has(#"\b(?:worse\w*|impair\w+|deteriorat\w+)\b"#)
    if better != worse { return better ? .better : .worse }
    if better { return .mixed }
    // On these, a lower number means more of the outcome, or the reverse.
    if text.has(#"\b(?:insomnia|latency|psqi|pittsburgh|isi|severity index|awaken\w*|wake|waso|errors?|reaction time|disturbances?|loss|relief|time to|threshold|tolerance|sensitivity|onset)\b"#) { return nil }
    let up = text.has(#"\b(?:increas\w+|higher|greater|rose|rise|longer|more|gain\w*|prolong\w+|extend\w+)\b"#)
    let down = text.has(#"\b(?:decreas\w+|reduc\w+|lower\w*|fewer|shorte\w+|less|declin\w+|fell|drop\w*|attenuat\w+)\b"#)
    return up && down ? .mixed : up ? .up : down ? .down : nil
}
