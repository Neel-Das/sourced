import SearchModels

/// The working notes kept in a paper's `scoreComponents` until it is ranked.
enum Flag {
    static let rank = "_rank"
    static let pool = "_pool"
    static let pubMedRetracted = "pubmed_retracted"
    static let openAlexRetracted = "oa_retracted"
}

extension PaperRecord {
    /// Place in the database's own results, if it came from a search.
    var retrieval: (rank: Int, pool: Int)? {
        guard let rank = scoreComponents[Flag.rank], let pool = scoreComponents[Flag.pool] else { return nil }
        return (Int(rank), Int(pool))
    }

    var isRetracted: Bool {
        [Flag.pubMedRetracted, Flag.openAlexRetracted].contains { scoreComponents[$0, default: 0] != 0 }
    }

    private var retrievalMatch: Double {
        retrieval.map { retrievalMatchScore(rank: $0.rank, pool: $0.pool) } ?? 0
    }

    /// Papers with the same key are the same paper. In bytes, because Swift
    /// calls two spellings of "é" equal and the server does not.
    fileprivate var mergeKey: [UInt8] {
        let key = if let doi = doi.filled { "doi:" + doi }
        else if let pmid = pmid.filled { "pmid:" + pmid }
        else { "title:" + title.normalizedQuery.cut(to: 120) }
        return [UInt8](key.utf8)
    }

    /// One record from two. PubMed's wins, and the other fills its gaps.
    fileprivate func merged(with other: PaperRecord) -> PaperRecord {
        let (main, spare) = pmid.filled != nil ? (self, other) : (other, self)

        // Retraction flags must survive, and so must the better of the two
        // places. Kept out of 101 so that the place is a percentage.
        var notes = spare.scoreComponents.merging(main.scoreComponents) { _, kept in kept }
        notes[Flag.rank] = (1 - max(retrievalMatch, other.retrievalMatch)) * 100
        notes[Flag.pool] = 101

        // Built anew so the text is cleaned again, as the server does.
        var merged = PaperRecord(
            id: main.id.isEmpty ? spare.id : main.id,
            title: main.title.isEmpty ? spare.title : main.title,
            authors: main.authors.isEmpty ? spare.authors : main.authors,
            journal: main.journal.filled ?? spare.journal.filled ?? main.journal,
            year: main.year.counted ?? spare.year ?? main.year,
            doi: main.doi.filled ?? spare.doi.filled ?? main.doi,
            pmid: main.pmid.filled ?? spare.pmid.filled ?? main.pmid,
            url: main.url.filled ?? spare.url.filled ?? main.url,
            abstract: main.abstract.filled ?? spare.abstract.filled ?? main.abstract,
            studyType: main.studyType == .unknown ? spare.studyType : main.studyType,
            isPreprint: main.isPreprint || spare.isPreprint,
            // A count of 0 gives way too: often it only means not counted yet.
            citationCount: main.citationCount.counted ?? spare.citationCount ?? main.citationCount,
            openAccess: main.openAccess || spare.openAccess,
            openAccessURL: main.openAccessURL.filled ?? spare.openAccessURL.filled ?? main.openAccessURL,
            openAccessPDFURL: main.openAccessPDFURL.filled ?? spare.openAccessPDFURL.filled ?? main.openAccessPDFURL,
            tldr: main.tldr.filled ?? spare.tldr.filled ?? main.tldr,
            score: main.score == 0 ? spare.score : main.score,
            scoreComponents: notes,
            rankingExplanations: main.rankingExplanations.isEmpty ? spare.rankingExplanations : main.rankingExplanations,
            relevanceBlurb: main.relevanceBlurb.filled ?? spare.relevanceBlurb.filled ?? main.relevanceBlurb)
        merged.subjects = main.subjects.isEmpty ? spare.subjects : main.subjects
        merged.mainSubjects = main.mainSubjects.isEmpty ? spare.mainSubjects : main.mainSubjects
        return merged
    }
}

private extension Int? {
    var counted: Int? { self == 0 ? nil : self }
}

extension [PaperRecord] {
    /// Each paper once, in the order first seen.
    var withoutDuplicates: [PaperRecord] {
        var places: [[UInt8]: Int] = [:]
        var papers: [PaperRecord] = []
        for paper in self {
            // The key a paper came in under stays, whatever merging fills in.
            let key = paper.mergeKey
            if let place = places[key] {
                papers[place] = papers[place].merged(with: paper)
            } else {
                places[key] = papers.count
                papers.append(paper)
            }
        }
        return papers
    }

    /// Notes each paper's place in its own database's order. The lists are
    /// joined later, and a place in the joined list says nothing about relevance.
    var withRetrievalRanks: [PaperRecord] {
        enumerated().map { index, paper in
            var paper = paper
            paper.scoreComponents[Flag.rank] = Double(index)
            paper.scoreComponents[Flag.pool] = Double(count)
            return paper
        }
    }
}
