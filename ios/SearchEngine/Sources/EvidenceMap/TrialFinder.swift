import Foundation
import PaperSources

/// What the finder asks of PubMed, so tests can answer instead.
protocol TrialLibrary: Sendable {
    func pubMedIDs(_ query: String, limit: Int) async throws -> (ids: [String], total: Int)
    func pubMedReferences(of pmids: [String]) async throws -> [String]
    func trialArticles(_ pmids: [String]) async throws -> [TrialArticle]
}

extension LiveDatabases: TrialLibrary {}

/// Gathers every trial on a topic: PubMed's own matches, and whatever the
/// topic's meta-analyses cite, which finds trials a search misses.
public struct TrialFinder: Sendable {
    static let mostTrials = 300
    static let mostReviews = 15
    static let mostReferences = 900
    static let batch = 200

    private let library: any TrialLibrary
    var retryPause = Duration.seconds(1.5)

    public init(databases: LiveDatabases = LiveDatabases()) { library = databases }
    init(library: any TrialLibrary) { self.library = library }

    /// `isPartial` is true when PubMed had more than were fetched, or part of
    /// the search failed.
    public func find(_ topic: EvidenceTopic) async throws -> (trials: [Trial], isPartial: Bool) {
        let subject = Self.query(topic.treatmentWords) + " AND " + Self.query(topic.outcomeWords)
        async let matching = patiently { try await library.pubMedIDs(subject + " AND randomized controlled trial[pt]", limit: Self.mostTrials) }
        async let cited = references(subject)
        let found = try await matching
        let references = try await cited
        var isPartial = found.total > found.ids.count || references == nil

        var seen = Set(found.ids)
        let extra = (references ?? []).filter { seen.insert($0).inserted }
        if extra.count > Self.mostReferences { isPartial = true }
        let ids = found.ids + extra.prefix(Self.mostReferences)
        let (articles, allArrived) = try await articles(ids)
        return (articles.compactMap { Self.trial($0, on: topic) }, isPartial || !allArrived)
    }

    /// Nil when PubMed couldn't say. The search alone is still worth having.
    private func references(_ subject: String) async throws -> [String]? {
        do {
            let reviews = try await patiently { try await library.pubMedIDs(subject + " AND meta-analysis[pt]", limit: Self.mostReviews) }
            return reviews.ids.isEmpty ? [] : try await library.pubMedReferences(of: reviews.ids)
        } catch {
            try Task.checkCancellation()
            return nil
        }
    }

    /// PubMed turns requests away when it is busy, and a moment later doesn't.
    private func patiently<Answer: Sendable>(_ ask: @Sendable () async throws -> Answer) async throws -> Answer {
        for _ in 0..<3 {
            do { return try await ask() } catch { try await Task.sleep(for: retryPause) }
        }
        return try await ask()
    }

    /// In the order asked. Losing a later batch leaves a gap; losing the first throws.
    private func articles(_ ids: [String]) async throws -> ([TrialArticle], allArrived: Bool) {
        let batches = stride(from: 0, to: ids.count, by: Self.batch).map { Array(ids[$0..<min($0 + Self.batch, ids.count)]) }
        let results = await withTaskGroup(of: (Int, Result<[TrialArticle], any Error>).self) { group in
            for (index, batch) in batches.enumerated() {
                group.addTask {
                    do { return (index, .success(try await patiently { try await library.trialArticles(batch) })) }
                    catch { return (index, .failure(error)) }
                }
            }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        try Task.checkCancellation()
        let arrived = batches.indices.compactMap { try? results[$0]?.get() }
        // The first batch is the best matches. A page without them would look whole and mislead.
        if let first = results[0] { _ = try first.get() }
        return (arrived.flatMap { $0 }, arrived.count == batches.count)
    }

    static func query(_ words: [String]) -> String {
        "(" + words.map { "\"\($0.replacingOccurrences(of: "\"", with: ""))\"[tiab]" }.joined(separator: " OR ") + ")"
    }

    /// The article as a trial, or nil when it isn't one or is off topic.
    static func trial(_ article: TrialArticle, on topic: EvidenceTopic) -> Trial? {
        let title = plainText(article.title)
        let text = title + " " + plainText(article.sections.map(\.text).joined(separator: " "))
        let types = article.publicationTypes.map { $0.lowercased() }
        let isTrial = types.contains("randomized controlled trial") || text.has(#"randomi[sz]ed|placebo|cross-?over"#)
        let isOther = types.contains { $0.has("review|meta-analysis|retract|protocol|erratum|comment|letter|editorial|guideline") }
            || title.has(#"systematic review|meta-analy|protocol\b|rationale and design|^retract|\b(?:rats?|mice|mouse)\b"#)
        guard isTrial, !isOther, !article.isOnlyAnimals,
              title.has(matcher(topic.treatmentWords)), text.has(matcher(topic.outcomeWords)) else { return nil }

        var all: [String] = [], aboutTheTrial: [String] = []
        for section in article.sections {
            var label = section.label.lowercased()
            for sentence in sentences(in: section.text) {
                // Some abstracts have their headings typed into the text.
                var sentence = sentence
                if let heading = sentence.range(of: heading, options: .regularExpression) {
                    label = sentence[heading].lowercased()
                    sentence.removeSubrange(heading)
                }
                if sentence.isEmpty { continue }
                all.append(sentence)
                if !label.has("background|introduction|objective|aim|purpose|context|importance") { aboutTheTrial.append(sentence) }
            }
        }
        return Trial(id: article.pmid, title: article.title, journal: article.journal, year: article.year, doi: article.doi,
                     pmcid: article.pmcid, sentences: all, participants: participants(in: aboutTheTrial))
    }

    private static let heading = #"^(?:BACKGROUND|INTRODUCTION|OBJECTIVES?|AIMS?|PURPOSE|CONTEXT|IMPORTANCE|DESIGN|SETTING|PARTICIPANTS|SUBJECTS|PATIENTS|INTERVENTIONS?|MATERIALS? AND METHODS|PATIENTS AND METHODS|METHODS?|MEASUREMENTS|MAIN OUTCOME MEASURES?|RESULTS?|FINDINGS|CONCLUSIONS?|Background|Introduction|Objectives?|Aims?|Purpose|Methods|Results|Conclusions?)(?: ?[:.] ?)"#
}
