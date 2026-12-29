import Foundation

/// Thin client for the Sourced backend, which does all searching and writes
/// every prompt. The one thing the app does directly is run a prompt on the
/// reader's own AI account, so that account's credentials never come here.
enum APIError: LocalizedError {
    case badURL
    case rateLimited(retryAfter: Int, message: String?)
    case server(status: Int, message: String?)
    case decoding(Error)
    case transport(Error)

    var errorDescription: String? {
        switch self {
        case .badURL: return "Invalid request."
        // A 429 can come from a research database or from the summarization
        // model, so prefer the server's own wording over a guess.
        case .rateLimited(_, let message):
            return message ?? "The research databases are busy. Tap retry in a moment."
        case .server(_, let message): return message ?? "The server had a problem. Please retry."
        case .decoding: return "Couldn't read the server's response."
        case .transport:
            return isOffline ? "You're offline." : "Can't reach Sourced right now."
        }
    }

    /// The phone itself has no connection, as opposed to the server being away.
    var isOffline: Bool {
        guard case .transport(let error) = self, let code = (error as? URLError)?.code
        else { return false }
        return [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(code)
    }

    /// True for states the UI should offer an explicit retry button for.
    var isRetryable: Bool {
        switch self {
        case .rateLimited, .transport, .server: return true
        case .badURL, .decoding: return false
        }
    }
}

struct APIClient {
    var baseURL: URL
    private let session: URLSession

    init(baseURL: URL = Self.configuredURL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    /// Set per build with `SOURCED_API_URL`. The simulator reaches the host
    /// Mac through localhost; a phone needs an address it can reach.
    static let configuredURL: URL = {
        let set = Bundle.main.object(forInfoDictionaryKey: "SourcedAPIURL") as? String
        return set.flatMap(URL.init(string:)) ?? URL(string: "http://localhost:8077")!
    }()

    func search(query: String) async throws -> SearchResponse {
        var comps = URLComponents(url: baseURL.appendingPathComponent("search"),
                                  resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = comps.url else { throw APIError.badURL }
        return try await get(url)
    }

    func summarize(query: String, papers: [Paper]) async throws -> SummaryResponse {
        try await post("summarize", summaryFields(query, papers))
    }

    /// Plain-language verdict + experimental design for one paper. Separate
    /// call from `summarize` because it is per-paper and query-independent, so
    /// it is fetched when a detail view opens rather than on the results path.
    func explain(_ paper: Paper) async throws -> PaperExplanation {
        try await post("explain", ["paper_id": paper.id, "paper": Self.json(paper.asSent)])
    }

    // MARK: With the reader's own AI

    /// The prompt for a synthesis, for the phone to run on the reader's own AI.
    func prepareSummary(query: String, papers: [Paper]) async throws -> PreparedPrompt {
        try PreparedPrompt(from: await send(request("summarize/prepare", summaryFields(query, papers))))
    }

    /// Has the server check that AI's answer. No knock first: it answered a
    /// moment ago, when it wrote the prompt.
    func finishSummary(query: String, papers: [Paper], output: Data) async throws -> SummaryResponse {
        var fields = try summaryFields(query, papers)
        fields["output"] = try JSONSerialization.jsonObject(with: output)
        return try await post("summarize/finish", fields, knocks: false)
    }

    func prepareExplanation(_ paper: Paper) async throws -> PreparedPrompt {
        try PreparedPrompt(from: await send(
            request("explain/prepare", ["paper_id": paper.id, "paper": Self.json(paper.asSent)])))
    }

    func finishExplanation(_ paper: Paper, output: Data, readFullText: Bool) async throws -> PaperExplanation {
        try await post("explain/finish", [
            "paper_id": paper.id, "read_full_text": readFullText,
            "output": JSONSerialization.jsonObject(with: output),
        ], knocks: false)
    }

    /// The papers go along with their IDs because the server forgets them
    /// after an hour, and a page can stay open for days.
    private func summaryFields(_ query: String, _ papers: [Paper]) throws -> [String: Any] {
        ["query": query, "paper_ids": papers.map(\.id), "papers": try Self.json(papers.map(\.asSent))]
    }

    private static func json(_ value: some Encodable) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }

    // MARK: Requests

    private func request(_ path: String, _ fields: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: fields)
        return request
    }

    private func post<T: Decodable>(_ path: String, _ fields: [String: Any],
                                    knocks: Bool = true) async throws -> T {
        try decode(await send(request(path, fields), knocks: knocks))
    }

    private func get<T: Decodable>(_ url: URL) async throws -> T {
        try decode(await send(URLRequest(url: url)))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw APIError.decoding(error) }
    }

    private func send(_ request: URLRequest, knocks: Bool = true) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            // Knock first. The real request has to be allowed minutes, so on
            // its own it would take minutes to notice nobody is there.
            if knocks {
                _ = try await session.data(
                    for: URLRequest(url: baseURL.appendingPathComponent("health"),
                                    cachePolicy: .reloadIgnoringLocalCacheData,
                                    timeoutInterval: 4))
            }
            var request = request
            // URLSession defaults to 60s, which a locally-hosted model can
            // exceed on a long synthesis — an 8B model on a laptop takes
            // roughly a minute over eight abstracts. Timing out at 60s would
            // surface as a network error for work that was going to succeed.
            request.timeoutInterval = 240
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError.transport(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.server(status: -1, message: nil)
        }
        switch http.statusCode {
        case 200..<300: return data
        case 429:
            let retry = Int(http.value(forHTTPHeaderField: "Retry-After") ?? "15") ?? 15
            throw APIError.rateLimited(retryAfter: retry, message: decodeDetail(data))
        default:
            throw APIError.server(status: http.statusCode, message: decodeDetail(data))
        }
    }

    private func decodeDetail(_ data: Data) -> String? {
        (try? JSONDecoder().decode([String: String].self, from: data))?["detail"]
    }
}

/// The server's reply to a `/prepare` call.
struct PreparedPrompt {
    /// Nil when there is nothing to ask, with `message` saying why.
    let prompt: AIPrompt?
    let message: String?
    /// The papers the prompt numbers, in order.
    let paperIDs: [String]?
    let readFullText: Bool?

    init(from data: Data) throws {
        do {
            let fields = try JSONDecoder().decode(Fields.self, from: data)
            message = fields.message
            paperIDs = fields.paper_ids
            readFullText = fields.read_full_text
            guard fields.ready else { prompt = nil; return }
            guard let system = fields.system, let user = fields.user, let limit = fields.max_tokens,
                  let schema = RawJSON.value(of: "schema", in: data) else {
                throw APIError.decoding(CocoaError(.coderValueNotFound))
            }
            prompt = AIPrompt(system: system, user: user, schema: schema, maxTokens: limit)
        } catch let error as DecodingError {
            throw APIError.decoding(error)
        }
    }

    private struct Fields: Decodable {
        let ready: Bool
        var message: String?
        var system: String?
        var user: String?
        var max_tokens: Int?
        var paper_ids: [String]?
        var read_full_text: Bool?
    }
}
