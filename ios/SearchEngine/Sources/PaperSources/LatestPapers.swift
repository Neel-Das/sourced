import Foundation
import SearchModels

/// A paper and the moment PubMed added it.
public struct LatestPaper: Codable, Equatable, Sendable {
    public var record: PaperRecord
    public var added: Date

    public init(record: PaperRecord, added: Date) {
        self.record = record
        self.added = added
    }
}

/// The newest papers in PubMed, asked directly from the phone.
public struct LatestPapers: Sendable {
    /// Looking further back than this is what search is for.
    public static let most = 300

    let http: HTTPClient
    let pacer: RequestPacer

    /// Shares its pace with every other PubMed request in the app.
    public init(session: URLSession = .paperSources) {
        self.init(session: session, pacer: .pubMed)
    }

    init(session: URLSession, pacer: RequestPacer) {
        http = HTTPClient(session: session, timeout: 20)
        self.pacer = pacer
    }

    /// PMIDs, newest first. All at once, so papers added while someone is
    /// reading don't shift the pages after the one they are on.
    public func find(_ query: LatestQuery) async throws -> [String] {
        for search in query.searches {
            // With no sort given PubMed goes by the day a record was added, or
            // the day of publication for old papers it adds late. Its "pub_date"
            // sort goes by journal issue, which can be months in the future.
            let answer = try JSONValue(await post("esearch.fcgi", [
                ("db", "pubmed"), ("term", search), ("retmax", String(Self.most)), ("retmode", "json"),
            ]))["esearchresult"]
            // Its own errors come with a success status and no list.
            guard !answer["idlist"].isNull else { throw PaperSourceError.unreadable }
            let pmids = answer["idlist"].items.compactMap(\.identifier)
            if !pmids.isEmpty { return pmids }
        }
        return []
    }

    /// Newest first, without what turns out not to be a paper. PubMed's own
    /// order can be an hour or two out, enough to put yesterday above today.
    public func papers(_ pmids: [String]) async throws -> [LatestPaper] {
        guard !pmids.isEmpty else { return [] }
        return try Self.papers(in: await post("efetch.fcgi", [
            ("db", "pubmed"), ("id", pmids.joined(separator: ",")), ("retmode", "xml"),
        ])).sorted { $0.added > $1.added }
    }

    static func papers(in xml: Data) throws -> [LatestPaper] {
        let articles = try XMLNode.parse(xml).all("PubmedArticle")
        return try zip(PubMed.papers(in: xml), articles).compactMap { record, article in
            guard record.scoreComponents["pubmed_retracted"] == nil, !isNotice(record.title),
                  let added = added(article) else { return nil }
            var record = record
            let types = article.all("PublicationTypeList", "PublicationType").map { $0.text.lowercased() }
            record.isPreprint = types.contains("preprint")
            // An issue can be dated next year. The paper is already here.
            record.year = record.year.map { min($0, calendar.component(.year, from: added)) }
            if let free = freeCopy(article) {
                record.openAccess = true
                record.openAccessURL = free
            }
            return LatestPaper(record: record, added: added)
        }
    }

    /// New notices often arrive before PubMed has labelled them as such.
    private static func isNotice(_ title: String) -> Bool {
        let title = title.lowercased()
        return ["correction:", "correction to", "corrigendum", "erratum", "retraction:", "retraction note",
                "retracted:", "retracted article", "expression of concern", "editorial:", "reply to",
                "response to the letter", "letter to the editor", "comment on", "author reply", "authors' reply"]
            .contains(where: title.hasPrefix)
    }

    /// The day PubMed sorts by: when the record was made, or for an old paper
    /// added late, when it came out.
    private static func added(_ article: XMLNode) -> Date? {
        let dates = history(article)
        return [dates["entrez"], dates["pubmed"]].compactMap { $0 }.min()
    }

    /// PubMed Central's copy, once it is open to everyone.
    private static func freeCopy(_ article: XMLNode) -> String? {
        let id = article.children("PubmedData").flatMap { $0.children("ArticleIdList") }
            .flatMap { $0.children("ArticleId") }.first { $0.attributes["IdType"] == "pmc" }?.text.trimmed
        guard let id, id.hasPrefix("PMC"), history(article)["pmc-release"] ?? .distantPast <= .now else { return nil }
        return "https://pmc.ncbi.nlm.nih.gov/articles/\(id)/"
    }

    private static func history(_ article: XMLNode) -> [String: Date] {
        var dates: [String: Date] = [:]
        for entry in article.all("History", "PubMedPubDate") {
            func part(_ name: String) -> Int? { entry.children(name).first.flatMap { Int($0.text.trimmed) } }
            guard let status = entry.attributes["PubStatus"], let year = part("Year"),
                  let month = part("Month"), let day = part("Day") else { continue }
            dates[status] = calendar.date(from: DateComponents(
                year: year, month: month, day: day, hour: part("Hour") ?? 0, minute: part("Minute") ?? 0))
        }
        return dates
    }

    /// PubMed's clock is in Maryland.
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    /// Posted, because these searches are too long for a web address.
    private func post(_ path: String, _ fields: [(String, String)]) async throws -> Data {
        var request = try http.request("\(PubMed.base)/\(path)")
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(fields.map { "\($0.0)=\(percentEncoded($0.1))" }.joined(separator: "&").utf8)
        let attempts = 3
        for attempt in 1... {
            try await pacer.waitForTurn()
            let (data, response) = try await http.send(request)
            if response.statusCode == 429, attempt < attempts {
                try await Task.sleep(for: PubMed.wait(retryAfter: response.value(forHTTPHeaderField: "Retry-After"),
                                                      attempt: attempt, interval: pacer.interval))
                continue
            }
            try response.requireSuccess()
            return data
        }
        throw PaperSourceError.status(429)
    }
}
