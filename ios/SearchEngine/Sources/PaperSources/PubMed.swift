import Foundation
import SearchModels

/// PubMed, the main source. A search returns PMIDs, then a second request
/// fetches those articles.
///
/// Every request waits its turn. One question becomes three searches of two
/// requests each, and sent together they break NCBI's limit: the PMIDs arrive
/// and the articles are refused, which looks like the database being down.
struct PubMed {
    static let base = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils"

    let http: HTTPClient
    let pacer: RequestPacer

    func search(_ query: String, limit: Int) async throws -> [PaperRecord] {
        let data = try await get("esearch.fcgi", [
            ("db", "pubmed"), ("term", query), ("retmax", String(limit)),
            ("retmode", "json"), ("sort", "relevance"),
        ])
        return try await fetch(JSONValue(data)["esearchresult"]["idlist"].items.compactMap(\.identifier))
    }

    func fetch(_ pmids: [String]) async throws -> [PaperRecord] {
        guard !pmids.isEmpty else { return [] }
        return try Self.papers(in: await get("efetch.fcgi", [
            ("db", "pubmed"), ("id", pmids.joined(separator: ",")), ("retmode", "xml"),
        ]))
    }

    private func get(_ path: String, _ query: [(String, String)]) async throws -> Data {
        let attempts = 3
        for attempt in 1... {
            try await pacer.waitForTurn()
            let (data, response) = try await http.get("\(Self.base)/\(path)", query)
            if response.statusCode == 429, attempt < attempts {
                try await Task.sleep(for: Self.wait(
                    retryAfter: response.value(forHTTPHeaderField: "Retry-After"),
                    attempt: attempt, interval: pacer.interval))
                continue
            }
            try response.requireSuccess()
            return data
        }
        throw PaperSourceError.status(429)
    }

    /// As long as NCBI asks for, or a little longer each time, within reason.
    static func wait(retryAfter: String?, attempt: Int, interval: Duration) -> Duration {
        let asked = retryAfter.flatMap { Double($0.trimmed) } ?? 0
        let wait = asked.isFinite ? Duration.seconds(min(max(asked, 0), 5)) : .zero
        return min(max(wait, interval * (attempt + 1)), .seconds(5))
    }

    static func papers(in xml: Data) throws -> [PaperRecord] {
        try XMLNode.parse(xml).all("PubmedArticle").map(paper)
    }

    private static func paper(_ article: XMLNode) -> PaperRecord {
        let pmid = article.first("PMID")?.text ?? ""
        let title = article.first("ArticleTitle")?.allText.trimmed ?? ""
        let abstract = article.all("Abstract", "AbstractText")
            .map(\.allText.trimmed).joined(separator: " ").trimmed.nonEmpty
        let year = (article.first("JournalIssue", "PubDate", "Year")?.text).nonEmpty
            ?? article.first("ArticleDate", "Year")?.text

        let authors = article.all("AuthorList", "Author").prefix(12).compactMap { author -> String? in
            // A group has a collective name instead, and is left out.
            guard let last = (author.children("LastName").first?.text).nonEmpty else { return nil }
            guard let fore = (author.children("ForeName").first?.text).nonEmpty else { return last }
            return "\(fore) \(last)"
        }

        // The article's own ids only: each entry in its reference list has an
        // ArticleIdList too, and taking those links the wrong paper.
        let doi = article.children("PubmedData")
            .flatMap { $0.children("ArticleIdList") }
            .flatMap { $0.children("ArticleId") }
            .last { $0.attributes["IdType"] == "doi" }?
            .text.lowercased().trimmed.nonEmpty

        let types = article.all("PublicationTypeList", "PublicationType").map(\.text)
        // Both the retracted paper and the notice retracting it.
        let isRetracted = types.contains {
            ["retracted publication", "retraction of publication"].contains($0.lowercased())
        }

        return PaperRecord(
            id: "pmid:\(pmid)", title: title.cut(to: longestAbstract), authors: authors,
            journal: article.first("Journal", "Title")?.text,
            year: year.flatMap { Int($0) }, doi: doi, pmid: pmid,
            url: "https://pubmed.ncbi.nlm.nih.gov/\(pmid)/",
            abstract: abstract?.cut(to: longestAbstract),
            studyType: classifyStudy(title: title, abstract: abstract ?? "", publicationTypes: types),
            scoreComponents: isRetracted ? ["pubmed_retracted": 1] : [:])
    }
}
