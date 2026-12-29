import CryptoKit
import Foundation
import NaturalLanguage

/// Everything the reader has already fetched, kept on the phone so it can be
/// opened again with no connection, plus a small starter set shipped with the
/// app. Plain JSON files: each is one server response, stored as it came.
///
/// Holds no state of its own, so it is safe to use from any thread.
struct Library: Sendable {
    static let shared = Library(
        folder: URL.applicationSupportDirectory.appending(path: "Library"),
        starter: Bundle.main.url(forResource: "StarterLibrary", withExtension: "json")
            .flatMap(Starter.init(contentsOf:)))

    let folder: URL
    let starter: Starter?

    private static let maxSearches = 200
    private static let maxExplanations = 1000

    // MARK: Searches

    func save(_ response: SearchResponse, for question: String) {
        write(response, to: searches.appending(path: Self.key(question) + ".json"))
        prune(searches, keeping: Self.maxSearches)
    }

    /// The answer to exactly this question, if it was asked before.
    func search(for question: String) -> SearchResponse? {
        let url = searches.appending(path: Self.key(question) + ".json")
        if var saved: SearchResponse = read(url) {
            saved.origin = .saved(modified(url))
            return saved
        }
        let wanted = Self.normalized(question)
        guard let starter, var found = starter.searches.first(where: {
            Self.normalized($0.query) == wanted
        }) else { return nil }
        found.origin = .saved(starter.builtAt)
        return found
    }

    /// Papers on the phone that cover a question nobody has asked yet.
    func papers(matching question: String) -> SearchResponse? {
        let terms = Self.terms(question)
        guard !terms.isEmpty else { return nil }

        var best: [String: (paper: Paper, score: Double)] = [:]
        for saved in savedSearches + (starter?.searches ?? []) {
            let asked = Self.terms(saved.query)
            for paper in saved.papers {
                let title = Self.terms(paper.title)
                let headline = title.union(asked)
                let body = Self.terms(paper.abstract ?? "")
                let inHeadline = terms.intersection(headline).count
                let covered = terms.intersection(headline.union(body)).count
                // Most of the question has to be there. One shared word out of
                // two ("caffeine" for "caffeine anxiety") is a different topic.
                guard inHeadline > 0, covered * 2 > terms.count else { continue }
                // The paper's own title counts for more than the search it came from.
                let inTitle = terms.intersection(title).count
                let score = Double(inTitle * 2 + covered) + paper.score
                // Files come back in no set order, so a paper saved under two
                // questions takes its better score, not its first.
                if score > best[paper.id]?.score ?? -1 { best[paper.id] = (paper, score) }
            }
        }
        guard !best.isEmpty else { return nil }
        let papers = best.values
            .sorted { ($0.score, $1.paper.id) > ($1.score, $0.paper.id) }
            .prefix(8).map(\.paper)
        var response = SearchResponse(status: "ok", query: question, papers: papers)
        response.origin = .matched
        return response
    }

    /// Forgets a question and any synthesis written for it.
    func remove(question: String) { remove(questions: [question]) }

