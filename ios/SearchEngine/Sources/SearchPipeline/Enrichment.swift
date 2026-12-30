import SearchModels

/// Fills in what the search results lacked: citations and retractions, then
/// abstracts, then free copies. An extra that fails never costs the results,
/// so the only thing thrown is being cancelled.
func enriched(_ papers: [PaperRecord], from databases: any PaperDatabases) async throws -> [PaperRecord] {
    var papers = papers
    try await addCitations(to: &papers, from: databases)
    try await addAbstracts(to: &papers, from: databases)
    try await addPubMedAbstracts(to: &papers, from: databases)
    try await addFreeCopies(to: &papers, from: databases)
    return papers
}

private func addCitations(to papers: inout [PaperRecord], from databases: any PaperDatabases) async throws {
    let dois = papers.filter { $0.citationCount == nil }.compactMap(\.doi.filled).prefix(50)
    if dois.isEmpty { return }
    let found = try await extra { try await databases.openAlexCitations(dois: Array(dois)) } ?? [:]
    for index in papers.indices where papers[index].citationCount == nil {
        guard let doi = papers[index].doi.filled, let info = found[doi] else { continue }
        papers[index].citationCount = info.citationCount
        if info.isRetracted { papers[index].scoreComponents[Flag.openAlexRetracted] = 1 }
        if info.openAccess, !papers[index].openAccess {
            papers[index].openAccess = true
            papers[index].openAccessURL = papers[index].openAccessURL.filled ?? info.openAccessURL
        }
    }
}

/// OpenAlex has no abstract for many papers, and a title alone can't be
/// summarised.
private func addAbstracts(to papers: inout [PaperRecord], from databases: any PaperDatabases) async throws {
    let missing = papers.indices
        .filter { papers[$0].abstract.filled == nil && papers[$0].doi.filled != nil }.prefix(50)
    if missing.isEmpty { return }
    let dois = missing.compactMap { papers[$0].doi }
    let found = try await extra { try await databases.semanticScholarAbstracts(dois: dois) } ?? [:]
    for index in missing {
        guard let doi = papers[index].doi, let info = found[doi] else { continue }
        papers[index].abstract = info.abstract
        papers[index].tldr = papers[index].tldr.filled ?? info.tldr
    }
}

/// PubMed has abstracts neither of the others returned. Asked last, since it
/// only helps with what is left and goes by PubMed's own number.
private func addPubMedAbstracts(to papers: inout [PaperRecord], from databases: any PaperDatabases) async throws {
    let missing = papers.indices
        .filter { papers[$0].abstract.filled == nil && papers[$0].pmid.filled != nil }.prefix(20)
    if missing.isEmpty { return }
    let pmids = missing.compactMap { papers[$0].pmid }
    let found = try await extra { try await databases.pubMed(pmids: pmids) } ?? []
    let byPMID = Dictionary(found.compactMap { paper in paper.pmid.filled.map { ($0, paper) } }) { _, last in last }
    for index in missing {
        if let pmid = papers[index].pmid, let abstract = byPMID[pmid]?.abstract.filled {
            papers[index].abstract = abstract
        }
    }
}

/// Unpaywall takes one paper at a time, so only the first few are asked about.
private func addFreeCopies(to papers: inout [PaperRecord], from databases: any PaperDatabases) async throws {
    let unknown = papers.indices
        .filter { !papers[$0].openAccess && papers[$0].doi.filled != nil }.prefix(8)
    let found = await withTaskGroup(of: (Int, OpenAccessInfo?).self) { group in
        for index in unknown {
            guard let doi = papers[index].doi else { continue }
            group.addTask { (index, await databases.unpaywall(doi: doi)) }
        }
        return await group.reduce(into: [Int: OpenAccessInfo]()) { $0[$1.0] = $1.1 }
    }
    try Task.checkCancellation()
    for (index, info) in found where info.isOpen {
        papers[index].openAccess = true
        papers[index].openAccessURL = papers[index].openAccessURL.filled ?? info.url
        papers[index].openAccessPDFURL = papers[index].openAccessPDFURL.filled ?? info.pdfURL
    }
}

/// Nil when a lookup fails, but still stops when the search was cancelled.
func extra<Value>(_ lookUp: () async throws -> Value) async throws -> Value? {
    let value = try? await lookUp()
    try Task.checkCancellation()
    return value
}
