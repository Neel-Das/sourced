import Foundation

/// The sentence that best backs up a result already decided for this outcome,
/// and the p-value that belongs to the outcome in it. Either is nil when
/// nothing fits: a wrong quote is worse than none.
public func pinned(_ result: TrialResult, in trial: Trial, topic: EvidenceTopic) -> (pValue: PValue?, quote: String?) {
    guard [.raised, .lowered, .noDifference].contains(result) else { return (nil, nil) }
    let words = Words(topic)
    let start = endOfBackground(trial.sentences)
    let pieces = trial.sentences.enumerated().flatMap { index, sentence in
        index < start || plainText(sentence).has(notAResult) ? [] : readPieces(of: sentence, at: index, words)
    }
    // A change since the start says nothing about the other group, so it is
    // only quoted when the trial offers no comparison for this outcome.
    let hasComparison = pieces.contains { $0.comparison == .betweenGroups || $0.sentenceCompares }
    let fitting = pieces.filter { piece in
        piece.supports(result, higherIsBetter: topic.higherIsBetter)
            && !(hasComparison && piece.comparison == .sinceTheStart)
    }
    // The first of equals, as results come in order of importance.
    guard let best = fitting.max(by: { ($0.score, $1.sentenceIndex) < ($1.score, $0.sentenceIndex) }) else { return (nil, nil) }
    return (best.comparison == .sinceTheStart ? nil : best.pValue, trial.sentences[best.sentenceIndex])
}

/// Where an abstract stops saying what was known and starts on this trial.
private func endOfBackground(_ sentences: [String]) -> Int {
    let method = #"(?i)randomi[sz]|double-blind|placebo-controlled|cross-?over|\bwere (?:recruited|enrol+ed|assigned|given|allocated)\b"#
    // Found only late on, it says nothing about what came before.
    return sentences.prefix((sentences.count + 1) / 2).firstIndex { $0.has(method) } ?? 0
}

/// Aims, methods, background and how the groups started out.
private let notAResult = #"(?i)\b(?:(?:aim|aims|aimed|objective|purpose|goal) (?:of|was|is|were|to)|we (?:sought|hypothesi[sz]ed|investigated|examined whether|tested whether)|hypothesi[sz]ed that|to (?:investigate|determine|examine|evaluate|assess|explore|compare|test) (?:the|whether|if|how)|little is known|remains? (?:unclear|unknown)|(?:has|have) been (?:shown|reported|suggested|associated|used)|previous (?:study|studies|research|trials)|during the previous|studies (?:that )?have|often|at baseline|^baseline|baseline characteristics|inversely associated|(?:is|are) discussed|subjects with serum|(?:was|were) (?:measured|recorded|collected|administered|randomi[sz]ed|randomly|assigned|used to)|(?:was|were) assessed (?:using|by|with|at|before)|significance (?:was|level)|(?:outcomes?|endpoints?|end points?|outcome measures?) (?:was|is|were) (?!not|no |significantly|similar|lower|higher|reduced|improved)|will be|is a common|future (?:studies|research))\b"#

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
    enum Direction { case up, down, better, worse }

    var sentenceIndex: Int
    var comparison: Comparison
    /// The sentence compares groups, even if this part of it doesn't.
    var sentenceCompares: Bool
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
        case nil: nil
        }
        // Something changed, but not which way: that backs up neither.
        return wentUp == (result == .raised)
    }
}

extension PValue {
    var isSignificant: Bool { sign != .above && value <= 0.05 }
    /// "p < 0.1" and "p > 0.01" settle nothing either way.
    var isNotSignificant: Bool { sign == .equal ? value > 0.05 : sign == .above && value >= 0.05 }
}

