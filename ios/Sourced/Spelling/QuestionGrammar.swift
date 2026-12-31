import NaturalLanguage

/// Finds real words in the wrong place: "side effects if argan oil". Each rule
/// is a mistake people make when asking about health, and stays quiet unless
/// the words around it leave no other reading.
struct QuestionGrammar {
    struct Fix: Equatable {
        let range: Range<String.Index>
        let right: String
    }

    private struct Word {
        var range: Range<String.Index>
        var typed: String
        var text: String
        /// Punctuation after it, so what follows is a new thought.
        var endsPhrase: Bool
    }

    private let words: [Word]
    private let substances: Set<String>

    init(_ question: String, spelling: [(range: Range<String.Index>, right: String)] = [],
         substances: Set<String> = []) {
        self.substances = substances
        words = question.split(whereSeparator: \.isWhitespace).compactMap { chunk in
            let isPart: (Character) -> Bool = { $0.isLetter || $0.isNumber }
            guard let first = chunk.firstIndex(where: isPart), let last = chunk.lastIndex(where: isPart) else {
                // A lone dash or ampersand still keeps its neighbours apart.
                return Word(range: chunk.startIndex..<chunk.endIndex, typed: "", text: "", endsPhrase: true)
            }
            let range = first..<chunk.index(after: last)
            let typed = spelling.first { $0.range == range }?.right ?? String(question[range])
            return Word(range: range, typed: typed,
                        text: typed.lowercased().replacingOccurrences(of: "’", with: "'"),
                        endsPhrase: range.upperBound != chunk.endIndex)
        }
    }

    func fixes() -> [Fix] {
        var found: [Fix] = []
        var index = 0
        while index < words.count {
            if index + 1 < words.count, isRepeated(index) {
                found.append(Fix(range: words[index].range.lowerBound..<words[index + 1].range.upperBound,
                                 right: words[index].typed))
                index += 2
                continue
            }
            // All capitals may be an abbreviation.
            let word = words[index]
            if word.typed.count < 2 || word.typed != word.typed.uppercased(), let right = right(for: index) {
                let isCapital = word.typed.first?.isUppercase == true
                found.append(Fix(range: word.range, right: isCapital ? right.prefix(1).uppercased() + right.dropFirst() : right))
            }
            index += 1
        }
        return found
    }

    // MARK: Looking around

    /// The word some places away, if it is in the same phrase.
    private func word(_ index: Int, _ offset: Int) -> String? {
        let other = index + offset
        guard words.indices.contains(other),
              !words[min(index, other)..<max(index, other)].contains(where: \.endsPhrase) else { return nil }
        return words[other].text
    }

    private func isRepeated(_ index: Int) -> Bool {
        Self.neverTwice.contains(words[index].text) && word(index, 1) == words[index].text
    }

