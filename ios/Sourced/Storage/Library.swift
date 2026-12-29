import CryptoKit
import Foundation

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
            for paper in saved.papers where best[paper.id] == nil {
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
                best[paper.id] = (paper, Double(inTitle * 2 + covered) + paper.score)
            }
        }
        guard !best.isEmpty else { return nil }
        let papers = best.values.sorted { $0.score > $1.score }.prefix(8).map(\.paper)
        var response = SearchResponse(status: "ok", query: question, papers: papers)
        response.origin = .matched
        return response
    }

    /// Forgets a question and any synthesis written for it.
    func remove(question: String) {
        let key = Self.key(question)
        for folder in [searches, summaries] {
            for file in files(in: folder) where file.lastPathComponent.hasPrefix(key) {
                try? FileManager.default.removeItem(at: file)
            }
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
        try? data.write(to: url, options: .atomic)
    }

    private func read<T: Decodable>(_ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func files(in folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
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
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Case, spacing and punctuation don't make a different question.
    static func normalized(_ question: String) -> String {
        words(question).joined(separator: " ")
    }

    private static func key(_ question: String) -> String { hash(normalized(question)) }

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The words that carry the topic, with plurals folded in.
    static func terms(_ text: String) -> Set<String> {
        Set(words(text).filter { $0.count > 2 && !filler.contains($0) }.map {
            $0.count > 4 && $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : $0
        })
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
