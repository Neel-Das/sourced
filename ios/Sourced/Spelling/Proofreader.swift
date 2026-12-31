import Foundation

/// Checks a question's spelling and grammar before it is searched. Sourced's AI
/// reads the whole sentence, so it can tell "foes" should be "does". The phone
/// then makes sure that what comes back is still the same question.
@MainActor
enum Proofreader {
    static func correction(for question: String, api: APIClient = APIClient()) async -> SpellingCorrection? {
        if let proposed = await api.proofread(question),
           let correction = SpellingCorrection(of: question, to: proposed) { return correction }
        guard !Task.isCancelled else { return nil }
        // The AI can't be reached, or found nothing: the phone knows a few
        // thousand health words itself.
        return SpellingCheck.shared.correction(for: question)
    }
}

extension SpellingCorrection {
    /// What changes between a question and its proposed correction, or nil if
    /// nothing worth mentioning does, or if it might ask something else.
    init?(of question: String, to proposed: String, words: HealthWords = .bundled) {
        let typed = question.split(whereSeparator: \.isWhitespace).map(String.init)
        var right = proposed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let lastTyped = typed.last, let lastRight = right.last else { return nil }
        // A question mark is neither added nor lost.
        let ending = lastTyped.suffix(while: { ".?!".contains($0) })
        right[right.count - 1] = String(lastRight.dropLast(lastRight.suffix(while: { ".?!".contains($0) }).count) + ending)

        let typedKeys = typed.map(Self.key), rightKeys = right.map(Self.key)
        var removed = Set<Int>(), added = Set<Int>()
        for change in rightKeys.difference(from: typedKeys) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        guard !(removed.isEmpty && added.isEmpty),
              removed.count <= max(2, (typed.count * 2 + 2) / 3),
              Self.asksTheSame(removed: removed.sorted().map { typedKeys[$0] }, added: added.sorted().map { rightKeys[$0] },
                               words: words) else { return nil }

        var shown: [(text: String, isChanged: Bool)] = []
        let isLowercase = question == question.lowercased()
        var i = 0, j = 0
        while i < typed.count || j < right.count {
            let start = (i, j)
            while removed.contains(i) { i += 1 }
            while added.contains(j) { j += 1 }
            if start == (i, j) {
                // As typed: a different capital or accent isn't a mistake.
                shown.append((typed[i], false))
                i += 1
                j += 1
                continue
            }
            var new = Array(right[start.1..<j])
            // "x-ray" for "x ray" isn't one either.
            let old = typed[start.0..<i]
            if (old + new).contains(where: { $0.contains("-") }), old.map(Self.key).joined() == new.map(Self.key).joined() {
                new = Array(old)
                shown += new.map { ($0, false) }
            } else if new.isEmpty {
                // A word said twice: point at the one that stays.
                if shown.isEmpty { continue }
                shown[shown.count - 1].isChanged = true
            } else {
                if isLowercase { new = new.map { $0.lowercased() } }
                if let first = old.first?.first, first.isUppercase { new[0] = new[0].prefix(1).uppercased() + new[0].dropFirst() }
                shown += new.map { ($0, true) }
            }
        }
        guard shown.contains(where: \.isChanged) else { return nil }

        // Spaces go with the words that stay, as the bubble expects.
        var pieces: [Piece] = []
        for word in shown {
            if let last = pieces.last, last.isChanged == word.isChanged {
                pieces[pieces.count - 1].text += " " + word.text
            } else {
                if word.isChanged, !pieces.isEmpty { pieces[pieces.count - 1].text += " " }
                pieces.append(Piece(text: (word.isChanged || pieces.isEmpty ? "" : " ") + word.text, isChanged: word.isChanged))
            }
        }
        self.init(pieces: pieces)
    }

    /// A word without what isn't a mistake to get wrong.
    private static func key(_ word: String) -> String {
        let plain = word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let letters = plain.filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? plain : letters
    }

    // MARK: Safety

    private static let negatives: Set<String> = [
        "not", "no", "never", "without", "cannot", "cant", "dont", "doesnt", "didnt", "isnt", "arent", "wont", "shouldnt",
    ]

    /// Whether the words that came and went leave the question asking the same.
    /// A different drug, condition, number or "not" is never offered.
    private static func asksTheSame(removed: [String], added: [String], words: HealthWords) -> Bool {
        func digits(_ words: [String]) -> String { words.joined().filter(\.isNumber) }
        guard digits(removed) == digits(added) else { return false }

        // Two words may have been one, or one two: "over dose".
        let sources = removed + zip(removed, removed.dropFirst()).map { $0 + $1 } + [removed.joined()]
        func distance(_ word: String) -> Int {
            sources.map { Misspelling.cost(from: Array($0.utf8), to: Array(word.utf8)) }.min() ?? .max
        }
        let joined = added.joined()

        let lost = removed.filter(negatives.contains).count, gained = added.filter(negatives.contains)
        guard lost == gained.count || lost == 0 && gained.allSatisfy({ distance($0) <= Misspelling.slip }) else { return false }

        for word in removed where words.isHealthWord(word) {
            // Only another form of it: "kidney" and "kidneys", never
            // "hypertension" and "hypotension".
            let stem = words.isSubstance(word) ? word.count - 1 : min(5, max(3, word.count - 2))
            guard joined.contains(word) || added.contains(where: { $0.commonPrefix(with: word).count >= stem }) else { return false }
        }
        for word in added where !removed.contains(word) {
            if words.isSubstance(word) {
                let cost = distance(word)
                guard cost <= 8, !words.substances.contains(where: { other in
                    // Another drug is as near to what was typed.
                    other != word && !word.hasPrefix(other) && !other.hasPrefix(word) && distance(other) <= cost
                }) else { return false }
            } else if words.isHealthWord(word) {
                guard distance(word) <= 8 else { return false }
            } else if word.count > 4, !words.isEveryday(word) {
                // Not a word this app knows, so it has to be a small slip.
                guard distance(word) <= 6 else { return false }
            }
        }
        return true
    }
}

private extension StringProtocol {
    func suffix(while isEnding: (Character) -> Bool) -> SubSequence {
        self[(lastIndex { !isEnding($0) }.map(index(after:)) ?? startIndex)...]
    }
}