    private func right(for index: Int) -> String? {
        let before = word(index, -1) ?? "", next = word(index, 1) ?? ""
        let text = words[index].text
        switch text {
        case "if", "or", "off", "fo", "og", "od", "pf", "ov":
            return shouldBeOf(index) ? "of" : nil
        case "of":
            if ["should", "could", "would"].contains(before), next.hasSuffix("ed") || Self.participles.contains(next) {
                return "have"
            }
            // "what happens of i stop"
            return Self.beforeIf.contains(before) && Self.subjects.contains(next) ? "if" : nil
        case "fir":
            return next.isEmpty || ["tree", "trees", "needle", "needles", "oil", "balsam", "essential"].contains(next)
                || ["douglas", "silver", "balsam", "siberian"].contains(before) ? nil : "for"
        case "then":
            // "feel better then worse" and "eat more then sleep" are sequences.
            // "is zinc better then iron" and "more then 5 eggs" aren't.
            if before == "more" || before == "less" { return next.first?.isNumber == true ? "than" : nil }
            return Self.comparatives.contains(before) && !next.isEmpty && !Self.comparatives.contains(next)
                && words[..<index].contains { ["is", "are"].contains($0.text) }
                && !Self.subjects.contains(next) && !Self.afterThen.contains(next) && !Self.verbs.contains(next)
                ? "than" : nil
        case "to":
            return ["much", "many"].contains(next) && !["due", "thanks", "similar", "compared"].contains(before)
                ? "too" : nil
        case "loose":
            if ["weight", "fat"].contains(next) { return "lose" }
            return ["muscle", "hair", "belly", "body"].contains(next) && ["to", "you", "i", "we", "people"].contains(before)
                ? "lose" : nil
        case "loosing":
            return ["weight", "fat", "muscle", "hair", "belly"].contains(next) ? "losing" : nil
        case "your":
            return ["pregnant", "breastfeeding", "diabetic", "allergic", "taking"].contains(next)
                && ["if", "when", "while", "because"].contains(before) ? "you're" : nil
        case "affect" where before == "side":
            return "effect"
        case "affects" where before == "side" || next == "of":
            return "effects"
        case "affect" where ["the", "an", "any", "no"].contains(before) && ["of", "on"].contains(next):
            return "effect"
        case "effect" where Self.helpers.contains(word(index, -2) ?? "") && isThing(before)
            && (Self.owners.contains(next) || Self.affected.contains(next)):
            return "affect"
        case "dose":
            // "dose creatine cause hair loss"
            return (index == 0 || ["how", "why"].contains(before)) && isThing(next)
                && Self.verbs.contains(word(index, 2) ?? "") ? "does" : nil
        case "do":
            return isOne(next) && Self.verbs.contains(word(index, 2) ?? "") ? "does" : nil
        case "does":
            return isSeveral(next) && Self.verbs.contains(word(index, 2) ?? "") ? "do" : nil
        case "is":
            if before == "what", next == "the" {
                let noun = word(index, 2) == "side" ? word(index, 3) : word(index, 2)
                let after = word(index, 2) == "side" ? word(index, 4) : word(index, 3)
                return ["effects", "benefits", "risks", "symptoms", "causes", "dangers"].contains(noun ?? "")
                    && after == "of" ? "are" : nil
            }
            return isSeveral(next) && Self.qualities.contains(word(index, 2) ?? "") ? "are" : nil
        case "are":
            return isOne(next) && Self.qualities.contains(word(index, 2) ?? "") ? "is" : nil
        default:
            return plainVerb(index)
        }
    }

    /// "does creatine causes hair loss"
    private func plainVerb(_ index: Int) -> String? {
        let text = words[index].text
        guard text.hasSuffix("s"), Self.verbs.contains(String(text.dropLast())),
              ["does", "can", "will"].contains(word(index, -2) ?? ""), isOne(word(index, -1) ?? ""),
              let next = word(index, 1), !["of", "in", "be", "are", "is", "and", "or"].contains(next) else { return nil }
        return String(text.dropLast())
    }

    /// Between "side effects" and what has them.
    private func shouldBeOf(_ index: Int) -> Bool {
        guard let before = word(index, -1), Self.takesOf.contains(before), let next = word(index, 1) else { return false }
        let text = words[index].text
        if text == "if" || text == "off", !Self.hasMany.contains(before) { return false }
        if text == "off" { return substances.contains(next) }
        if text == "or" {
            // Often a real choice: only when the question opens "side effects or zinc".
            return substances.contains(next) && words[..<index].allSatisfy { Self.opening.contains($0.text) }
        }
        let rest = words[(index + 1)...].map(\.text)
        // "side effects if i stop", "if taken daily", "if the dose is missed".
        if text == "if", rest.contains(where: {
            Self.subjects.contains($0) || Self.opensClause.contains($0) || Self.conditions.contains($0) || Self.participles.contains($0)
                || $0.count > 4 && ($0.hasSuffix("ed") || $0.hasSuffix("ing"))
        }) { return false }
        return text != "if" || substances.contains(next) || isNoun(index + 1)
    }

