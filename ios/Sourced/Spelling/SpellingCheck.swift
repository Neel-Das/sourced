import NaturalLanguage
import UIKit

/// Finds likely typos and slips of grammar in a health question. Everything happens on the phone,
/// and nothing about the question is kept.
///
/// Missing a typo costs a slightly worse search. Doubting a correct drug name,
/// or offering a different drug, is far worse, so any doubt means no answer.
@MainActor
final class SpellingCheck {
    static let shared = SpellingCheck()
    private static var isWarm = false

    private let words: HealthWords
    private let checker = UITextChecker()
    private let english: [String]
    private let othersRead: [String]

    /// `languages` are the reader's, most used first.
    init(words: HealthWords = .bundled, languages: [String] = Locale.preferredLanguages,
         dictionaries: [String]? = nil) {
        let dictionaries = dictionaries ?? UITextChecker.availableLanguages
        self.words = words
        // British spelling is right too.
        english = ["en_US", "en_GB"].filter(dictionaries.contains)
        // A word that is right in another language the reader uses isn't a typo.
        othersRead = languages.prefix(4).compactMap { language in
            let code = language.prefix { $0 != "-" && $0 != "_" }
            guard code != "en" else { return nil }
            return dictionaries.first { $0 == code || $0.hasPrefix(code + "_") }
        }
    }

    /// Loads the dictionaries ahead of the first question, a piece at a time so
    /// no one frame has to wait for all of it.
    static func warmUp() async {
        guard !isWarm else { return }
        await Task.detached(priority: .utility) {
            _ = HealthWords.bundled
            _ = englishness(of: "does this help with sleep")
        }.value
        guard !Task.isCancelled else { return }
        let check = shared
        for language in check.english + check.othersRead {
            await Task.yield()
            _ = check.isWord("sleeep", in: language)
        }
        await Task.yield()
        _ = check.guesses(for: "sleeep")
        isWarm = true
    }

    /// The question with its typos and grammar put right, or nil if nothing is clearly wrong.
    func correction(for question: String) -> SpellingCorrection? {
        // Without an English dictionary a rare word can't be told from a typo.
        guard !english.isEmpty else { return nil }

        var changes: [(range: Range<String.Index>, right: String, isForeign: Bool)] = []
        var count = 0, foreign = 0
        for range in Self.wordRanges(in: question) {
            count += 1
            let typed = String(question[range])
            let word = typed.lowercased().replacingOccurrences(of: "’", with: "'")
            guard typed != typed.uppercased(), !isKnown(word) else { continue }
            let isForeign = words.isForeign(word)
            if isForeign { foreign += 1 }
            guard let right = bestMatch(for: word) else { continue }
            changes.append((range, typed.first!.isUppercase ? right.prefix(1).uppercased() + right.dropFirst() : right,
                            isForeign))
        }
        // "Colesterol" alone is Spanish; in "how to lower colesterol" it's a slip.
        if foreign * 2 >= count { changes.removeAll(where: \.isForeign) }
        // Grammar is judged on the words as corrected: "side efects if zinc".
        let grammar = QuestionGrammar(question, spelling: changes.map { ($0.range, $0.right) },
                                      substances: words.substances)
        for fix in grammar.fixes() {
            changes.removeAll { $0.range.overlaps(fix.range) }
            changes.append((fix.range, fix.right, false))
        }
        changes.sort { $0.range.lowerBound < $1.range.lowerBound }
        guard !changes.isEmpty else { return nil }

        var pieces: [SpellingCorrection.Piece] = []
        var rest = question.startIndex
        for change in changes {
            pieces.append(.init(text: String(question[rest..<change.range.lowerBound])))
            pieces.append(.init(text: change.right, isChanged: true))
            rest = change.range.upperBound
        }
        pieces.append(.init(text: String(question[rest...])))
        let correction = SpellingCorrection(pieces: pieces.filter { !$0.text.isEmpty })
        return count > 2 && isForeign(correction) ? nil : correction
    }

    // MARK: Words

