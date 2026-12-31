import Foundation
import SearchModels

// Reading significance out of a claim's own words.
//
// A claim is split into clauses, one per result, so a p-value is only ever
// compared with the wording it belongs to. That is what separates "no change in
// weight, but strength rose (p = 0.01)", which is mixed, from "no significant
// change in weight (p = 0.01)", which contradicts itself. Intervals are not
// used: the null is 0 or 1 depending on a measure the text may not name.
//
// The backend has the same rules in `llm.py`; its answers are the tests here.

/// What a claim's words and p-values say, before any model's opinion.
struct Reading: Equatable, Sendable {
    /// Some result met its bar.
    var significant = false
    /// Some result did not.
    var null = false
    /// One result's wording and p-value disagree.
    var contradicts = false
    /// A clause reports a change and gives no test for it.
    var bareEffect = false
    /// A clause says "did not change" and gives no test for it.
    var softNull = false

    init(significant: Bool = false, null: Bool = false, contradicts: Bool = false,
         bareEffect: Bool = false, softNull: Bool = false) {
        self.significant = significant
        self.null = null
        self.contradicts = contradicts
        self.bareEffect = bareEffect
        self.softNull = softNull
    }

    init(of text: String) {
        for result in results(in: text) {
            significant = significant || result.reading.significant
            null = null || result.reading.null
            contradicts = contradicts || result.reading.contradicts
            bareEffect = bareEffect || result.reading.bareEffect
            softNull = softNull || result.reading.softNull
        }
    }
}

/// The model's tag, corrected where the claim's own text settles it.
func checkedSignificance(_ text: String, _ tag: Significance) -> Significance {
    let read = Reading(of: text)
    // Either label would be a guess. "Mixed" is no refuge: it tells the reader
    // some outcomes were significant.
    if read.contradicts { return .notReported }
    if read.significant && read.null { return .mixed }
    if read.null {
        // With an effect given and no test for it, the model saw one and the
        // text adds a null one.
        if Words.acrossStudies.matches(plain(text)) || read.bareEffect { return tag == .significant ? .mixed : tag }
        return .notSignificant
    }
    if read.significant && tag == .notSignificant { return read.softNull ? .mixed : .significant }
    // Leaving a verified effect unmarked misleads as much as over-marking.
    if read.significant && tag == .notReported { return .significant }
    return tag
}

/// Whether a claim calls a result significant, or not, without its p-value,
/// when the abstract's own p-value for that result says otherwise.
///
/// Only a plain mismatch counts. A p-value on the claim's side, anywhere it
/// could belong to the same result, settles it in the claim's favour.
func sourceDisagrees(with claim: String, abstracts: [String]) -> Bool {
    let claimed = results(in: claim)
    let says = Set(claimed.filter { $0.saysNull != $0.saysSignificant }.map { $0.saysNull ? Verdict.null : .significant })
    // One verdict only: with two there is no telling which a p-value is for.
    guard says.count == 1, let verdict = says.first,
          !claimed.contains(where: { !$0.verdicts.isEmpty || $0.saysNull && $0.saysSignificant }) else { return false }
    // What the claim calls (non-)significant, not what else it mentions.
    let about = claimed.filter { $0.saysNull || $0.saysSignificant }.reduce(into: Set<String>()) { $0.formUnion(topic(of: $1.clause)) }
    let everything = topic(of: claim)
    if about.isEmpty { return false }
    var disagrees = false
    for abstract in abstracts {
        for sentence in Words.sentenceEnd.split(abstract) {
            guard about.isSubset(of: topic(of: sentence)) else { continue }
            let found = results(in: sentence)
            if found.contains(where: { $0.verdicts.contains(verdict) }) { return false }
            var subject: Set<String> = []
            for result in found {
                // "..., but not significantly (p = 0.34)" is about what came before.
                let own = topic(of: result.clause)
                if !own.isEmpty { subject = own }
                if result.verdicts == [verdict == .significant ? .null : .significant],
                   Double(subject.intersection(everything).count) >= max(1, 0.6 * Double(subject.count)),
                   found.count == 1 || !about.isDisjoint(with: subject) {
                    disagrees = true
                }
            }
        }
    }
    return disagrees
}

