import Foundation
import SearchModels

/// Why a search could not be answered. The message is shown as it is.
public enum SearchError: LocalizedError, Equatable, Sendable {
    case databasesUnavailable
    /// The phone itself has no connection.
    case offline

    public var errorDescription: String? {
        switch self {
        case .databasesUnavailable: "Research databases are unavailable right now. Please retry."
        case .offline: "You're offline."
        }
    }
}

/// Answers a question with ranked papers: works out what to search for, asks
/// the databases, joins what they return, fills the gaps and ranks it.
///
/// Keep one for the life of the app, since it remembers recent answers.
public struct SearchEngine: Sendable {
    private let databases: any PaperDatabases
    private let termWriter: (any SearchTermWriter)?
    private let currentYear: @Sendable () -> Int
    let recent = RecentSearches()

    /// Without a term writer, questions are read with the built-in lexicon.
    public init(databases: any PaperDatabases, termWriter: (any SearchTermWriter)? = nil) {
        // Always this calendar: the phone's own may count years differently.
        self.init(databases: databases, termWriter: termWriter) {
            Calendar(identifier: .gregorian).component(.year, from: .now)
        }
    }

    init(databases: any PaperDatabases, termWriter: (any SearchTermWriter)? = nil,
         currentYear: @escaping @Sendable () -> Int) {
        self.databases = databases
        self.termWriter = termWriter
        self.currentYear = currentYear
    }

    /// Throws a `QuestionError`, a `SearchError`, or `CancellationError`.
    public func search(_ question: String) async throws -> SearchResult {
        let question = try cleanedQuestion(question)
        if var known = await recent.answer(to: question) {
            // Kept regardless of capitals; the reader's own wording comes back.
            known.query = question
            return known
        }

        // Both at once: neither needs the other.
        let words = topicWords(in: question)
        async let read = meanings(of: words)
        let terms = try await terms(for: question)
        let meanings = try await read
        // Without PubMed's reading, papers are matched by the words alone.
        var topics = meanings.isEmpty ? []
            : topics(of: question, words: words, meanings: meanings, concepts: terms.concepts)
        let plain = words.joined(separator: " ")
        var (papers, everyoneAnswered) = topics.isEmpty
            ? try await retrieve(pubMed: terms.queries, openAlex: terms.queries,
                                 limit: max(5, Limits.pool / (2 * max(1, terms.queries.count))))
            // OpenAlex has a daily limit, so it gets one good query.
            : try await retrieve(pubMed: focusedQueries(topics) + [plain], openAlex: [plain], limit: Limits.pool,
                                 orElse: looserQueries(words))
        if !topics.isEmpty, let joined = joined(topics, words: words, in: papers) {
            topics = joined
            // What was found for the separate words is mostly about other things.
            let queries = focusedQueries(topics)
            let better = try await extra { try await databases.pubMed(queries, limit: Limits.pool) } ?? []
            papers = (better.flatMap(\.withRetrievalRanks) + papers).withoutDuplicates
        }
        // Semantic Scholar only helps out when the main two found little.
        if papers.count < Limits.fewestResults * 2 {
            let more = try await extra { try await databases.semanticScholar(terms.queries[0], limit: 20) }
            papers = (papers + (more ?? [])).withoutDuplicates
        }
        papers = try await enriched(Array(papers.prefix(topics.isEmpty ? Limits.pool : Limits.widePool)), from: databases)

        let result = answer(question, terms: terms, topics: topics, papers: papers)
        // "Nothing found" while a database was down may be wrong, so forget it.
        if everyoneAnswered || result.status == .ok { await recent.keep(result, for: question) }
        return result
    }

    /// A paper from a recent answer, for an hour after it was found.
    public func recentPaper(id: String) async -> PaperRecord? {
        await recent.paper(id: id)
    }

    private func meanings(of words: [String]) async throws -> [WordMeaning] {
        if words.isEmpty { return [] }
        return try await extra { try await databases.meanings(of: words.joined(separator: " ")) } ?? []
    }

    private func terms(for question: String) async throws -> SearchTerms {
        // Search still works without a model; worse queries beat no results.
        guard let termWriter,
              let answer = try await extra({ try await termWriter.terms(for: question) }),
              let terms = tidied(answer, for: question)
        else { return lexiconTerms(for: question) }
        return terms
    }

