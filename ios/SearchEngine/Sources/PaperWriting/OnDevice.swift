import Foundation
import SearchModels

// Prompts and checks for the small model built into the phone.
//
// It reads and writes slowly and holds little, so each request asks for one
// thing, in few words. It also makes up statistics when a paper gives none,
// so nothing it writes is shown until every sentence has been checked against
// the paper.

/// A request for plain prose.
public struct ShortPrompt: Equatable, Sendable {
    public let instructions: String
    public let user: String
}

/// What the paper found. Nil when there is no abstract to read. A second try
/// leaves out figures, where most mistakes are.
public func shortVerdictPrompt(for paper: PaperRecord, isSecondTry: Bool = false) -> ShortPrompt? {
    source(of: paper).map { ShortPrompt(instructions: verdictRules + (isSecondTry ? secondTry : ""), user: $0) }
}

/// How the study was run. Nil for a review: asked how one was done, the model
/// invents people and doses.
public func shortDesignPrompt(for paper: PaperRecord) -> ShortPrompt? {
    switch paper.studyType {
    case .metaAnalysis, .systematicReview, .narrativeReview: return source(of: paper).map { ShortPrompt(instructions: reviewRules, user: $0) }
    default: return source(of: paper).map { ShortPrompt(instructions: designRules, user: $0) }
    }
}

private func source(of paper: PaperRecord) -> String? {
    guard paper.abstract?.contains(where: { !$0.isWhitespace }) == true else { return nil }
    return "Title: \(paper.title)\nAbstract: \(trimmedAbstract(paper.abstract))"
}

private let verdictRules = """
    Say what this paper found, for a curious person who isn't a researcher. Write one short, plain sentence giving the main \
    result against the comparison group. No headings, labels or lists.
    Use only what the abstract says, and claim no more than it does. If the main result was not significant, or was only a trend, say so.
    Give a p-value only if the abstract prints it for that result.
    If the paper reports no result of its own, say what it covers.
    """

private let secondTry = "\nDo not write any numbers. Do not mention significance unless the abstract does."

private let designRules = """
    Say how this study was run, for a curious person who isn't a researcher. Write two short, plain sentences. \
    No headings, labels or lists.
    First say who took part and how many. Then say what they were given, how much, for how long, and what it was compared with.
    Leave out anything the abstract doesn't say. Do not give results.
    """

private let reviewRules = """
    This paper gathers other studies. In one short, plain sentence, say how many studies it gathered and what kind they were. \
    If the abstract gives no number, don't give one. No headings, labels or lists. Do not give results.
    """

// MARK: Checking

/// The model's verdict if all of it stands up, else nil. One bad sentence sinks
/// the rest: "Breakfast was better. This was significant (p = 0.06)."
/// `firstTry` is what was turned down before this. If it gave a p-value that
/// isn't significant, leaving that out doesn't make the result one.
public func checkedShortVerdict(_ text: String, paper: PaperRecord, firstTry: String? = nil) -> String? {
    let all = sentences(in: text)
    guard !all.isEmpty, all.allSatisfy({ isSupported($0, by: paper) && !callsNullAnEffect($0) }) else { return nil }
    if let firstTry, sentences(in: firstTry).contains(where: callsNullAnEffect), !all.contains(where: saysNoEffect) { return nil }
    return all.prefix(2).joined(separator: " ")
}

/// The sentences about the method that stand up. Each says its own thing, so
/// losing one doesn't change the others.
public func checkedShortDesign(_ text: String, paper: PaperRecord) -> String {
    sentences(in: text).filter { isSupported($0, by: paper) }.prefix(3).joined(separator: " ")
}

/// Whole sentences, without the labels and lists small models like to add, and
/// without repeats, which they can get stuck on.
func sentences(in text: String) -> [String] {
    let text = text.split(whereSeparator: \.isNewline)
        .map { label.replacing(in: markup.replacing(in: String($0), with: ""), with: "") }.joined(separator: " ")
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    let whole = text as NSString
    var found: [String] = [], start = 0
    for end in sentenceEnd.all(in: whole).map({ $0.range.upperBound }) + [whole.length] {
        let sentence = whole.substring(with: NSRange(location: start, length: end - start)).trimmingCharacters(in: .whitespacesAndNewlines)
        start = end
        // Cut off by the length limit.
        guard let last = sentence.last, ".!?)\"\u{201D}".contains(last) else { continue }
        let capital = sentence.prefix(1).uppercased() + sentence.dropFirst()
        if !found.contains(capital) { found.append(capital) }
    }
    return found
}

