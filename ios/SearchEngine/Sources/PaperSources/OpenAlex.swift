import Foundation
import SearchModels

/// OpenAlex: more papers, plus citation counts and retraction flags for the
/// ones PubMed found.
struct OpenAlex {
    static let base = "https://api.openalex.org"

    let http: HTTPClient
    let contact: SourceContact

    func search(_ query: String, limit: Int) async throws -> [PaperRecord] {
        try await works([
            ("search", query), ("per-page", String(limit)),
            ("filter", "type:article|review|preprint"),
        ]).map(Self.paper)
    }

    func citations(dois: [String]) async throws -> [String: CitationInfo] {
        var found: [String: CitationInfo] = [:]
        // OpenAlex takes up to 50 at a time.
        for start in stride(from: 0, to: dois.count, by: 50) {
            let some = dois[start..<min(start + 50, dois.count)]
            let works = try await works([
                ("filter", "doi:" + some.joined(separator: "|")), ("per-page", "50"),
            ])
            found.merge(Self.citations(in: works)) { _, later in later }
        }
        return found
    }

    private func works(_ query: [(String, String)]) async throws -> [JSONValue] {
        let mailto = contact.email.map { [("mailto", $0)] } ?? []
        let (data, response) = try await http.get("\(Self.base)/works", query + mailto)
        try response.requireSuccess()
        return try JSONValue(data)["results"].items
    }

    static func citations(in works: [JSONValue]) -> [String: CitationInfo] {
        var found: [String: CitationInfo] = [:]
        for work in works {
            guard let doi = doi(of: work) else { continue }
            found[doi] = CitationInfo(
                citationCount: work["cited_by_count"].int,
                isRetracted: work["is_retracted"].isTrue,
                openAccess: work["open_access"]["is_oa"].isTrue,
                openAccessURL: work["open_access"]["oa_url"].string)
        }
        return found
    }

    static func paper(_ work: JSONValue) -> PaperRecord {
        let title = work["title"].string.nonEmpty ?? work["display_name"].string ?? ""
        let abstract = abstract(from: work["abstract_inverted_index"])
        let source = work["primary_location"]["source"]
        let pmid = work["ids"]["pmid"].string.nonEmpty.map { link in
            String(link.reversed().drop { $0 == "/" }.reversed()).lastPathPart
        }
        return PaperRecord(
            id: "oa:\((work["id"].string ?? "").lastPathPart)",
            title: title.cut(to: longestAbstract),
            authors: work["authorships"].items.prefix(12)
                .compactMap { $0["author"]["display_name"].string.nonEmpty },
            journal: source["display_name"].string,
            year: work["publication_year"].int,
            doi: doi(of: work), pmid: pmid,
            url: work["ids"]["doi"].string.nonEmpty ?? work["id"].string,
            abstract: abstract?.cut(to: longestAbstract),
            studyType: classifyStudy(title: title, abstract: abstract ?? "", publicationTypes: []),
            isPreprint: work["type"].string == "preprint" || source["type"].string == "repository",
            citationCount: work["cited_by_count"].int,
            openAccess: work["open_access"]["is_oa"].isTrue,
            openAccessURL: work["open_access"]["oa_url"].string,
            scoreComponents: work["is_retracted"].isTrue ? ["oa_retracted": 1] : [:])
    }

    private static func doi(of work: JSONValue) -> String? {
        work["doi"].string?.replacingOccurrences(of: "https://doi.org/", with: "").lowercased().nonEmpty
    }

    /// Abstracts come as each word with its positions. Put them back in order.
    static func abstract(from index: JSONValue) -> String? {
        index.entries
            .flatMap { word, places in places.items.compactMap { $0.int.map { ($0, word) } } }
            .sorted {
                $0.0 != $1.0 ? $0.0 < $1.0
                    : $0.1.unicodeScalars.lexicographicallyPrecedes($1.1.unicodeScalars)
            }
            .map(\.1).joined(separator: " ").nonEmpty
    }
}