// MARK: Results

private enum Verdict { case significant, null, unclear }

private struct Finding {
    let clause: String
    /// In words.
    let saysNull: Bool
    let saysSignificant: Bool
    /// By its p-values.
    let verdicts: Set<Verdict>
    let reading: Reading
}

/// A claim is one sentence. Anything far longer keeps the model's label, since
/// reading it is slow and half-reading it could mislabel it.
private let longestRead = 3000

private func results(in text: String) -> [Finding] {
    if text.unicodeScalars.count > longestRead { return [] }
    let whole = plain(text)
    let low = Words.notAVerdict.replacing(in: whole, with: " ")
    let judges = !Words.otherThreshold.matches(whole)
    var negated = false, before: Verdict?
    return clauses(low).map { clause, carriesOn in
        let letters = clause as NSString
        var saysNull = Words.null.matches(clause)
        let saysSignificant = Words.significant.matches(Words.null.replacing(in: clause, with: " "))
        // "did not significantly alter A (p = 0.4) or B (p = 0.6)": the "not"
        // covers B too.
        if carriesOn, negated, lean(clause) == nil, Words.pValue.matches(clause) { saysNull = true }
        negated = saysNull && !saysSignificant

        var verdicts: Set<Verdict> = [], seenTo = 0
        for match in judges ? Words.pValue.all(in: letters) : [] {
            if Words.sideBefore.all(in: letters, from: seenTo, to: match.range.location).isEmpty {
                verdicts.insert(verdict(of: match, in: letters))
            }
            seenTo = match.range.upperBound
        }
        let isSoft = Words.softNull.matches(clause)
        if Words.butNot.match(in: letters) != nil, before == .significant, verdicts.isEmpty { saysNull = true }

        var reading = Reading()
        if saysNull || Words.flatNull.matches(clause), !saysSignificant, verdicts.contains(.significant) { reading.contradicts = true }
        if saysSignificant, !saysNull, !isSoft, verdicts.contains(.null) { reading.contradicts = true }
        before = saysSignificant || verdicts.contains(.significant) ? .significant : nil
        // "did not rise as much (p = 0.01)" has a direction we can't read.
        reading.significant = saysSignificant || verdicts.contains(.significant) && (saysNull || !isSoft)
        reading.null = saysNull || verdicts.contains(.null)
        if !saysNull, !saysSignificant, verdicts.isEmpty {
            reading.softNull = isSoft
            reading.bareEffect = !isSoft && Words.anyChange.matches(clause) && Words.setting.match(in: letters) == nil
        }
        return Finding(clause: clause, saysNull: saysNull, saysSignificant: saysSignificant, verdicts: verdicts, reading: reading)
    }
}

/// Which side of 0.05 a reported p-value falls.
private func verdict(of match: NSTextCheckingResult, in text: NSString) -> Verdict {
    func group(_ name: String) -> String? {
        let range = match.range(withName: name)
        return range.location == NSNotFound || range.length == 0 ? nil : text.substring(with: range)
    }
    let sign = group("op")
    guard group("more") == nil, group("side") == nil, group("after") == nil, sign != nil || group("value") != nil,
          let number = group("num").flatMap(Double.init) else { return .unclear }
    let value = number * pow(10, -Double((group("exp") ?? group("e")).flatMap(Int.init) ?? 0))
    if value > 1 { return .unclear }
    switch sign ?? "=" {
    case "<", "\u{2264}", "below", "under", "less than", "lower than": return value <= 0.05 ? .significant : .unclear
    // Exactly 0.05 is usually rounded, so it could be either.
    case "=": return value == 0.05 ? .unclear : value < 0.05 ? .significant : .null
    default: return value >= 0.05 ? .null : .unclear
    }
}

private func lean(_ piece: String) -> Verdict? {
    if Words.null.matches(piece) || Words.softNull.matches(piece) { return .null }
    return Words.change.matches(piece) || Words.significant.matches(piece) ? .significant : nil
}