private let none = #"\b(?:no (?:\w+ ){0,3}?(?:differen\w+|effects?|changes?|improvements?|benefits?|reductions?|increases?|decreases?|impact|influence|evidence|association|indication)|(?<!who )(?<!those )(?:did|do|does|was|were|is|are|had) not\b|didn't|wasn't|weren't|not (?:\w+ )?(?:significant\w*|differ\w*|statistically|improve\w*|change\w*|affect\w*|superior|better)|non-?significant\w*|insignificant\w*|failed to|similar\w*|comparable|unchanged|unaffected|neither|without (?:\w+ )?(?:effect|change|difference)\w*|no more|no better|n\.?s\.?(?=[);,]))\b|\bnor\b"#
private let change = #"\b(?:increas\w+|improv\w+|enhanc\w+|rose|rise|higher|greater|longer|more|better|gain\w*|decreas\w+|reduc\w+|lower\w*|fewer|shorte\w+|less|declin\w+|fell|drop\w*|alleviat\w+|reliev\w+|ameliorat\w+|attenuat\w+|worse\w*|effective\w*|superior|differ\w*|prolong\w+|extend\w+|benefi\w+|significant(?:ly)? effect)\b"#
private let between = #"\b(?:compared (?:with|to)|in comparison|versus|vs|than|placebo|controls?|between[- ](?:the )?(?:\w+ )?(?:groups?|arms?|treatments|conditions|trials)|group differences?|the groups|(?:two|three) (?:groups|arms|conditions)|group (?:x|×|by|\*) time|time (?:x|×|by|\*) group|relative to|superior|interaction)\b"#
private let sinceStart = #"\b(?:(?:from|to|than|with|versus|vs|over) (?:the )?baseline|baseline values?|within[- ](?:the )?(?:\w+ )?groups?|pre- ?(?:to|and|vs)|before and after|pre-?(?:treatment|intervention|test)|over time|in (?:both|all)|regardless of|from [\d.]+[^,;()]{0,15} to [\d.]+)\b"#