    /// Asks PubMed and OpenAlex every query at once. Also says whether every
    /// one of them answered. With `orElse`, PubMed gets its queries together,
    /// then those too if little came of it.
    private func retrieve(pubMed: [String], openAlex: [String], limit: Int,
                          orElse looser: [String]? = nil) async throws -> ([PaperRecord], Bool) {
        let (answers, isOffline) = await withTaskGroup(of: (Int, Lookup).self) { group in
            if let looser {
                group.addTask {
                    (0, await lookup {
                        // In order of the queries, so the narrowest one's papers lead.
                        let found = try await databases.pubMed(pubMed, limit: limit)
                            .flatMap(\.withRetrievalRanks).withoutDuplicates
                        guard found.count < Limits.enough, !looser.isEmpty else { return found }
                        let more = try await databases.pubMed(looser, limit: limit)
                        return (found + more.flatMap(\.withRetrievalRanks)).withoutDuplicates
                    })
                }
            } else {
                for (index, query) in pubMed.enumerated() {
                    group.addTask { (index * 2, await lookup { try await databases.pubMed(query, limit: limit) }) }
                }
            }
            for (index, query) in openAlex.enumerated() {
                group.addTask { (index * 2 + 1, await lookup { try await databases.openAlex(query, limit: limit) }) }
            }
            // Back in the order asked, whoever answered first.
            // A place nobody was asked to fill isn't a failure.
            var answers = [[PaperRecord]?](repeating: [], count: max(pubMed.count, openAlex.count) * 2)
            var isOffline = false
            for await (index, answer) in group {
                switch answer {
                case .success(let papers): answers[index] = papers
                case .failure(let error):
                    answers[index] = nil
                    isOffline = isOffline || error.meansOffline
                }
            }
            return (answers, isOffline)
        }
        try Task.checkCancellation()

        let papers = answers.compactMap { $0?.withRetrievalRanks }.flatMap { $0 }
        let everyoneAnswered = !answers.contains { $0 == nil }
        // One database down and the other empty doesn't mean no research exists,
        // which is what the app would say.
        if papers.isEmpty, !everyoneAnswered { throw isOffline ? SearchError.offline : .databasesUnavailable }
        return (papers.withoutDuplicates, everyoneAnswered)
    }

    private func answer(_ question: String, terms: SearchTerms, topics: [Topic],
                        papers: [PaperRecord]) -> SearchResult {
        let byMeaning = !topics.isEmpty
        let about = byMeaning ? papers.map { Relevance(of: PaperReading($0), to: topics) } : []
        let texts = byMeaning ? [] : papers.map(\.foldedText)
        let asked = byMeaning ? [] : conceptsToScore(question, terms.concepts).map(Concept.init)
        let concepts = usableConcepts(asked, in: texts)
        let overlaps = byMeaning ? about.map(\.share) : texts.map { topicalOverlap($0, concepts) }

        let rankable = papers.indices.map { index in
            rankablePaper(papers[index], at: index, of: papers.count,
                          overlap: concepts.isEmpty && !byMeaning ? nil : overlaps[index],
                          overlapWeight: byMeaning ? 0.85 : 0.6)
        }
        var (top, retracted) = rank(rankable, limit: byMeaning ? papers.count : Limits.results, currentYear: currentYear(),
                                    weights: byMeaning ? .byMeaning : .standard)
        // Papers can share an id, and then the last one speaks for all of them.
        let lastWithID = Dictionary(papers.indices.map { (papers[$0].id, $0) }) { _, last in last }
        func place(_ scored: ScoredPaper) -> Int {
            lastWithID[papers[scored.paper.index].id] ?? scored.paper.index
        }
        if byMeaning {
            let onTopic = top.filter { about[place($0)].isAbout }
            // Papers that come close only fill in when few are right on topic.
            top = onTopic.count >= Limits.enough ? onTopic
                : top.filter { about[place($0)].isAbout || about[place($0)].isNear }
            top = Array(top.filter { $0.score >= Limits.lowestScore }.prefix(Limits.results))
        } else {
            top = worthShowing(top) { overlaps[place($0)] }
        }
        if !byMeaning, concepts.isEmpty, searchedForSomethingElse(asked, terms.queries) { top = [] }
        if top.count < Limits.fewestResults {
            return .nothingFound(question, terms: terms, retracted: retracted)
        }

        var papers = papers
        for scored in top {
            let index = place(scored)
            papers[index].score = scored.score
            papers[index].scoreComponents = scored.components
            papers[index].rankingExplanations = scored.explanations
            papers[index].relevanceBlurb = papers[index].tldr.filled ?? firstSentence(papers[index].abstract)
        }
        return SearchResult(status: .ok, query: question, reformulatedQueries: terms.queries,
                            papers: top.map { papers[place($0)] }, excludedRetractedCount: retracted)
    }
}

