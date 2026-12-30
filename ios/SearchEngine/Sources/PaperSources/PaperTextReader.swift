import Foundation
import SearchModels

/// Finds the best full text for the paper someone opened: its results,
/// conclusions and methods, without the parts about other people's work.
public struct PaperTextReader: Sendable {
    let http: HTTPClient
    let contact: SourceContact
    var isPublic: @Sendable (URL) async -> Bool = isPublicAddress

    public init(session: URLSession = .paperSources, contact: SourceContact = SourceContact()) {
        self.http = HTTPClient(session: session, timeout: 25)
        self.contact = contact
    }

    /// Nil when there is no open copy we can read, and the abstract has to do.
    public func fullText(for paper: PaperRecord, limit: Int = 7000) async -> String? {
        let deposited = try? await EuropePMC(http: http)
            .fullText(pmid: paper.pmid, doi: paper.doi, limit: limit)
        if let deposited { return deposited }
        guard !Task.isCancelled, let address = await pdfAddress(for: paper) else { return nil }
        return try? await OpenAccessPDF(http: http, isPublic: isPublic).fullText(at: address, limit: limit)
    }

    /// Unpaywall is only asked here, for the one paper being read. A search
    /// skips it for papers already known to be open, the likeliest to have a PDF.
    private func pdfAddress(for paper: PaperRecord) async -> String? {
        if let known = paper.openAccessPDFURL.nonEmpty { return known }
        guard let doi = paper.doi.nonEmpty else { return nil }
        return await Unpaywall(http: http, contact: contact).check(doi: doi)?.pdfURL
    }
}
