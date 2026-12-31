import Foundation
import SearchModels

/// Who Unpaywall can write to about the app's traffic. This is the
/// developer's address, never the reader's, and no other database gets it.
public struct SourceContact: Sendable, Equatable {
    /// Unpaywall refuses requests without one, so with none set it isn't asked.
    public var email: String?

    public init(email: String? = nil) {
        let email = email?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.email = email.nonEmpty
    }
}

/// The real research databases, asked directly from the phone. None of them
/// needs a key.
public struct LiveDatabases: PaperDatabases {
    let http: HTTPClient
    let contact: SourceContact
    let pubMedPacer: RequestPacer

    public init(session: URLSession = .paperSources, contact: SourceContact = SourceContact()) {
        self.init(session: session, contact: contact, pubMedPacer: .pubMed)
    }

    /// Tests bring their own pacer, so they don't wait on the shared one.
    init(session: URLSession, contact: SourceContact, pubMedPacer: RequestPacer) {
        self.http = HTTPClient(session: session, timeout: 20)
        self.contact = contact
        self.pubMedPacer = pubMedPacer
    }

    public func meanings(of words: String) async throws -> [WordMeaning] {
        try await PubMed(http: http, pacer: pubMedPacer).meanings(of: words)
    }

    public func pubMed(_ queries: [String], limit: Int) async throws -> [[PaperRecord]] {
        try await PubMed(http: http, pacer: pubMedPacer).search(queries, limit: limit)
    }

    public func pubMed(_ query: String, limit: Int) async throws -> [PaperRecord] {
        try await PubMed(http: http, pacer: pubMedPacer).search(query, limit: limit)
    }

    public func pubMed(pmids: [String]) async throws -> [PaperRecord] {
        try await PubMed(http: http, pacer: pubMedPacer).fetch(pmids)
    }

    public func openAlex(_ query: String, limit: Int) async throws -> [PaperRecord] {
        try await OpenAlex(http: http).search(query, limit: limit)
    }

    public func openAlexCitations(dois: [String]) async throws -> [String: CitationInfo] {
        try await OpenAlex(http: http).citations(dois: dois)
    }

    public func semanticScholar(_ query: String, limit: Int) async throws -> [PaperRecord] {
        try await SemanticScholar(http: http).search(query, limit: limit)
    }

    public func semanticScholarAbstracts(dois: [String]) async throws -> [String: AbstractInfo] {
        try await SemanticScholar(http: http).abstracts(dois: dois)
    }

    public func unpaywall(doi: String) async -> OpenAccessInfo? {
        await Unpaywall(http: http, contact: contact).check(doi: doi)
    }
}