private let markup = TextPattern(#"\*\*|__|^\s*(?:[-*\#u{2022}]|\d+\.)\s+|^#+\s+"#)
/// "The main result: ", "Here's what the study found:"
private let label = TextPattern(#"^\s*(?:[Tt]he )?(?:main (?:result|finding)|[Hh]ere(?:'|\#u{2019})s what|[Ww]hat (?:the|this))[^.:]{0,40}:\s*"#)

/// "Greater growth (p = 0.06)", or a trend given as a result.
private func callsNullAnEffect(_ sentence: String) -> Bool {
    let text = sentence as NSString
    let isNull = pValue.all(in: text).map { Double(text.substring(with: $0.range(at: 1))) ?? 0 }
    return (trend.matches(sentence) || !isNull.isEmpty && isNull.allSatisfy { $0 > 0.05 }) && !saysNoEffect(sentence)
}
private func saysNoEffect(_ sentence: String) -> Bool { notSignificant.matches(sentence) || noDifference.matches(sentence) }
private let pValue = TextPattern(#"\bp(?:[- ]?values?)?\s*(?:=|of|was|is|:|,)?\s*(0?\.\d+)"#)
private let trend = TextPattern(#"\btrend(?:ed|s|ing)?\b"#)
private let notSignificant = TextPattern(#"\b(?:not|no|non|n't|wasn't|without)\b[^.]{0,30}significan"#)

private let sentenceEnd = TextPattern(#"(?<!\bvs)(?<!\bal)(?<!\bi\.e)(?<!\be\.g)[.!?][)"\#u{201D}]?\s+(?=[A-Z0-9])"#, ignoringCase: false)

/// Whether the paper bears a sentence out, as far as that can be told without
/// understanding it. This catches made-up figures, studies counted as people,
/// and tests that were never reported. It can't catch every mistake.
public func isSupported(_ sentence: String, by paper: PaperRecord) -> Bool {
    let source = plainNumbers(paper.title + " . " + (paper.abstract ?? ""))
    let sentence = plainNumbers(sentence)
    guard figures(in: sentence).isSubset(of: figures(in: source).union(smallNumbers(in: source))) else { return false }
    if notSignificant.matches(sentence) {
        guard reportsNoDifference(paper, about: sentence) else { return false }
    } else if testWord.matches(sentence), !anyTest.matches(source) {
        return false
    }
    // "3 x 10^10" isn't 3 billion.
    if let size = largeNumber.all(in: sentence as NSString).first,
       !source.contains((sentence as NSString).substring(with: size.range)) { return false }

    let people = Set(countedPeople.all(in: sentence as NSString).map { (sentence as NSString).substring(with: $0.range(at: 1)) })
    for count in people {
        let number = #"(?<![\d.])"# + NSRegularExpression.escapedPattern(for: count) + #"(?![\d.]*\d)"#
        if TextPattern(number + #"\s+(?:[\w-]+\s+){0,3}"# + studyNoun).matches(source),
           !TextPattern(number + #"\s+(?:[\w-]+\s+){0,3}"# + personNoun).matches(source) { return false }
    }
    return !Reading(of: sentence).contradicts && !sourceDisagrees(with: sentence, abstracts: [paper.abstract ?? ""])
}

/// Whether some sentence of the abstract finds no difference in what the claim
/// is about. Told to look out for null results, the model invents them.
private func reportsNoDifference(_ paper: PaperRecord, about claim: String) -> Bool {
    let about = stems(claim)
    return sentences(in: (paper.abstract ?? "") + ".").contains { sentence in
        (Reading(of: sentence).null || noDifference.matches(sentence)) && !stems(sentence).isDisjoint(with: about)
    }
}

private let noDifference = TextPattern(#"\b(?:no|not|nor|neither|without|didn't)\b[^.;]{0,60}\b(?:differ\w*|chang\w*|effects?|affect\w*|alter\w*|improv\w*|impair\w*|support\w*|benefi\w*|modify)"#)
private let word = TextPattern(#"[\p{L}]{4,}"#)
/// Words that say how things compared, not what was compared.
private let comparing: Set<String> = Set("""
    significant significance statistical statistically difference different differences differ differed between among group groups compared comparison \
    control placebo with than that this there were from when also have effect effects affect affected study studies paper review results found showed \
    did didn does more less change changed improve improved improvement supplement supplementation supplementing treatment participants people adults \
    after weeks months conditions condition baseline within both other
    """.split(whereSeparator: \.isWhitespace).map(String.init))
private func stems(_ text: String) -> Set<String> {
    let text = text.lowercased() as NSString
    return Set(word.all(in: text).map { text.substring(with: $0.range) }.filter { !comparing.contains($0) }.map { String($0.prefix(5)) })
}

private let largeNumber = TextPattern(#"\b(?:million|billion|trillion)\b"#)
private let personNoun = #"(?:participants?|people|adults?|men|women|males?|females?|patients?|individuals?|subjects?|athletes?|children|adolescents?|volunteers?)\b"#
private let studyNoun = #"(?:stud(?:y|ies)|trials?|rcts?|articles?|papers?|meta-analys[ei]s|reviews?)\b"#
private let countedPeople = TextPattern(#"(?<![\d.])(\d+)\s+(?:[\w-]+\s+){0,3}"# + personNoun)
private let testWord = TextPattern(#"\bsignifican(?:t|tly|ce)\b"#)
private let anyTest = TextPattern(#"significan|\bp(?:-?\s?values?)?\s*[=<>≤≥]|\bci\b|confidence interval|statistical"#)
private let figure = TextPattern(#"\d+(?:\.\d+)?|(?<!\d)\.\d+"#)

/// Every figure, written one way: ".040" and "0.04" are the same.
private func figures(in text: String) -> Set<String> {
    Set(figure.all(in: text as NSString).map { match in
        var value = (text as NSString).substring(with: match.range)
        if value.contains(".") {
            while value.hasSuffix("0") { value.removeLast() }
            if value.hasSuffix(".") { value.removeLast() }
        }
        while value.count > 1, value.hasPrefix("0") { value.removeFirst() }
        return value
    })
}

private let units = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9]
private let teens = ["ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
                     "seventeen": 17, "eighteen": 18, "nineteen": 19]
private let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]
private let spelled = TextPattern(#"\b(twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[- ](one|two|three|four|five|six|seven|eight|nine))?\b|\b("#
    + teens.keys.sorted().joined(separator: "|") + #")\b"#)
private let smallNumber = TextPattern(#"\b(one|two|three|four|five|six|seven|eight|nine)\b"#)

/// "eight weeks", which may be restated as "8 weeks".
private func smallNumbers(in text: String) -> Set<String> {
    Set(smallNumber.all(in: text as NSString).compactMap { units[(text as NSString).substring(with: $0.range)].map(String.init) })
}

/// Lower case, with numbers as digits. Small ones stay in words: a writer may
/// count "two groups" that the paper only lists.
private func plainNumbers(_ text: String) -> String {
    let text = text.lowercased()
        .replacingOccurrences(of: #"[\#u{2212}\#u{2010}-\#u{2014}]"#, with: "-", options: .regularExpression)
        .replacingOccurrences(of: "\u{B7}", with: ".")
        .replacingOccurrences(of: #"[\#u{A0}\#u{202F}\#u{2009}]"#, with: " ", options: .regularExpression)
        .replacingOccurrences(of: #"(?<=\d),(?=\d{3}\b)"#, with: "", options: .regularExpression)
    let tensDone = spelled.replacing(in: text) { match, whole in
        func group(_ i: Int) -> String? { match.range(at: i).location == NSNotFound ? nil : whole.substring(with: match.range(at: i)) }
        if let teen = group(3) { return String(teens[teen] ?? 0) }
        return String((group(1).flatMap { tens[$0] } ?? 0) + (group(2).flatMap { units[$0] } ?? 0))
    }
    return hundreds.replacing(in: tensDone) { match, whole in
        let rest = match.range(at: 2).location == NSNotFound ? 0 : Int(whole.substring(with: match.range(at: 2))) ?? 0
        return String((units[whole.substring(with: match.range(at: 1))] ?? 0) * 100 + rest)
    }
}

private let hundreds = TextPattern(#"\b(one|two|three|four|five|six|seven|eight|nine) hundred(?:(?: and)? (\d{1,2}))?\b"#)
