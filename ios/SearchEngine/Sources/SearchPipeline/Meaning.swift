import Foundation
import SearchModels

/// One thing a question is about, and how to tell whether a paper is too.
struct Topic: Sendable {
    enum Kind { case subject, people, detail }

    /// As asked.
    let words: String
    let names: [String]
    let headings: Set<String>
    let kind: Kind
    private let concept: Concept
    private let lookalike: TextPattern

    init(_ words: String, names: [String], headings: [String], kind: Kind, question: String = "") {
        self.words = words
        self.names = names
        self.headings = Set(headings)
        self.kind = kind
        concept = Concept(names: names)
        // "Creatine kinase" is an enzyme, not creatine.
        let enzymes = ["kinase", "phosphokinase", "synthase", "transferase", "dehydrogenase", "transporter"]
            .filter { !question.contains($0) }.joined(separator: "|")
        let any = names.map { NSRegularExpression.escapedPattern(for: $0.folded) }.joined(separator: "|")
        lookalike = TextPattern(enzymes.isEmpty ? "(?!)" : #"\b(?:\#(any))[\s-]+(?:\#(enzymes))\b"#, ignoringCase: false)
    }

    /// Details may be missing, but not what was asked about or for whom.
    var weight: Double { kind == .detail ? 0.5 : 1 }

    func isMentioned(in foldedText: String) -> Bool {
        concept.isMentioned(in: lookalike.replacing(in: foldedText, with: " "))
    }
}

/// How much a paper has to say about a topic.
enum Say {
    static let mainTopic = 1.0
    /// Not the main topic, but the paper reports something about it.
    static let finding = 0.65
    static let studied = 0.45
    /// PubMed files a study under everyone who took part, so an 18-year-old in
    /// it makes it one on adolescents.
    static let tookPart = 0.35
    static let mentioned = 0.2
}

/// The question as things to look for, from what PubMed takes its words to
/// mean and from the names the lexicon or a model gave.
func topics(of question: String, words: [String], meanings: [WordMeaning], concepts: [[String]]) -> [Topic] {
    let question = question.folded
    var topics: [Topic] = [], covered = Set<String>()
    var groups = concepts.map { $0.map(\.folded) }
    // "Protein powder" is one thing, whatever PubMed makes of its two words.
    for (typed, names) in lexiconPhrases where " \(words.joined(separator: " ")) ".contains(" \(typed) ") {
        guard !typed.split(separator: " ").contains(where: { covered.contains(String($0)) }) else { continue }
        covered.formUnion(typed.split(separator: " ").map(String.init))
        groups.removeAll { $0.contains(names[0]) }
        topics.append(Topic(typed, names: ([typed] + names).withoutRepeats, headings: names, kind: .subject, question: question))
    }
    for meaning in meanings {
        let parts = meaning.words.split(separator: " ").map(String.init)
        if parts.allSatisfy(covered.contains) { continue }
        covered.formUnion(parts)
        var names = meaning.names
        // The other names for the same thing come along: "heart", "cardiac".
        groups.removeAll { group in
            if group.contains(where: names.contains) {
                names += group
                return true
            }
            // Half of "red meat" is no name for it.
            return group.count == 1 && parts.contains(group[0])
        }
        names += everydayNames.filter { $0.value == meaning.words }.map(\.key) + (families[meaning.words] ?? [])
        // "Children aged 5" aren't the aged.
        if names.count > 1 { names.removeAll { $0 == "aged" } }
        let isPeople = meaning.headings.contains(where: peopleHeadings.contains)
        topics.append(Topic(meaning.words, names: names.withoutRepeats, headings: meaning.headings,
                            kind: meaning.headings.isEmpty ? .detail : isPeople ? .people : .subject, question: question))
    }
    // Words PubMed has never filed anything under, often slang for a drug.
    for word in words where !covered.contains(word) && word.count > 1 {
        var names = [word]
        groups.removeAll { group in
            guard group.contains(word) else { return false }
            names += group
            return true
        }
        topics.append(Topic(word, names: names.withoutRepeats, headings: [], kind: .subject, question: question))
    }
    // What a model understood that the words alone didn't say.
    topics += groups.filter { $0.count > 1 && !$0.contains(where: { covered.contains($0) || generic.contains($0) }) }
        .map { Topic($0[0], names: $0, headings: [], kind: .detail, question: question) }
    return topics
}

/// Joins neighbouring words that papers use as one: "red meat" is neither red
/// nor any meat. Nil when there are none.
func joined(_ topics: [Topic], words: [String], in papers: [PaperRecord]) -> [Topic]? {
    let texts = papers.map(\.foldedText)
    for (first, second) in zip(words, words.dropFirst()) {
        guard let one = topics.firstIndex(where: { $0.words == first }),
              let two = topics.firstIndex(where: { $0.words == second }), one != two,
              topics[one].kind != .people, topics[two].kind != .people else { continue }
        let phrase = Concept(names: ["\(first) \(second)"])
        let both = texts.filter { topics[one].isMentioned(in: $0) && topics[two].isMentioned(in: $0) }
        let together = both.count(where: phrase.isMentioned)
        guard together >= 3, Double(together) >= 0.6 * Double(both.count) else { continue }
        var rest = topics
        rest[one] = Topic(phrase.names[0], names: phrase.names, headings: phrase.names, kind: .subject)
        rest.remove(at: two)
        return rest
    }
    return nil
}

/// A paper split up once, since every topic is looked for in it.
struct PaperReading: Sendable {
    private let title: String
    private let sentences: [(text: String, hasFinding: Bool)]
    private let tags: Set<String>
    private let mainTags: Set<String>

