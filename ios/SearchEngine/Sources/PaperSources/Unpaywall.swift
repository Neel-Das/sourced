import Foundation
import SearchModels

/// Unpaywall knows whether a paper has a free, legal copy, and where. Nothing
/// here gets round a paywall.
struct Unpaywall {
    static let base = "https://api.unpaywall.org/v2"

    let http: HTTPClient
    let contact: SourceContact

    func check(doi: String) async -> OpenAccessInfo? {
        guard let email = contact.email,
              let (data, response) = try? await http.get(
                "\(Self.base)/\(percentEncoded(doi, keeping: "/"))", [("email", email)]),
              response.statusCode == 200
        else { return nil }
        return try? Self.info(in: JSONValue(data))
    }

    static func info(in answer: JSONValue) -> OpenAccessInfo {
        let best = answer["best_oa_location"]
        // The best location is often a repository page with no file, so look
        // through all of them for a PDF.
        let pdf = ([best] + answer["oa_locations"].items).lazy
            .compactMap { $0["url_for_pdf"].string.nonEmpty }.first
        return OpenAccessInfo(
            isOpen: answer["is_oa"].isTrue,
            url: best["url_for_landing_page"].string.nonEmpty ?? best["url"].string,
            pdfURL: pdf)
    }
}
