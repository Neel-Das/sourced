import Foundation

/// The words in HealthWords.txt, and the nearest of them to a mistyped one.
struct HealthWords: Sendable {
    /// Read once. The first use costs a few milliseconds, so ask for it early.
    static let bundled = HealthWords(
        Bundle.main.url(forResource: "HealthWords", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")

    struct Match: Sendable {
        let word: String
        let cost: Int
        let isSubstance: Bool
    }

    private struct Entry: Sendable {
        let word: String
        let letters: [UInt8]
        let isSubstance: Bool
    }

    private var known: Set<String> = []
    private var foreign: Set<String> = []
    private var fixes: [String: String] = [:]
    private var byFirstLetter: [UInt8: [Entry]] = [:]
    private(set) var substances: Set<String> = []
    private var everyday: Set<String> = []

    init(_ list: String) {
        var section = ""
        for line in list.split(separator: "\n") where !line.hasPrefix("#") {
            if line.hasPrefix("[") {
                section = String(line.dropFirst().dropLast())
            } else if section == "fixes" {
                let pair = line.split(separator: "=").map(String.init)
                if pair.count == 2 { fixes[pair[0]] = pair[1] }
            } else if section == "foreign" {
                foreign.formUnion(line.split(separator: " ").map(String.init))
            } else {
                for word in line.split(separator: " ").map(String.init)
                where known.insert(word).inserted && section != "accepted" {
                    let letters = Array(word.utf8)
                    let isSubstance = section == "substances"
                    if isSubstance { substances.insert(word) }
                    if section == "everyday" { everyday.insert(word) }
                    byFirstLetter[letters[0], default: []].append(
                        Entry(word: word, letters: letters, isSubstance: isSubstance))
                }
            }
        }
    }

    func contains(_ word: String) -> Bool {
        if known.contains(word) { return true }
        // Plurals and possessives of anything listed.
        return ["'s", "es", "s"].contains { word.hasSuffix($0) && known.contains(String(word.dropLast($0.count))) }
    }

    func isEveryday(_ word: String) -> Bool { isListed(word, in: everyday) }
    func isSubstance(_ word: String) -> Bool { isListed(word, in: substances) }

    /// A drug, condition or other word that says what a question is about.
    func isHealthWord(_ word: String) -> Bool { !isEveryday(word) && contains(word) }

    private func isListed(_ word: String, in list: Set<String>) -> Bool {
        list.contains(word) || word.hasSuffix("s") && list.contains(String(word.dropLast()))
    }

    /// A health word in another language that looks like a misspelled English one.
    func isForeign(_ word: String) -> Bool { foreign.contains(word) }

    func fix(for word: String) -> String? { fixes[word] }

    /// Every listed word within reach of this one, nearest first.
    func matches(for word: String, within limit: Int) -> [Match] {
        let typed = Array(word.utf8)
        guard typed.count > 1 else { return [] }
        // People rarely get the first letter wrong, except by swapping it with
        // the second or by sound.
        let starts = Set([typed[0], typed[1]] + (Misspelling.alike[typed[0]] ?? []))
        return starts.flatMap { byFirstLetter[$0] ?? [] }.compactMap { entry in
            guard abs(entry.letters.count - typed.count) <= 2 else { return nil }
            let cost = Misspelling.cost(from: typed, to: entry.letters, limit: limit)
            return cost <= limit ? Match(word: entry.word, cost: cost, isSubstance: entry.isSubstance) : nil
        }
        .sorted { ($0.cost, $0.word) < ($1.cost, $1.word) }
    }
}

/// How unlikely one word is as a misspelling of another. A plain slip costs 4.
/// The ones people make all the time cost less: a wrong vowel, a letter
/// doubled or not, two letters swapped, letters that sound the same.
enum Misspelling {
    static let slip = 4

    static let alike: [UInt8: [UInt8]] = {
        var table: [UInt8: [UInt8]] = [:]
        for group in ["aeiouy", "cksq", "sz", "gj", "fpv", "xz"] {
            for a in group.utf8 { table[a, default: []] += group.utf8.filter { $0 != a } }
        }
        return table
    }()

    /// The same as yes or no by letter, which is much quicker to look up.
    private static let soundsAlike: [Bool] = {
        var table = [Bool](repeating: false, count: 256 * 256)
        for (a, others) in alike { for b in others { table[Int(a) * 256 + Int(b)] = true } }
        return table
    }()

    /// Gives up, with a large number, once the cost is sure to pass `limit`.
    static func cost(from typed: [UInt8], to word: [UInt8], limit: Int = .max) -> Int {
        let far = 99, width = word.count + 1, alike = soundsAlike
        let extra = typed.indices.map { gap(typed, $0) }, missing = word.indices.map { gap(word, $0) }
        var costs = [Int](repeating: far, count: (typed.count + 1) * width)
        var lowestAbove = 0
        for i in 0...typed.count {
            let row = i * width, above = row - width
            var lowest = far
            for j in 0...word.count {
                var best = i + j == 0 ? 0 : far
                if i > 0 {
                    best = min(best, costs[above + j] + extra[i - 1])
                    if j > 0 {
                        let a = typed[i - 1], b = word[j - 1]
                        let swap = a == b ? 0 : alike[Int(a) * 256 + Int(b)] ? 2 : i == 1 ? 8 : slip
                        best = min(best, costs[above + j - 1] + swap)
                        if i > 1, j > 1, a != b, a == word[j - 2], typed[i - 2] == b {
                            best = min(best, costs[above - width + j - 2] + 2)
                        }
                        // "f" for "ph".
                        if j > 1, a == f, word[j - 2] == p, b == h {
                            best = min(best, costs[above + j - 2] + 2)
                        }
                    }
                }
                if j > 0 { best = min(best, costs[row + j - 1] + missing[j - 1]) }
                costs[row + j] = best
                lowest = min(lowest, best)
            }
            // Two letters swapped reach back two rows, so both have to be past it.
            if min(lowest, lowestAbove) > limit { return far }
            lowestAbove = lowest
        }
        return costs[costs.count - 1]
    }

    private static let f = UInt8(ascii: "f"), p = UInt8(ascii: "p"), h = UInt8(ascii: "h")

    /// One letter too many or too few.
    private static func gap(_ letters: [UInt8], _ i: Int) -> Int {
        if i > 0, letters[i] == letters[i - 1] { return 2 }
        if i == 0 { return 8 }
        if letters[i] == h || (i == letters.count - 1 && letters[i] == UInt8(ascii: "e")) { return 2 }
        switch letters[i] {
        case UInt8(ascii: "a"), UInt8(ascii: "e"), UInt8(ascii: "i"), UInt8(ascii: "o"),
             UInt8(ascii: "u"), UInt8(ascii: "y"): return 3
        default: return slip
        }
    }
}
