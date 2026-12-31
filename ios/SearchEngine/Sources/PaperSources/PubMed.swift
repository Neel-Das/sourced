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
        try await fetch(ids(for: query, limit: limit))
    }

    /// Several searches for one download, since each request waits its turn.
    func search(_ queries: [String], limit: Int) async throws -> [[PaperRecord]] {
        let found = try await withThrowingTaskGroup(of: (Int, [String]).self) { group in
            for (index, query) in queries.enumerated() {
                group.addTask { (index, try await ids(for: query, limit: limit)) }
            }
            return try await group.reduce(into: [[String]](repeating: [], count: queries.count)) { $0[$1.0] = $1.1 }
        }
        var seen = Set<String>()
        let papers = try await fetch(found.flatMap { $0 }.filter { seen.insert($0).inserted })
        let byPMID = Dictionary(papers.compactMap { paper in paper.pmid.map { ($0, paper) } }) { first, _ in first }
        return found.map { $0.compactMap { byPMID[$0] } }
    }

    private func ids(for query: String, limit: Int) async throws -> [String] {
        let data = try await get("esearch.fcgi", [
            ("db", "pubmed"), ("term", query), ("retmax", String(limit)),
            ("retmode", "json"), ("sort", "relevance"),
        ])
        return try JSONValue(data)["esearchresult"]["idlist"].items.compactMap(\.identifier)
    }

    /// PubMed explains how it read a search. Asking for no papers gets just that.
    func meanings(of words: String) async throws -> [WordMeaning] {
        let data = try await get("esearch.fcgi", [
            ("db", "pubmed"), ("term", words), ("retmax", "0"), ("retmode", "json"),
        ])
        return try JSONValue(data)["esearchresult"]["translationset"].items.compactMap { item in
            guard let words = item["from"].string, let names = item["to"].string else { return nil }
            return Self.meaning(of: words, names)
        }
    }

    /// Reads `"alopecia"[MeSH Terms] OR ("hair"[All Fields] AND "loss"[All Fields])`.
    static func meaning(of words: String, _ translation: String) -> WordMeaning {
        // Words that only count together aren't names on their own.
        let alternatives = translation.replacingOccurrences(of: #"\([^()]*\)"#, with: "", options: .regularExpression)
        var names = [words.lowercased()], headings: [String] = []
        for match in alternatives.matches(of: /"([^"]+)"\[([^\]]+)\]/) {
            let name = match.1.lowercased()
            if match.2 == "MeSH Terms" || match.2 == "Supplementary Concept" { headings.append(name) }
            if !names.contains(name) { names.append(name) }
        }
        return WordMeaning(words: words.lowercased(), names: names, headings: headings)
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

        var paper = PaperRecord(
            id: "pmid:\(pmid)", title: title.cut(to: longestAbstract), authors: authors,
            journal: article.first("Journal", "Title")?.text,
            year: year.flatMap { Int($0) }, doi: doi, pmid: pmid,
            url: "https://pubmed.ncbi.nlm.nih.gov/\(pmid)/",
            abstract: abstract?.cut(to: longestAbstract),
            studyType: classifyStudy(title: title, abstract: abstract ?? "", publicationTypes: types),
            scoreComponents: isRetracted ? ["pubmed_retracted": 1] : [:])
        for heading in article.all("MeshHeadingList", "MeshHeading") {
            guard let name = heading.children("DescriptorName").first else { continue }
            paper.subjects.append(name.text)
            if heading.children.contains(where: { $0.attributes["MajorTopicYN"] == "Y" }) { paper.mainSubjects.append(name.text) }
        }
        // An abstract can sound like a study of people when it was on rats.
        if paper.subjects.contains("Animals"), !paper.subjects.contains("Humans") { paper.studyType = .animal }
        // Newer substances have no heading of their own.
        paper.subjects += article.all("ChemicalList", "Chemical").compactMap { $0.children("NameOfSubstance").first?.text }
        return paper
    }
}