    private func isNoun(_ index: Int) -> Bool {
        let sentence = words.map(\.typed).joined(separator: " ")
        let start = words[..<index].reduce(0) { $0 + $1.typed.count + 1 }
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = sentence
        tagger.setLanguage(.english, range: sentence.startIndex..<sentence.endIndex)
        let tag = tagger.tag(at: sentence.index(sentence.startIndex, offsetBy: start), unit: .word, scheme: .lexicalClass).0
        return tag == .noun || tag == .otherWord
    }

    private func isThing(_ word: String) -> Bool { isOne(word) || isSeveral(word) }
    private func isOne(_ word: String) -> Bool {
        Self.single.contains(word) || substances.contains(word) && !word.hasSuffix("s")
    }
    private func isSeveral(_ word: String) -> Bool {
        Self.several.contains(word) || word.hasSuffix("s") && substances.contains(String(word.dropLast()))
    }

    // MARK: Words

    private static func list(_ words: String) -> Set<String> { Set(words.split(whereSeparator: \.isWhitespace).map(String.init)) }

    private static let neverTwice = list("the a an of for to is are and does with can if my your from")
    private static let takesOf = list("""
        effect effects benefit benefits risk risks danger dangers symptom symptoms cause causes sign signs dose
        dosage amount types type lack safety effectiveness
        """)
    /// Of these, "if" may also open a condition: "dose if kidney disease".
    private static let hasMany = list("effects benefits risks dangers")
    private static let conditions = list("""
        disease disorder syndrome condition conditions problem problems issue issues failure infection injury
        surgery symptoms history allergy allergies intolerance asthma diabetes cancer epilepsy anemia hypertension
        hypotension migraine migraines gout copd ibs gerd pcos adhd depression anxiety insomnia obesity pregnancy
        vegan vegetarian celiac elderly child children baby kids teenager smoker
        """)
    private static let opening = list("what are is the any main common most long term short side health \(takesOf.joined(separator: " "))")
    private static let subjects = list("i i'm im i've you you're we they he she it it's")
    private static let opensClause = list("""
        the a an my your this that these those not no is are was were has have had do does did can will should
        stop stops miss skip take takes use overdose pregnant diabetic allergic sick old young over under on off
        in with without high low too more less used any already there someone
        """)
    private static let participles = list("taken eaten drunk given done been had gone started stopped seen made left put cut")
    private static let beforeIf = list("happens happen safe ok okay bad dangerous harmful matter")
    private static let comparatives = list("""
        better worse safer stronger weaker healthier higher lower faster slower bigger smaller cheaper
        easier harder longer shorter greater rather
        """)
    private static let afterThen = list("to what why how is are does do can will should again after feel feels go goes get gets and")
    private static let helpers = list("does do did can will could would might may")
    private static let owners = list("my your the you us our me men women people")
    private static let affected = list("""
        sleep kidney kidneys liver heart hair skin brain hormones testosterone estrogen cortisol cholesterol
        blood weight mood anxiety depression memory fertility muscle muscles bones digestion metabolism
        """)
    private static let single = list("""
        coffee tea alcohol sugar salt milk meat fish exercise running walking yoga fasting stress sleep protein
        caffeine fiber vaping smoking weed cannabis sauna chocolate soy gluten dairy honey garlic ginger turmeric
        """)
    private static let several = list("""
        eggs vitamins supplements statins ssris antibiotics probiotics prebiotics carbs vegetables fruits nuts
        steroids peptides hormones electrolytes antioxidants vaccines painkillers antidepressants sweeteners
        """)
    private static let verbs = list("""
        cause help increase decrease reduce improve work make affect raise lower damage boost build prevent
        hurt harm burn stop slow cure treat
        """)
    private static let qualities = list("safe bad good harmful healthy unhealthy dangerous effective worth ok okay addictive")
}