    init(_ paper: PaperRecord) {
        title = paper.title.folded
        tags = Set(paper.subjects.map(\.serverLowercased))
        mainTags = Set(paper.mainSubjects.map(\.serverLowercased))
        let parts = (paper.abstract ?? "").folded.replacingOccurrences(
            of: #"(?<=[.?!;])\s+"#, with: "\n", options: .regularExpression).split(separator: "\n").map(String.init)
        // An abstract ends on its conclusion.
        sentences = parts.enumerated().map { ($1, $0 > 0 && $0 >= parts.count - 2 || finding.matches($1) && !aside.matches($1)) }
    }

    func says(about topic: Topic) -> Double {
        if topic.isMentioned(in: title) || !mainTags.isDisjoint(with: topic.headings) { return Say.mainTopic }
        let mentions = sentences.filter { topic.isMentioned(in: $0.text) }
        if mentions.contains(where: \.hasFinding) { return Say.finding }
        let isTagged = !tags.isDisjoint(with: topic.headings)
        if mentions.count > 2 || isTagged && (topic.kind != .people || !mentions.isEmpty) { return Say.studied }
        return isTagged ? Say.tookPart : mentions.isEmpty ? 0 : Say.mentioned
    }
}

/// How far a paper is about the question.
struct Relevance: Sendable {
    /// 0 to 1.
    let share: Double
    /// About every subject, not just mentioning one in passing.
    let isAbout: Bool
    /// About what was asked, though perhaps not for the people asked about.
    let isNear: Bool