private typealias Lookup = Result<[PaperRecord], any Error>

private func lookup(_ papers: () async throws -> [PaperRecord]) async -> Lookup {
    do { return .success(try await papers()) } catch { return .failure(error) }
}

private enum Limits {
    /// Papers looked at for each question.
    static let pool = 20
    static let widePool = 50
    /// On-topic papers it takes to leave out the ones that only come close.
    static let enough = 4
    /// The most shown. A ceiling, not a target.
    static let results = 8
    /// Fewer than this counts as nothing found.
    static let fewestResults = 2
    static let lowestScore = 0.35
    static let lowestOverlap = 0.5
    /// How near the best result's score the others must be. This is what makes
    /// a thin question return three papers and not eight.
    static let shareOfBest = 0.72
}

private func rankablePaper(_ paper: PaperRecord, at index: Int, of count: Int, overlap: Double?,
                           overlapWeight: Double) -> RankablePaper {
    var (rank, pool) = paper.retrieval ?? (index, count)
    if let overlap {
        // Where the database put it, and whether it is about the question.
        // Out of 101, so that the rank is a percentage.
        let match = (1 - overlapWeight) * retrievalMatchScore(rank: rank, pool: pool) + overlapWeight * overlap
        (rank, pool) = (Int(((1 - match) * 100).rounded(.toNearestOrEven)), 101)
    }
    return RankablePaper(index: index, year: paper.year, studyType: paper.studyType,
                         citationCount: paper.citationCount, isPreprint: paper.isPreprint,
                         isRetracted: paper.isRetracted, retrievalRank: rank, retrievalPool: pool)
}

/// Drops papers that only made the list because there was room. Goes by the
/// overlap itself, not the blended match, or a well-placed paper about
/// something else would get through.
private func worthShowing(_ scored: [ScoredPaper], overlap: (ScoredPaper) -> Double) -> [ScoredPaper] {
    guard let best = scored.first else { return [] }
    let cutoff = best.score * Limits.shareOfBest
    return scored.filter {
        $0.score >= Limits.lowestScore && $0.score >= cutoff && overlap($0) >= Limits.lowestOverlap
    }
}

/// Some databases run an abstract's first heading into its text: "BackgroundThe
/// global market", "OBJECTIVE: To", "Background The".
private let leadingHeading =
    #"^\s*(?:Background|BACKGROUND|Introduction|INTRODUCTION|Objectives?|OBJECTIVES?|Aims?|AIMS?|"#
        + #"Purpose|PURPOSE|Context|CONTEXT|Importance|IMPORTANCE|Abstract|ABSTRACT)"#
        + #"(?:\s*[:.]\s*|\s+(?=[A-Z])|(?=[A-Z][a-z]))"#

func firstSentence(_ text: String?) -> String? {
    guard var text = text.filled else { return nil }
    if let heading = text.range(of: leadingHeading, options: .regularExpression), heading.upperBound < text.endIndex {
        text = String(text[heading.upperBound...])
    }
    let letters = Array(text.unicodeScalars)
    let end = letters.indices.dropLast().first { letters[$0] == "." && letters[$0 + 1] == " " } ?? letters.count
    let sentence = String(String.UnicodeScalarView(letters[..<end])).trimmed
    return sentence.unicodeScalars.count > 220 ? sentence.cut(to: 220) + "…" : sentence + "."
}

/// Answers and their papers from the last hour.
actor RecentSearches {
    private var answers = TimedCache<SearchResult>()
    private var papers = TimedCache<PaperRecord>()

    var questions: Set<String> { answers.keys }

    func answer(to question: String) -> SearchResult? { answers.value(for: question.normalizedQuery) }
    func paper(id: String) -> PaperRecord? { papers.value(for: id) }

    func keep(_ result: SearchResult, for question: String) {
        for paper in result.papers { papers.store(paper, for: paper.id) }
        answers.store(result, for: question.normalizedQuery)
    }
}