/// Each clause with one result, and whether it carries on from the one before.
private func clauses(_ text: String) -> [(String, Bool)] {
    // Punctuation inside brackets separates statistics, not clauses.
    let text = Words.brackets.replacing(in: text) { match, whole in
        whole.substring(with: match.range).replacingOccurrences(of: ";", with: " , ").replacingOccurrences(of: ". ", with: " ")
    }
    var found: [(String, Bool)] = []
    for part in Words.clauseStart.split(text).map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !part.isEmpty {
        // "..., although p = 0.001" is still about the previous result.
        if let last = found.last, Words.pValue.matches(part), Words.statisticFiller.replacing(in: part, with: "").isEmpty {
            found[found.count - 1] = ("\(last.0) \(part)", last.1)
            continue
        }
        var part = part as NSString, carriesOn = false
        while part.length > 0 {
            let end = endOfResult(in: part)
            // Break inside the clause only where it turns from no effect to an
            // effect or back, so plain lists of outcomes stay together.
            let head = part.substring(to: end) as NSString
            let level = Words.roundBrackets.replacing(in: head as String) { match, _ in
                "(" + String(repeating: "~", count: match.range.length - 2) + ")"
            }
            var start = 0, previous = 0, last: Verdict?
            for cut in Words.innerBreak.all(in: level as NSString).map(\.range.upperBound) + [head.length] {
                let leaning = lean(head.substring(with: NSRange(location: previous, length: cut - previous)))
                if let leaning, let last, leaning != last {
                    found.append((head.substring(with: NSRange(location: start, length: previous - start)), carriesOn))
                    (start, carriesOn) = (previous, false)
                }
                (last, previous) = (leaning ?? last, cut)
            }
            found.append((head.substring(from: start), carriesOn))
            part = part.substring(from: end).trimmingCharacters(in: CharacterSet(charactersIn: " ,")) as NSString
            carriesOn = true
        }
    }
    return found
}

/// Where the first p-value's result is over: past its bracket, and past "which
/// was not significant".
private func endOfResult(in part: NSString) -> Int {
    guard let match = Words.pValue.all(in: part).first else { return part.length }
    var end = match.range.upperBound
    let before = part.substring(to: end)
    if before.count(where: { $0 == "(" }) > before.count(where: { $0 == ")" }),
       let close = Words.closing.match(in: part, at: end) {
        end = close.range.upperBound
    }
    return Words.sameResult.match(in: part, at: end) != nil ? part.length : end
}

/// What a result is about: its words, less its statistics and verdict.
private func topic(of text: String) -> Set<String> {
    let bare = Words.brackets.replacing(in: plain(text), with: " ") as NSString
    return Set(Words.word.all(in: bare).map { bare.substring(with: $0.range) }.filter { !Words.notTopic.contains($0) }
        .map { $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : $0 })
}

/// Lower case with one spelling of each space, dash, sign and decimal point.
func plain(_ text: String) -> String {
    // Before the compatibility forms, which would hide the difference from a hyphen.
    var text = Words.dashBetween.replacing(in: unescapedHTML(text), with: "; ")
    text = String(String.UnicodeScalarView(text.precomposedStringWithCompatibilityMapping.unicodeScalars.map {
        "\u{2010}\u{2011}\u{2012}\u{2013}\u{2212}\u{FE63}".unicodeScalars.contains($0) ? "-" : $0
    })).lowercased()
    text = Words.invisible.replacing(in: text, with: "").replacingOccurrences(of: "\u{2019}", with: "'")
    text = Words.atMost.replacing(in: text, with: "\u{2264}")
    text = Words.atLeast.replacing(in: text, with: "\u{2265}")
    text = Words.raisedPoint.replacing(in: text, with: ".")  // The Lancet prints 0·05
    text = Words.decimalComma.replacing(in: text, with: "0.")
    return text.collapsingSpaces
}

// MARK: Patterns

private enum Words {
    private static func pattern(_ text: String) -> TextPattern { TextPattern(text, ignoringCase: false) }

