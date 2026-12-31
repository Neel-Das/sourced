import SearchModels
@testable import SearchPipeline

struct Failure: Error {}

/// Databases that give scripted answers and note what they were asked.
/// Nil means the lookup fails.
actor ScriptedDatabases: PaperDatabases {
    /// By query, with "*" for any other.
    var pubMed: [String: [PaperRecord]?]
    var openAlex: [String: [PaperRecord]?]
    var semanticScholar: [PaperRecord]?
    var citations: [String: CitationInfo]?
    var abstracts: [String: AbstractInfo]?
    var byPMID: [PaperRecord]?
    var freeCopies: [String: OpenAccessInfo]
    let failure: any Error
    private(set) var calls: [String] = []

    init(pubMed: [String: [PaperRecord]?] = ["*": []], openAlex: [String: [PaperRecord]?] = ["*": []],
         semanticScholar: [PaperRecord]? = [], citations: [String: CitationInfo]? = [:],
         abstracts: [String: AbstractInfo]? = [:], byPMID: [PaperRecord]? = [],
         freeCopies: [String: OpenAccessInfo] = [:], failure: any Error = Failure()) {
        self.pubMed = pubMed
        self.openAlex = openAlex
        self.semanticScholar = semanticScholar
        self.citations = citations
        self.abstracts = abstracts
        self.byPMID = byPMID
        self.freeCopies = freeCopies
        self.failure = failure
    }

    func setPubMed(_ papers: [PaperRecord]?) { pubMed = ["*": papers] }

    private func answer<Value>(_ call: String, _ value: Value?) throws -> Value {
        calls.append(call)
        guard let value else { throw failure }
        return value
    }

    func pubMed(_ query: String, limit: Int) throws -> [PaperRecord] {
        try answer("pubmed \(limit) \(query)", pubMed[query] ?? pubMed["*"] ?? nil)
    }
    func pubMed(pmids: [String]) throws -> [PaperRecord] {
        try answer("pmids " + pmids.joined(separator: " "), byPMID)
    }
    func openAlex(_ query: String, limit: Int) throws -> [PaperRecord] {
        try answer("openalex \(limit) \(query)", openAlex[query] ?? openAlex["*"] ?? nil)
    }
    func openAlexCitations(dois: [String]) throws -> [String: CitationInfo] {
        try answer("citations " + dois.joined(separator: " "), citations)
    }
    func semanticScholar(_ query: String, limit: Int) throws -> [PaperRecord] {
        try answer("s2 \(limit) \(query)", semanticScholar)
    }
    func semanticScholarAbstracts(dois: [String]) throws -> [String: AbstractInfo] {
        try answer("abstracts " + dois.joined(separator: " "), abstracts)
    }
    func unpaywall(doi: String) -> OpenAccessInfo? {
        calls.append("unpaywall " + doi)
        return freeCopies[doi]
    }
}

struct ScriptedWriter: SearchTermWriter {
    /// Nil fails, like a model that can't be reached.
    var answer: SearchTerms?

    func terms(for question: String) throws -> SearchTerms {
        guard let answer else { throw Failure() }
        return answer
    }
}
