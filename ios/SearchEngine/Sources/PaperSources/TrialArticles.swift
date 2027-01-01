import Foundation
import SearchModels

/// A PubMed article with what it takes to tell a trial from a review.
public struct TrialArticle: Equatable, Sendable {
    public struct Section: Equatable, Sendable {
        /// The heading, such as "METHODS". Empty when there is none.
        public var label: String
        public var text: String
        public init(label: String = "", text: String) {
            self.label = label
            self.text = text
        }
    }

    public var pmid: String
    public var title: String
    public var journal: String?
    public var year: Int?
    public var doi: String?
    public var pmcid: String?
    /// PubMed's own labels, such as "Randomized Controlled Trial".
    public var publicationTypes: [String]
    public var sections: [Section]
    public var isOnlyAnimals: Bool

    public init(pmid: String, title: String, journal: String? = nil, year: Int? = nil, doi: String? = nil,
                pmcid: String? = nil, publicationTypes: [String] = [], sections: [Section] = [],
                isOnlyAnimals: Bool = false) {
        self.pmid = pmid
        self.title = title
        self.journal = journal
        self.year = year
        self.doi = doi
        self.pmcid = pmcid
        self.publicationTypes = publicationTypes
        self.sections = sections
        self.isOnlyAnimals = isOnlyAnimals
    }
}

extension LiveDatabases {
    /// The closest matches, and how many PubMed has in all.
    public func pubMedIDs(_ query: String, limit: Int) async throws -> (ids: [String], total: Int) {
        try await PubMed(http: http, pacer: pubMedPacer).matches(for: query, limit: limit)
    }

    /// Everything these papers cite, as far as PubMed knows.
    public func pubMedReferences(of pmids: [String]) async throws -> [String] {
        try await PubMed(http: http, pacer: pubMedPacer).references(of: pmids)
    }

    public func trialArticles(_ pmids: [String]) async throws -> [TrialArticle] {
        try await PubMed(http: http, pacer: pubMedPacer).trialArticles(pmids)
    }
}

extension PubMed {
    func matches(for query: String, limit: Int) async throws -> (ids: [String], total: Int) {
        let result = try JSONValue(await get("esearch.fcgi", [
            ("db", "pubmed"), ("term", query), ("retmax", String(limit)),
            ("retmode", "json"), ("sort", "relevance"),
        ]))["esearchresult"]
        let ids = result["idlist"].items.compactMap(\.identifier)
        // When its search breaks, PubMed still answers "OK", with an error where
        // the count should be. That isn't the same as finding nothing.
        guard let count = result["count"].identifier, count == "0" || !ids.isEmpty else { throw PaperSourceError.unreadable }
        return (ids, result["count"].identifier.flatMap { Int($0) } ?? ids.count)
    }

    func references(of pmids: [String]) async throws -> [String] {
        guard !pmids.isEmpty else { return [] }
        let answer = try JSONValue(await get("elink.fcgi", [
            ("dbfrom", "pubmed"), ("db", "pubmed"), ("linkname", "pubmed_pubmed_refs"),
            ("id", pmids.joined(separator: ",")), ("retmode", "json"),
        ]))
        return answer["linksets"].items
            .flatMap { $0["linksetdbs"].items }
            .flatMap { $0["links"].items.compactMap(\.identifier) }
    }

    func trialArticles(_ pmids: [String]) async throws -> [TrialArticle] {
        guard !pmids.isEmpty else { return [] }
        return try Self.trialArticles(in: await get("efetch.fcgi", [
            ("db", "pubmed"), ("id", pmids.joined(separator: ",")), ("retmode", "xml"),
        ]))
    }

    /// Steps down one level at a time. Searching at any depth would read every
    /// article's long reference list again for each field.
    static func trialArticles(in xml: Data) throws -> [TrialArticle] {
        try XMLNode.parse(xml).children("PubmedArticle").compactMap { entry in
            guard let citation = entry.children("MedlineCitation").first,
                  let pmid = citation.children("PMID").first?.text.nonEmpty,
                  let article = citation.children("Article").first else { return nil }
            let journal = article.children("Journal").first
            let issued = journal?.children("JournalIssue").first?.children("PubDate").first
            // Some issues are dated "1998 Dec-1999 Jan" in one field.
            let year = issued?.children("Year").first?.text
                ?? issued?.children("MedlineDate").first?.text.cut(to: 4)
                ?? article.children("ArticleDate").first?.children("Year").first?.text
            let ids = entry.children("PubmedData").flatMap { $0.children("ArticleIdList") }
                .flatMap { $0.children("ArticleId") }
            func id(_ kind: String) -> String? {
                (ids.last { $0.attributes["IdType"] == kind }?.text.trimmed).nonEmpty
            }
            let subjects = citation.children("MeshHeadingList").flatMap { $0.children("MeshHeading") }
                .compactMap { $0.children("DescriptorName").first?.text }
            return TrialArticle(
                pmid: pmid,
                title: cleanedText(article.children("ArticleTitle").first?.allText ?? ""),
                journal: (journal?.children("Title").first?.text).nonEmpty,
                year: year.flatMap { Int($0) }, doi: id("doi")?.lowercased(), pmcid: id("pmc"),
                publicationTypes: article.children("PublicationTypeList")
                    .flatMap { $0.children("PublicationType") }.map(\.text),
                sections: article.children("Abstract").flatMap { $0.children("AbstractText") }.map {
                    .init(label: $0.attributes["Label"] ?? $0.attributes["NlmCategory"] ?? "",
                          text: cleanedText($0.allText).cut(to: longestAbstract))
                },
                isOnlyAnimals: subjects.contains("Animals") && !subjects.contains("Humans"))
        }
    }
}
