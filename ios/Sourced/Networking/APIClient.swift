import Foundation

/// Thin client for the Sourced backend. The app never talks to PubMed/OpenAlex/
/// Anthropic directly — everything is proxied so keys stay server-side.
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

    init(baseURL: URL = Self.configuredURL) {
        self.baseURL = baseURL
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

    func summarize(query: String, paperIDs: [String]) async throws -> SummaryResponse {
        let url = baseURL.appendingPathComponent("summarize")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(
            ["query": AnyEncodable(query), "paper_ids": AnyEncodable(paperIDs)]
        )
        return try await send(req)
    }

    /// Plain-language verdict + experimental design for one paper. Separate
    /// call from `summarize` because it is per-paper and query-independent, so
    /// it is fetched when a detail view opens rather than on the results path.
    func explain(paperID: String) async throws -> PaperExplanation {
        let url = baseURL.appendingPathComponent("explain")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(["paper_id": paperID])
        return try await send(req)
    }

    private func get<T: Decodable>(_ url: URL) async throws -> T {
        try await send(URLRequest(url: url))
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            // Knock first. The real request has to be allowed minutes, so on
            // its own it would take minutes to notice nobody is there.
            _ = try await URLSession.shared.data(
                for: URLRequest(url: baseURL.appendingPathComponent("health"),
                                cachePolicy: .reloadIgnoringLocalCacheData,
                                timeoutInterval: 4))
            var request = request
            // URLSession defaults to 60s, which a locally-hosted model can
            // exceed on a long synthesis — an 8B model on a laptop takes
            // roughly a minute over eight abstracts. Timing out at 60s would
            // surface as a network error for work that was going to succeed.
            request.timeoutInterval = 240
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw APIError.transport(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.server(status: -1, message: nil)
        }
        switch http.statusCode {
        case 200..<300:
            do { return try JSONDecoder().decode(T.self, from: data) }
            catch { throw APIError.decoding(error) }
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

/// Small helper so we can encode a heterogeneous JSON body without a bespoke type.
private struct AnyEncodable: Encodable {
    private let encodeFunc: (Encoder) throws -> Void
    init<T: Encodable>(_ value: T) { encodeFunc = value.encode }
    func encode(to encoder: Encoder) throws { try encodeFunc(encoder) }
}
