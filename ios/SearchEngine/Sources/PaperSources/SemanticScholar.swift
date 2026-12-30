import Foundation
import SearchModels

/// Semantic Scholar: the backup when the first two find too little, and a
/// source for abstracts OpenAlex isn't licensed to share.
struct SemanticScholar {
    static let base = "https://api.semanticscholar.org/graph/v1"
    static let fields = "title,abstract,year,venue,authors,externalIds,citationCount,"
        + "isOpenAccess,openAccessPdf,tldr,publicationTypes"

    let http: HTTPClient

    func search(_ query: String, limit: Int) async throws -> [PaperRecord] {
        let (data, response) = try await http.get("\(Self.base)/paper/search", [
            ("query", query), ("limit", String(limit)), ("fields", Self.fields),
        ])
        try response.requireSuccess()
        return try JSONValue(data)["data"].items.map(Self.paper)
    }

    /// One request covers a whole page of results.
    func abstracts(dois: [String]) async throws -> [String: AbstractInfo] {
        guard !dois.isEmpty else { return [:] }
        var request = try http.request("\(Self.base)/paper/batch", [("fields", "externalIds,abstract,tldr")])
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["ids": dois.prefix(100).map { "DOI:\($0)" }])
        let (data, response) = try await http.send(request)
        try response.requireSuccess()
        return try Self.abstracts(in: JSONValue(data), dois: dois)
    }

    /// Answers come in the order asked, with null for a paper it doesn't have.
    static func abstracts(in answer: JSONValue, dois: [String]) -> [String: AbstractInfo] {
        var found: [String: AbstractInfo] = [:]
        for (doi, item) in zip(dois, answer.items) {
            let info = AbstractInfo(abstract: item["abstract"].string, tldr: item["tldr"]["text"].string)
            if info.abstract.nonEmpty != nil || info.tldr.nonEmpty != nil { found[doi] = info }
        }
        return found
    }

    static func paper(_ item: JSONValue) -> PaperRecord {
        let id = item["paperId"].string ?? ""
        let title = item["title"].string ?? ""
        let abstract = item["abstract"].string
        return PaperRecord(
            id: "s2:\(id)", title: title.cut(to: longestAbstract),
            authors: item["authors"].items.prefix(12).map { $0["name"].string ?? "" },
            journal: item["venue"].string.nonEmpty,
            year: item["year"].int,
            doi: item["externalIds"]["DOI"].string?.lowercased().nonEmpty,
            pmid: item["externalIds"]["PubMed"].identifier.nonEmpty,
            url: "https://www.semanticscholar.org/paper/\(id)",
            abstract: abstract?.cut(to: longestAbstract),
            studyType: classifyStudy(title: title, abstract: abstract ?? "",
                                     publicationTypes: item["publicationTypes"].items.compactMap(\.string)),
            citationCount: item["citationCount"].int,
            openAccess: item["isOpenAccess"].isTrue,
            openAccessURL: item["openAccessPdf"]["url"].string,
            tldr: item["tldr"]["text"].string?.cut(to: longestAbstract))
    }
}