    static let dashBetween = pattern(#"\s*\x{2014}\s*|\s\x{2013}\s(?!\d)"#)
    static let invisible = pattern(#"[\x{200b}\x{2060}\x{feff}\x{00ad}*_]"#)
    static let atMost = pattern(#"<=|[\x{2266}\x{2a7d}]"#)
    static let atLeast = pattern(#">=|[\x{2267}\x{2a7e}]"#)
    static let raisedPoint = pattern(#"\x{00b7}(?=\d)"#)
    static let decimalComma = pattern(#"\b0,(?=\d)"#)

    /// Tests of something other than the finding.
    private static let sideTest = #"(?:interaction|hetero\w*|inconsistency|non-?linear\w*|non-?inferior\w*|"#
        + #"equivalence|egger\w*|begg\w*|cochran\w*|publication bias|funnel|baseline|normality|effect modification)"#
    static let sideBefore = pattern(#"\b\#(sideTest)\b|\bi\s?\^?2\b|\bq\s*="#)
    static let pValue = pattern(
        #"(?<![a-z0-9])p(?:'?s\b)?(?<value>[\s-]*values?\b)?"#
            + #"(?<side>[\s-]*(?:for\s+)?(?:the\s+)?\#(sideTest))?(?:[\s-]*(?:for\s+)?trend)?"#
            + #"\s*(?:(?:of|was|were|is|are|at|:)\s*)?"#
            + #"(?<op>[<>=\x{2264}\x{2265}]|(?:less|lower|greater|higher|more) than|below|above|under|over)?"#
            + #"\s*(?<num>\d*\.\d+|\d+)(?:\s*[x\x{00d7}]\s*10\s*\^?\s*-\s*(?<exp>\d{1,3})|e-(?<e>\d{1,3}))?"#
            // Lists and ranges: which result each number belongs to is a guess.
            + #"(?<more>\s*(?:,|,?\s*and|or|to|-)\s*0?\.\d+)?"#
            + #"(?<after>\s*for\s+(?:the\s+)?\#(sideTest))?"#)

    /// 0.05 is not the bar here, or the number quoted is the bar itself.
    static let otherThreshold = pattern(
        #"bonferroni|multiple (?:comparison|testing)|\balpha\b|\x{03b1}|threshold|"#
            + #"significance level|level of significance|\bset at\b|(?:considered|defined as) "#
            + #"(?:statistically )?significant|genome-wide|one-(?:sided|tailed)"#)

    /// "Significant" used without saying a result met its bar. Removed before reading.
    static let notAVerdict = pattern(
        #"\b(?:not |non-?)?clinically (?:significant(?:ly)?|(?:and|or) statistically significant)|"#
            + #"\b(?:borderline|marginally|nearly|almost|approach\w*|toward|towards|near|whether|if|"#
            + #"few|little|limited|inconsistent|insufficient|unlikely to|hardly|rarely|"#
            + #"may|might|could|can|would)\b(?: [\w-]+){0,2} significan(?:tly|t|ce)\b|"#
            + #"\b(?:no |not |without )?(?:any )?(?:statistically )?significant (?=(?:[\w-]+ ){0,2}\#(sideTest))|"#
            + #"\bno (?:significant )?differences? (?=(?:[\w-]+ ){0,3}at baseline)|\bno effect modification"#)
    static let null = pattern(
        #"(?:\b(?:no|not|without|neither|nor|fail(?:ed|s)? to|lack of|absence of|lacked)|n't)\b"#
            + #"(?: (?!(?:and|but|only|just)\b)[\w-]+){0,6}? significan(?:tly|t|ce)\b|"#
            + #"\bnon-?\s?significan(?:tly|t|ce)\b|\binsignificant\b|\bn\.s\.|\bns\)|"#
            + #"\bfell short of (?:statistical )?significance|"#
            + #"\bno (?:[\w-]+ )?(?:differences?|effects?)\b|\bnot associated\b|\bfail(?:ed|s) to\b"#)
    static let significant = pattern(
        #"\bstatistically significant|\bsignificantly\b|"#
            + #"\b(?:reach|attain|achiev|met)\w* (?:statistical )?significance|"#
            + #"\bsignificant(?: [\w-]+){0,4}? (?:increas|decreas|reduc|differen|improv|chang|effect|gain|"#
            + #"associat|correlat|benefit|delay|rise|drop|declin|loss|elevat)|"#
            + #"\b(?:was|were) significant\b"#)
    /// Too loose to contradict a p-value: "did not rise as much as placebo
    /// (p = 0.01)" is an effect.
    static let softNull = pattern(#"\bnot\b|n't\b|\bno\b|\bunchanged\b|\bsimilar\b|\bwithout\b|\bneither\b"#)
    /// Flat enough to contradict one, but not proof on its own that a test was run.
    static let flatNull = pattern(
        #"(?:\b(?:did|does|do) not|\b(?:did|does|do)n't) (?:alter|change|affect|influence|differ)\b"#
            + #"(?!.*\b(?:as (?:much|well|strongly)|same|unlike)\b)"#)
    /// "significant in women but not in men"
    static let butNot = pattern(#"but not (?:in|on|for|with|at|after|among|when|during|by)\b"#)
    private static let changeVerbs =
        #"(?:increase[ds]|raise[ds]|rose|rises|reduce[ds]|decrease[ds]|lower(?:ed|s)|improve[ds]|"#
            + #"enhance[ds]|fell|gained|lost|shortened|delayed|prolonged|elevate[ds]|"#
            + #"(?:was|were) (?:higher|lower|greater|better|worse))"#
    static let change = pattern(#"\b\#(changeVerbs)\b"#)
    /// Looser, for spotting a clause that reports an effect without testing it.
    static let anyChange = pattern(
        #"\b(?:\#(changeVerbs)|rises?|increas\w+|decreas\w+|reduc\w+|falls?|drops?|gains?|"#
            + #"improvements?|declin\w+|higher|lower|greater|better|worse|longer|shorter)\b"#)
    static let setting = pattern(#"(?:after|in|among|when|for|following|compared|during|at|by|despite)\b"#)
    /// "Some trials found no effect" is a count of trials, not one result.
    static let acrossStudies = pattern(
        #"\b(?:inconsistent|conflicting|varie[ds]|vary|mixed|(?:some|several|most|many|few|one|two|"#
            + #"three|four|five|six|\d+)(?: of [\w-]+)?(?: [\w-]+)? (?:trials|studies|reviews|rcts)"#
            + #" (?:found|showed|reported|had|observed))\b"#)

    private static let contrast = "(?:but|while|whilst|whereas|although|though|however|yet|despite|except|without)"
    static let clauseStart = pattern(
        #"(?<=[.!?]) (?=\D)|;(?!\s*(?:p\b|ci\b|\d|s?md\b|wmd\b|[ohr]r\s*[=\d]))|"#
            + #"\s(?=\#(contrast)\b)|\s(?=with (?:no|an? significant|significant)\b)"#)
    static let innerBreak = pattern(#",\s*|\s(?=and (?:[\w-]+ )?(?:no|did not|not|significantly|\#(changeVerbs))\b)"#)
    /// Text after a p-value that still describes the same result.
    static let sameResult = pattern(
        #"[\s,)\]]*(?:(?:which|that|this|a (?:difference|change|result) that) )?"#
            + #"(?:(?:was|were|is|did|does) )(?:not|n't|statistically|significant|non)"#)
    static let statisticFiller = pattern(
        #"\b(?:\#(contrast)|with|at|an?|the|its|and|reported?|gives?|giving|had|has|of|is|"#
            + #"was|p|values?|ci|s?md|wmd|smd|95)\b|[^a-z]"#)
    static let closing = pattern(#"[^()\[\]]*[)\]]"#)
    static let brackets = pattern(#"\([^()]*\)|\[[^\[\]]*\]"#)
    static let roundBrackets = pattern(#"\([^()]*\)"#)

    static let sentenceEnd = pattern(#"(?<=[.!?;])\s+(?=[^\W\d_a-z])"#)
    static let word = pattern("[a-z][a-z-]{2,}")
    /// Words that don't say which result a sentence is about.
    static let notTopic = Set("""
        the and for with that this from was were are has have had did does not than its their
        after among between into over but nor also both all any other found showed shown reported
        study studies trial trials review meta analysis systematic participants patients people adults
        subjects group groups placebo control controls compared comparison versus supplementation
        supplement supplements supplementing intake treatment level levels value values concentration
        concentrations effect effects affect alter altered change changed changes changing difference
        differences increase increased increases decrease decreased decreases reduce reduced reduction
        reductions improve improved improvement improvements raise raised lower lowered higher
        significant significantly statistically nonsignificant non significance mean standardized
        however overall results result there which who may no
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}
