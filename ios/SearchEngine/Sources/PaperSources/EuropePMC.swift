import Foundation

/// Full text of open-access papers. An abstract introduces a paper; its results
/// and conclusions are where it says what it found.
///
/// Used rather than NCBI's own copy to stay off the PubMed limit that searching
/// depends on.
struct EuropePMC {
    static let base = "https://www.ebi.ac.uk/europepmc/webservices/rest"

    let http: HTTPClient

    /// Nil for a paper that isn't open, which is ordinary and not an error.
    func fullText(pmid: String?, doi: String?, limit: Int) async throws -> String? {
        guard let id = try await openCopy(pmid: pmid, doi: doi) else { return nil }
        let (data, response) = try await http.get("\(Self.base)/\(percentEncoded(id))/fullTextXML")
        guard response.statusCode == 200 else { return nil }
        return assemble(Self.sections(in: data), limit: limit).nonEmpty
    }

    /// The PMC id of a paper's open copy.
    ///
    /// Europe PMC answers a loose search with its best guess, and once gave a
    /// different paper for a DOI. So the search names its field, and the answer
    /// must carry the identifier asked for: the wrong paper's text would make a
    /// confident summary of the wrong study.
    func openCopy(pmid: String?, doi: String?) async throws -> String? {
        var attempts: [(query: String, field: String, expected: String)] = []
        if let pmid = pmid.nonEmpty { attempts.append(("EXT_ID:\(pmid) AND SRC:MED", "pmid", pmid)) }
        if let doi = doi.nonEmpty { attempts.append(("DOI:\"\(doi)\"", "doi", doi.lowercased())) }

        for (query, field, expected) in attempts {
            let (data, response) = try await http.get("\(Self.base)/search", [
                ("query", query), ("resultType", "core"), ("format", "json"), ("pageSize", "1"),
            ])
            guard response.statusCode == 200,
                  let hit = try JSONValue(data)["resultList"]["result"].items.first,
                  hit[field].identifier?.lowercased() == expected else { continue }
            // Served here, and open for us to read. Both are needed.
            guard hit["inEPMC"].string == "Y", hit["isOpenAccess"].string == "Y" else { return nil }
            return hit["pmcid"].string.nonEmpty
        }
        return nil
    }

    static func sections(in xml: Data) -> [PaperSection] {
        guard let body = try? XMLNode.parse(xml).first("body") else { return [] }
        return body.all("sec").compactMap { section in
            let title = section.children("title").first?.text.trimmed ?? ""
            guard let rank = sectionRank(title) else { return nil }
            // Its own paragraphs only: a subsection's are collected separately,
            // and shouldn't be repeated.
            let text = section.children("p").map(plainText).joined(separator: " ").trimmed
            return text.length > 80 ? PaperSection(rank: rank, title: title, text: text) : nil
        }
    }

    /// Text without the markup. Tables and formulae lose their meaning with
    /// their layout: bare numbers read like findings.
    private static func plainText(_ element: XMLNode) -> String {
        ([element] + element.descendants)
            .filter { !["table-wrap", "fig", "disp-formula", "inline-formula"].contains($0.name) }
            .flatMap { [$0.text, $0.tail] }
            .joined(separator: " ").collapsed
    }
}