/// Cuts a sentence after each p-value and at words like "but", so that each
/// part holds one result, then reads the parts that name the outcome.
private func readPieces(of sentence: String, at index: Int, _ words: Words) -> [Piece] {
    let text = plainText(sentence).replacingOccurrences(of: #"(?<=\d)\x{00b7}(?=\d)"#, with: ".", options: .regularExpression)
    let namesTreatment = text.has(words.treatment)
    // "Melatonin improved sleep" in a trial of both isn't about magnesium.
    if !namesTreatment, text.has(words.otherTreatments) { return [] }
    // A guess at a cause, or how the comparison group alone did.
    if text.has(#"^(?:because|since)\b"#) { return [] }
    if !namesTreatment, text.has(#"^(?:in )?(?:the )?(?:controls?|placebo)\b"#) { return [] }
    if text.has(#"\b(?:may|might|could)\b"#), pValues(in: text).isEmpty { return [] }
    // Two p-values listed in order can't be safely matched up.
    let inOrder = text.has(#"p ?[=<>] ?[\d.]+,? ?(?:and|,) ?[=<>]? ?0?\.\d"#) || text.has("respectively") && pValues(in: text).count > 1
    let sentenceCompares = text.has(#"\bbetween[- ](?:the )?(?:\w+ ){0,2}(?:groups?|arms?)\b"#)

    return parts(of: text).compactMap { part in
        guard part.has(words.outcome) else { return nil }
        if part.has(#"\b(?:in|for) (?:the )?(?:placebo|controls?) (?:group|arm)\b"#), !part.has(words.treatment),
           !part.has(#"\b(?:compared|comparison|than|versus|vs|differ\w*|and)\b"#) { return nil }
        let saysNone = part.has(none)
        // It changed in every group, or the groups are said not to differ.
        let everyGroup = text.has(#"\bin both (?:the )?[^.;]{0,120}\bgroups\b|\balso in (?:the )?(?:control|placebo)\b|\b(?:regardless|irrespective) of\b"#)
            && !part.has(#"\b(?:compared|than|versus|vs)\b"#)
        if !saysNone, part.has(#"\btrends?\b"#) || text.has(#"\bno (?:\w+ )?differences? (?:\w+ )?between (?:the )?(?:\w+ )?groups\b"#) { return nil }
        // "compared with placebo" may sit in the next part, but "from
        // baseline" counts only where it is said.
        let comparison: Piece.Comparison = part.replacingOccurrences(of: sinceStart, with: " ", options: .regularExpression).has(between) && !(everyGroup && !saysNone)
            ? .betweenGroups : part.has(sinceStart) || everyGroup && !saysNone ? .sinceTheStart : text.has(between) && !text.has(sinceStart) ? .betweenGroups : .unstated
        let found = pValues(in: part)
        let tied = inOrder || found.count != 1 ? nil : isTied(part, words) ? found.first : nil
        var score = comparison == .betweenGroups ? 4 : comparison == .sinceTheStart ? -4 : 0
        if tied != nil { score += 3 }
        if namesTreatment { score += 2 }
        if text.has(#"\b(?:significant\w*|primary)\b"#) { score += 1 }
        if text.has(#"\b(?:may|might|could|suggests?|appears?|seems?|conclusions?)\b"#) { score -= 2 }
        if text.has(#"\b(?:subgroup|among those|in (?:the )?(?:women|men|patients with|participants with))\b"#) { score -= 2 }
        return Piece(sentenceIndex: index, comparison: comparison, sentenceCompares: sentenceCompares, saysNone: saysNone, saysChange: part.has(change),
                     direction: direction(of: part, words.outcome), pValue: tied, score: score)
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
    cuts += matches(#";|, with no |,? \b(?:but|whereas|while|although|though|however|yet|nor)\b|,? and (?=(?:no|did not|there (?:was|were)|(?:\w+ ){1,5}?(?:was|were|did|increased|decreased|improved|fell|rose)\b))"#, in: text).map(\.range.location)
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

private let pValue = #"(?<![a-z])p(?:s|[- ]?values?)?(?:[- ]?(?:adjusted|adj|corrected|for (?:the )?(?:difference|interaction|trend|heterogeneity)|interaction|between))? ?(?:(?<sign><=|>=|[=<>≤≥≦≧⩽⩾])|(?:of|was|is)) ?(?<value>\d?[.,] ?\d+|[01](?![\d.,]))"#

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

/// Which way the outcome itself went, or nil when the words don't settle it.
private func direction(of part: String, _ outcome: String) -> Piece.Direction? {
    // "A greater reduction" is a reduction, and "two or more symptoms" is a count.
    let text = part
        .replacingOccurrences(of: #"\b(?:greater|larger|more|higher|bigger) (?=(?:\w+ ){0,2}?(?:reduc|decreas|declin|improv|drop))"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"\bor more\b|\b(?:more|less|fewer) than (?=\d|one|two|three)"#, with: "", options: .regularExpression)
    let better = text.has(#"\b(?:improv\w+|better|enhanc\w+|alleviat\w+|reliev\w+|ameliorat\w+|benefi\w+|effective\w*|superior)\b"#)
    let worse = text.has(#"\b(?:worse\w*|impair\w+|deteriorat\w+)\b"#)
    if better || worse { return better && worse ? nil : better ? .better : .worse }

    // Each mention of the outcome takes the nearest word for more or less.
    let more = #"(?:increas\w+|higher|greater|rose|rise|longer|more|gain\w*|prolong\w+|extend\w+)"#
    let less = #"(?:decreas\w+|reduc\w+|lower\w*|fewer|shorte\w+|less|declin\w+|fell|drop\w*|attenuat\w+)"#
    let changes = matches(#"\b(?:(?<more>\#(more))|\#(less))\b"#, in: text)
        .map { (range: $0.range, up: $0.range(withName: "more").location != NSNotFound) }
    // On these, a lower number means more of the outcome, or the reverse.
    let reversed = #"\b(?:insomnia|latency|psqi|pittsburgh|isi|severity index|onset|awaken\w*|wake|waso|errors?|reaction time|disturbances?|loss|relief|time to|threshold|tolerance|sensitivity)\b"#
    let whole = text as NSString
    let directions = matches(outcome, in: text).compactMap { mention -> Bool? in
        func distance(_ range: NSRange) -> Int { max(range.location - mention.range.upperBound, mention.range.location - range.upperBound) }
        guard let nearest = changes.min(by: { distance($0.range) < distance($1.range) }) else { return nil }
        // The mention and the few words after it, as in "sleep onset latency".
        let end = min(whole.length, mention.range.upperBound + 20)
        let phrase = whole.substring(with: NSRange(location: mention.range.location, length: end - mention.range.location))
        let name = phrase.split(whereSeparator: { ",;(".contains($0) }).first.map(String.init) ?? phrase
        let ownWords = name.components(separatedBy: " and ").first ?? name
        return ownWords.has(reversed) ? !nearest.up : nearest.up
    }
    return Set(directions).count == 1 ? directions.first.map { $0 ? .up : .down } : nil
}