    func remove(questions: [String]) {
        let keys = Set(questions.map(Self.key))
        for folder in [searches, summaries] {
            for file in files(in: folder)
            where keys.contains(String(file.lastPathComponent.prefix(Self.keyLength))) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    // MARK: Housekeeping

    /// What the reader's own copies add up to. The starter set isn't counted:
    /// it is part of the app and can't be cleared.
    struct Usage: Equatable, Sendable {
        var searches = 0
        var syntheses = 0
        var breakdowns = 0
        var bytes = 0

        var isEmpty: Bool { searches + syntheses + breakdowns == 0 }
    }

    /// Reads the disk, so call it off the main thread.
    func usage() -> Usage {
        let kept = [searches, summaries, explanations].map(files(in:))
        let bytes = kept.joined().reduce(0) { sum, file in
            sum + ((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return Usage(searches: kept[0].count, syntheses: kept[1].count,
                     breakdowns: kept[2].count, bytes: bytes)
    }

    /// Deletes every saved copy. The starter set stays.
    func removeAll() throws {
        for folder in [searches, summaries, explanations]
        where FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: Syntheses

    func save(_ summary: SummaryResponse, for question: String, papers: [Paper]) {
        write(summary, to: summaryFile(question, papers))
        prune(summaries, keeping: Self.maxSearches)
    }

    /// A synthesis belongs to one question over one exact set of papers.
    func summary(for question: String, papers: [Paper]) -> SummaryResponse? {
        if let saved: SummaryResponse = read(summaryFile(question, papers)) { return saved }
        let wanted = Self.normalized(question)
        return starter?.summaries.first {
            Self.normalized($0.query) == wanted
                && Set($0.citedPapers.map(\.id)) == Set(papers.map(\.id))
        }
    }

    // MARK: Paper breakdowns

    func save(_ explanation: PaperExplanation) {
        guard explanation.hasVerdict || explanation.hasDesign || explanation.hasPurpose
        else { return }
        write(explanation, to: explanations.appending(path: Self.hash(explanation.paperID) + ".json"))
        prune(explanations, keeping: Self.maxExplanations)
    }

    func explanation(for paperID: String) -> PaperExplanation? {
        read(explanations.appending(path: Self.hash(paperID) + ".json"))
            ?? starter?.explanations.first { $0.paperID == paperID }
    }

    // MARK: Files

    private var searches: URL { folder.appending(path: "searches") }
    private var summaries: URL { folder.appending(path: "summaries") }
    private var explanations: URL { folder.appending(path: "explanations") }

    private var savedSearches: [SearchResponse] { files(in: searches).compactMap { read($0) } }

    private func summaryFile(_ question: String, _ papers: [Paper]) -> URL {
        let ids = Self.hash(papers.map(\.id).sorted().joined(separator: "|"))
        return summaries.appending(path: "\(Self.key(question))-\(ids).json")
    }

    private func write(_ value: some Encodable, to url: URL) {
        // Losing a copy only costs offline access to it, so never an error.
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        // It can all be fetched again, so it has no place in the reader's backup.
        var root = folder
        var unbacked = URLResourceValues()
        unbacked.isExcludedFromBackup = true
        try? root.setResourceValues(unbacked)
        try? data.write(to: url, options: .atomic)
    }

    private func read<T: Decodable>(_ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let value = try? JSONDecoder().decode(T.self, from: data) { return value }
        // Damaged, and it always will be. Gone, it stops being counted as saved
        // and stops taking a place from a copy that works.
        try? FileManager.default.removeItem(at: url)
        return nil
    }

    /// Only finished copies: a write cut short can leave a temporary file.
    private func files(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? [])
            .filter { $0.pathExtension == "json" }
    }

    private func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? .distantPast
    }

    private func prune(_ folder: URL, keeping limit: Int) {
        let all = files(in: folder)
        guard all.count > limit else { return }
        for old in all.sorted(by: { modified($0) > modified($1) }).dropFirst(limit) {
            try? FileManager.default.removeItem(at: old)
        }
    }

    // MARK: Words

    private static func words(_ text: String) -> [String] {
        // Composed first, or the same accented word typed two ways is two words.
        text.precomposedStringWithCanonicalMapping.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Case, spacing and punctuation don't make a different question.
    static func normalized(_ question: String) -> String {
        let words = words(question)
        // Nothing but symbols: keep them, or all such questions become one.
        guard !words.isEmpty else {
            return question.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return words.joined(separator: " ")
    }

    private static func key(_ question: String) -> String { hash(normalized(question)) }

    /// Hex digits in a SHA-256, the part of a file name that names its question.
    private static let keyLength = 64

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The words that carry the topic, with plurals folded in.
    static func terms(_ text: String) -> Set<String> {
        var terms: Set<String> = []
        let words = words(text)
        for (index, word) in words.enumerated() {
            if word.unicodeScalars.contains(where: isUnspaced) {
                terms.formUnion(segments(word))
            } else if word == "vitamin", index + 1 < words.count, words[index + 1].count <= 3,
                      words[index + 1].first.map({ "abcdek".contains($0) }) == true,
                      words[index + 1].dropFirst().allSatisfy(\.isNumber) {
                // The letter is the topic: vitamin C papers don't answer vitamin D.
                terms.insert("vitamin " + words[index + 1])
            } else if word.count == 2, word.contains(where: \.isLetter), word.contains(where: \.isNumber) {
                terms.insert(word)  // d3, b6, k2
            } else if word.count > 2, !filler.contains(word) {
                terms.insert(word.count > 4 && word.hasSuffix("s") && !word.hasSuffix("ss")
                             ? String(word.dropLast()) : word)
            }
        }
        return terms
    }

    /// Scripts written without spaces, or whose ordinary words are two
    /// characters long, so the length test above would throw them away.
    private static func isUnspaced(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0E00...0x0E7F,   // Thai
             0x3040...0x30FF,   // Hiragana, Katakana
             0xAC00...0xD7AF:   // Hangul
            return true
        default:
            return scalar.properties.isIdeographic
        }
    }

    private static func segments(_ run: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = run
        return tokenizer.tokens(for: run.startIndex..<run.endIndex)
            .map { String(run[$0]) }
            .filter { $0.count > 1 }
    }

    private static let filler: Set<String> = [
        "the", "and", "for", "are", "was", "with", "from", "that", "this", "your", "you",
        "can", "does", "did", "will", "would", "should", "could", "has", "have", "how", "what",
        "when", "why", "which", "who", "much", "many", "often", "long", "every", "before", "after",
        "affect", "affects", "effect", "effects", "impact", "improve", "improves", "help", "helps",
        "cause", "causes", "increase", "increases", "reduce", "reduces", "lower", "lowers",
        "good", "bad", "best", "better", "safe", "okay", "optimal", "need", "take", "taking",
        "get", "make", "really", "actually", "people", "it's", "not", "too", "any", "one",
    ]
}

extension Notification.Name {
    /// Posted on the main thread after Settings clears saved research or
    /// history. A page already open stays readable; anything kept to redraw a
    /// closed one, such as a snapshot, should go.
    static let savedResearchCleared = Notification.Name("savedResearchCleared")
}

/// The set shipped with the app, built by `backend/scripts/build_starter_library.py`
/// from papers whose licence allows it.
struct Starter: Decodable, Sendable {
    let builtAt: Date
    let searches: [SearchResponse]
    let summaries: [SummaryResponse]
    let explanations: [PaperExplanation]

    enum CodingKeys: String, CodingKey {
        case builtAt = "built_at"
        case searches, summaries, explanations
    }

    init?(contentsOf url: URL) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              let starter = try? decoder.decode(Starter.self, from: data) else { return nil }
        self = starter
    }
}