    /// Plain words only. Anything holding a digit or symbol, like "glp-1" or a
    /// web address, is a name or code, and accents mean another language.
    private static func wordRanges(in question: String) -> [Range<String.Index>] {
        question.split(whereSeparator: \.isWhitespace).flatMap { chunk -> [Range<String.Index>] in
            if chunk.contains(where: { $0.isNumber || "@_#".contains($0) }) || chunk.contains("://") { return [] }
            return chunk.split { !$0.isLetter && $0 != "'" && $0 != "’" }.compactMap { word in
                word.allSatisfy { $0.isASCII || $0 == "’" } && word.count > 2 && word.first!.isLetter
                    ? word.startIndex..<word.endIndex : nil
            }
        }
    }

    private func isKnown(_ word: String) -> Bool {
        if words.fix(for: word) != nil { return false }
        return words.contains(word) || (english + othersRead).contains { isWord(word, in: $0) }
    }

    private func isWord(_ word: String, in language: String) -> Bool {
        checker.rangeOfMisspelledWord(in: word, range: NSRange(location: 0, length: word.utf16.count),
                                      startingAt: 0, wrap: false, language: language).location == NSNotFound
    }

    private func guesses(for word: String) -> [String] {
        checker.guesses(forWordRange: NSRange(location: 0, length: word.utf16.count),
                        in: word, language: english[0]) ?? []
    }

    // MARK: Choosing

    /// How far a word may be from what was typed. Short words have too many
    /// neighbours to go far.
    private static func reach(_ length: Int) -> Int {
        switch length {
        case ..<5: return 2
        case 5: return 3
        case 6...7: return 4
        case 8...10: return 6
        default: return 8
        }
    }

    private func bestMatch(for word: String) -> String? {
        if let fix = words.fix(for: word) { return fix }
        guard word.count > 3, !word.contains("'") else { return nil }

        let guesses = guesses(for: word)
        // Right but for a capital or an apostrophe: "ozempic", "dont".
        if guesses.contains(where: { $0.lowercased().filter { $0 != "'" } == word }) { return nil }

        let reach = Self.reach(word.count)
        // Looks a little past what it would accept, to see what else is close.
        var matches = words.matches(for: word, within: reach + 3)
        if word.hasSuffix("s"), !word.hasSuffix("ss") {
            // The plural of a listed word, misspelled the same way.
            matches += words.matches(for: String(word.dropLast()), within: reach)
                .filter { !"sxyh".contains($0.word.last!) }
                .map { .init(word: $0.word + "s", cost: $0.cost, isSubstance: $0.isSubstance) }
                .filter { plural in !matches.contains { $0.word == plural.word } }
        }
        // The phone's own guesses are never offered: it would turn a supplement
        // it hasn't heard of into some rare word. But one that is closer than
        // anything listed means the typo is of something else.
        let rivals = guesses.filter { guess in !matches.contains { $0.word == guess } }
            .map { Misspelling.cost(from: Array(word.utf8), to: Array($0.utf8)) }
        matches.sort { $0.cost < $1.cost }

        guard let best = matches.first, best.cost <= reach else { return nil }
        // A drug name has to be nearly right, and nowhere near another's.
        if best.isSubstance, best.cost > (word.count > 10 ? 6 : 4) { return nil }
        let isClear = matches.dropFirst().allSatisfy { other in
            let margin = best.isSubstance && other.isSubstance ? 3 : 1
            return other.cost - best.cost >= margin
        }
        return isClear && rivals.allSatisfy { $0 >= best.cost } ? best.word : nil
    }

    // MARK: Language

    /// Whether the question reads as another language, both as corrected and by
    /// the words left alone. Typos make English look like Polish, and drug
    /// names, the same everywhere, make it look like Norwegian.
    private func isForeign(_ correction: SpellingCorrection) -> Bool {
        let untouched = correction.pieces.filter { !$0.isChanged }.map(\.text).joined(separator: " ")
        return Self.englishness(of: withoutSubstances(untouched)) < 0.3
            && Self.englishness(of: withoutSubstances(correction.question)) < 0.4
    }

    private func withoutSubstances(_ text: String) -> String {
        text.lowercased().split(separator: " ").filter { !words.substances.contains(String($0)) }
            .joined(separator: " ")
    }

    /// 0 to 1. Too little to tell counts as English.
    private nonisolated static func englishness(of text: String) -> Double {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let likely = recognizer.languageHypotheses(withMaximum: 5)
        return likely.isEmpty ? 1 : likely[.english] ?? 0
    }
}
