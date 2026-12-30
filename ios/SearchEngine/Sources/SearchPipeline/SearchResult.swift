import Foundation
import SearchModels

/// The answer to a question. Encodes to the same JSON the server sends, so the
/// app's own `SearchResponse` can be decoded from either.
public struct SearchResult: Encodable, Equatable, Sendable {
    public enum Status: String, Encodable, Sendable {
        case ok
        case noResults = "no_results"
    }

    /// Somewhere else to look, shown when nothing was found.
    public struct Suggestion: Encodable, Equatable, Sendable {
        public var label: String
        public var url: String
    }

    public var status: Status
    public var query: String
    public var reformulatedQueries: [String]
    public var papers: [PaperRecord] = []
    public var excludedRetractedCount: Int
    // Only when nothing was found:
    public var message: String?
    public var suggestions: [Suggestion] = []
    public var broadenedQuery: String?

    enum CodingKeys: String, CodingKey {
        case status, query, papers, message, suggestions
        case reformulatedQueries = "reformulated_queries"
        case excludedRetractedCount = "excluded_retracted_count"
        case broadenedQuery = "broadened_query"
    }

    /// Written out so empty fields are sent as null, which Swift would skip.
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(status, forKey: .status)
        try values.encode(query, forKey: .query)
        try values.encode(reformulatedQueries, forKey: .reformulatedQueries)
        try values.encode(papers.map(SentPaper.init), forKey: .papers)
        try values.encode(excludedRetractedCount, forKey: .excludedRetractedCount)
        try values.encode(message, forKey: .message)
        try values.encode(suggestions, forKey: .suggestions)
        try values.encode(broadenedQuery, forKey: .broadenedQuery)
    }

    /// Points to trusted places to look, never to weaker sources as if they
    /// were results.
    static func nothingFound(_ question: String, terms: SearchTerms, retracted: Int) -> SearchResult {
        let topic = (terms.broadened.isEmpty ? question : terms.broadened).encodedForQuery
        return SearchResult(
            status: .noResults,
            query: question,
            reformulatedQueries: terms.queries,
            excludedRetractedCount: retracted,
            message: "No strong peer-reviewed research found on this specific "
                + "question. The sources below are not peer-reviewed search "
                + "results, but they are good places to start.",
            suggestions: [
                Suggestion(label: "Search WHO guidance",
                           url: "https://www.who.int/home/search?indexCatalogue=genericsearchindex1&searchQuery=\(topic)"),
                Suggestion(label: "Search NIH / MedlinePlus",
                           url: "https://medlineplus.gov/search/?query=\(topic)"),
                Suggestion(label: "Search CDC",
                           url: "https://search.cdc.gov/search/?query=\(topic)"),
                Suggestion(label: "Broader systematic reviews (PubMed)",
                           url: "https://pubmed.ncbi.nlm.nih.gov/?term=\(topic)&filter=pubt.systematicreview"),
            ],
            broadenedQuery: terms.broadened.isEmpty ? nil : terms.broadened)
    }
}

/// A paper with its empty fields sent as null, like the rest.
private struct SentPaper: Encodable {
    let paper: PaperRecord

    enum CodingKeys: String, CodingKey {
        case journal, year, doi, pmid, url, abstract, tldr
        case citationCount = "citation_count"
        case openAccessURL = "open_access_url"
        case openAccessPDFURL = "open_access_pdf_url"
        case relevanceBlurb = "relevance_blurb"
    }

    func encode(to encoder: any Encoder) throws {
        try paper.encode(to: encoder)
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(paper.journal, forKey: .journal)
        try values.encode(paper.year, forKey: .year)
        try values.encode(paper.doi, forKey: .doi)
        try values.encode(paper.pmid, forKey: .pmid)
        try values.encode(paper.url, forKey: .url)
        try values.encode(paper.abstract, forKey: .abstract)
        try values.encode(paper.tldr, forKey: .tldr)
        try values.encode(paper.citationCount, forKey: .citationCount)
        try values.encode(paper.openAccessURL, forKey: .openAccessURL)
        try values.encode(paper.openAccessPDFURL, forKey: .openAccessPDFURL)
        try values.encode(paper.relevanceBlurb, forKey: .relevanceBlurb)
    }
}

extension String {
    /// Safe inside a web address, with "+" for spaces.
    var encodedForQuery: String {
        utf8.map { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"), UInt8(ascii: "."),
                 UInt8(ascii: "-"), UInt8(ascii: "~"):
                String(Unicode.Scalar(byte))
            case UInt8(ascii: " "): "+"
            default: String(format: "%%%02X", Int(byte))
            }
        }.joined()
    }
}
