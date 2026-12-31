import Foundation

/// What to look up for a question, whoever worked it out.
public struct SearchTerms: Codable, Equatable, Sendable {
    /// Database queries, best first. Never empty.
    public var queries: [String]
    /// A wider question to offer when nothing is found, or "".
    public var broadened: String
    /// The things the question is about, each with every name papers use for it.
    public var concepts: [[String]]

    public init(queries: [String], broadened: String, concepts: [[String]]) {
        self.queries = queries
        self.broadened = broadened
        self.concepts = concepts
    }
}

public struct CitationInfo: Equatable, Sendable {
    public var citationCount: Int?
    public var isRetracted: Bool
    public var openAccess: Bool
    public var openAccessURL: String?

    public init(citationCount: Int?, isRetracted: Bool, openAccess: Bool, openAccessURL: String?) {
        self.citationCount = citationCount
        self.isRetracted = isRetracted
        self.openAccess = openAccess
        self.openAccessURL = openAccessURL
    }
}

public struct AbstractInfo: Equatable, Sendable {
    public var abstract: String?
    public var tldr: String?

    public init(abstract: String?, tldr: String?) {
        self.abstract = abstract
        self.tldr = tldr
    }
}

public struct OpenAccessInfo: Equatable, Sendable {
    public var isOpen: Bool
    public var url: String?
    public var pdfURL: String?

    public init(isOpen: Bool, url: String?, pdfURL: String?) {
        self.isOpen = isOpen
        self.url = url
        self.pdfURL = pdfURL
    }
}

/// The research databases, as the search pipeline sees them. `PaperSources`
/// has the real ones; tests hand in recorded answers.
public protocol PaperDatabases: Sendable {
    /// What PubMed takes these words to mean. Empty when it can't say.
    func meanings(of words: String) async throws -> [WordMeaning]
    func pubMed(_ query: String, limit: Int) async throws -> [PaperRecord]
    /// Several searches together, answered in order.
    func pubMed(_ queries: [String], limit: Int) async throws -> [[PaperRecord]]
    func pubMed(pmids: [String]) async throws -> [PaperRecord]
    func openAlex(_ query: String, limit: Int) async throws -> [PaperRecord]
    /// Keyed by lowercase DOI.
    func openAlexCitations(dois: [String]) async throws -> [String: CitationInfo]
    func semanticScholar(_ query: String, limit: Int) async throws -> [PaperRecord]
    /// Keyed by the DOI asked for.
    func semanticScholarAbstracts(dois: [String]) async throws -> [String: AbstractInfo]
    func unpaywall(doi: String) async -> OpenAccessInfo?
}

public extension PaperDatabases {
    func meanings(of words: String) async throws -> [WordMeaning] { [] }

    func pubMed(_ queries: [String], limit: Int) async throws -> [[PaperRecord]] {
        var answers: [[PaperRecord]] = []
        for query in queries { answers.append(try await pubMed(query, limit: limit)) }
        return answers
    }
}