    init(of paper: PaperReading, to topics: [Topic]) {
        let says = topics.map { (topic: $0, amount: paper.says(about: $0)) }
        let weight = topics.reduce(0) { $0 + $1.weight }
        share = weight == 0 ? 0 : says.reduce(0) { $0 + $1.amount * $1.topic.weight } / weight
        let needed = says.filter { $0.topic.kind != .detail }.map(\.amount)
        let subjects = says.filter { $0.topic.kind == .subject }.map(\.amount)
        // At least one has to be the main topic.
        isAbout = share >= 0.6 && needed.allSatisfy { $0 >= Say.studied } && says.contains { $0.amount == Say.mainTopic }
        isNear = share >= 0.45 && subjects.allSatisfy { $0 >= Say.studied } && needed.allSatisfy { $0 > 0 }
    }
}

// MARK: Asking the databases

/// The question without words that only say how it was asked, in the
/// databases' own wording where everyday words have none there.
func topicWords(in question: String) -> [String] {
    let letters = question.folded.replacingOccurrences(of: #"[^a-z0-9'\-]+"#, with: " ", options: .regularExpression)
    var text = " \(letters.replacingOccurrences(of: "'s ", with: " ")) "
    for (typed, name) in everydayNames.sorted(by: { ($1.key.count, $0.key) < ($0.key.count, $1.key) }) {
        text = text.replacingOccurrences(of: " \(typed) ", with: " \(name) ")
    }
    let words = text.split(separator: " ").map { $0.trimmingCharacters(in: ["-", "'"]) }.filter { !$0.isEmpty }
    return words.enumerated().filter { index, word in
        // The "a" of "vitamin a".
        index > 0 && words[index - 1] == "vitamin" && word.count == 1 || word.count > 1 && !generic.contains(word)
    }.map(\.element)
}

/// The same words with one left out each time, for when all of them together
/// find very little. What comes back is still judged on every word.
func looserQueries(_ words: [String]) -> [String] {
    guard (3...6).contains(words.count) else { return [] }
    return words.indices.map { left in words.indices.filter { $0 != left }.map { words[$0] }.joined(separator: " ") }
}

/// PubMed searches, narrowest first: papers with every topic in the title,
/// then ones mainly about the subject that also cover the rest.
func focusedQueries(_ topics: [Topic]) -> [String] {
    func any(_ topic: Topic, _ fields: [String]) -> String {
        let terms = topic.names.prefix(10).map { "\"\($0)\"" }
        return "(" + fields.flatMap { field in
            (field == "majr" ? topic.headings.sorted().prefix(3).map { "\"\($0)\"" } : terms).map { "\($0)[\(field)]" }
        }.joined(separator: " OR ") + ")"
    }
    let needed = topics.filter { $0.kind != .detail }
    guard !needed.isEmpty else { return [] }
    let titles = topics.map { any($0, ["ti"]) }.joined(separator: " AND ")
    let main = needed.map { $0.kind == .subject ? any($0, ["ti", "majr"]) : any($0, ["tiab"]) }.joined(separator: " AND ")
    return [titles, main].withoutRepeats
}

// MARK: Words

/// PubMed's headings for who a study was on rather than what about.
private let peopleHeadings: Set<String> = [
    "adolescent", "child", "child, preschool", "infant", "infant, newborn", "adult", "young adult", "middle aged",
    "aged", "aged, 80 and over", "persons", "women", "men", "female", "male", "pregnant people", "pregnant women",
    "athletes", "students",
]

/// Everyday words PubMed doesn't know, or takes for something else.
private let everydayNames = [
    "kids": "children", "kid": "children", "toddlers": "preschool child", "old people": "aged", "older people": "aged",
    "older adults": "aged", "seniors": "aged", "elderly people": "aged", "weed": "cannabis", "tren": "trenbolone",
    "cold plunge": "cold water immersion", "cold plunges": "cold water immersion", "ice bath": "cold water immersion",
    "ice baths": "cold water immersion", "gyno": "gynecomastia", "test": "testosterone", "roids": "anabolic steroids",
    "ssris": "ssri", "shrooms": "psilocybin", "vaping": "electronic cigarettes",
    "pregnant": "pregnancy", "pcos": "polycystic ovary syndrome", "toddler": "preschool child",
    "steady cardio": "continuous training", "steady state cardio": "continuous training",
    "lion mane": "hericium erinaceus", "lions mane": "hericium erinaceus", "best time": "timing", "right time": "timing",
]

/// Drugs studied mostly under the name of their family, and the words papers
/// use for the people in them.
private let families = [
    "men": ["male", "males"], "women": ["female", "females"],
    "trenbolone": ["anabolic steroid", "anabolic-androgenic steroid", "anabolic androgenic steroid"],
]

/// Says how something was asked, or could be asked of anything.
private let generic = filler.union(stopwords).union("""
    ok okay alright better use uses used using usage intake consumption consume consuming taking side during while people
    person guys long term short amount dose dosage daily thing things stuff evidence research science proven actually safety
    dangerous danger dangers effective effectiveness worth difference between vs versus also still after before
    """.split(whereSeparator: \.isWhitespace).map(String.init))

/// The words of a result: what was found, not what was looked at.
private let finding = TextPattern(#"\b(?:significant(?:ly)?|increas\w+|decreas\w+|reduc\w+|improv\w+|enhanc\w+|"#
    + #"no (?:effect|difference|evidence|change|adverse)\w*|did not|associated with|safe(?:ty|ly)?|well[ -]tolerated|"#
    + #"effective\w*|benefi\w+|conclu\w+|suggest\w*|recommend\w*|caus(?:e|es|ed)|higher|lower|risk of)\b"#, ignoringCase: false)

/// Something allowed for in the sums, not something found out.
private let aside = TextPattern(#"\b(?:control(?:ling|led) for|adjust(?:ing|ed|ment) for)\b"#, ignoringCase: false)
