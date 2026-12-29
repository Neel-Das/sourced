import Foundation
import os

/// A refusal from a provider, reduced to the parts that decide what to do.
struct HTTPProblem: Error {
    let status: Int
    var code: String?
    var param: String?
    /// What the provider's support would ask for.
    var requestID: String?

    init(status: Int, code: String? = nil, param: String? = nil, requestID: String? = nil) {
        self.status = status
        self.code = code
        self.param = param
        self.requestID = requestID
    }

    /// Reads every error shape the two providers use: OAuth's flat `error`,
    /// an `error` object, or a bare `detail` that is only prose.
    init(status: Int, body: Data, requestID: String?) {
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        self.init(status: status, error: json?["error"], requestID: requestID)
    }

    init(status: Int, error: Any?, requestID: String? = nil) {
        self.init(status: status, requestID: requestID)
        if let flat = error as? String { code = flat }
        guard let error = error as? [String: Any] else { return }
        let details = error["details"] as? [String: Any]
        code = details?["error_code"] as? String ?? error["code"] as? String ?? error["type"] as? String
        param = error["param"] as? String
    }
}

/// The connection used for AI providers: nothing cached, no cookies, and no
/// following redirects, which could carry a key to another address.
struct ProviderHTTP: Sendable {
    var session: URLSession = Self.privateSession

    private static let log = Logger(subsystem: "com.sourced.app", category: "ai")
    private static let privateSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 240
        return URLSession(configuration: config)
    }()

    func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request, delegate: NoRedirects())
        try check(response, body: data)
        return data
    }

    /// Hands over each event until `onEvent` returns true. Returning without
    /// that means the stream ended early, which is never a finished answer.
    func stream(_ request: URLRequest, onEvent: (Data) throws -> Bool) async throws -> Bool {
        let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirects())
        if (response as? HTTPURLResponse)?.statusCode != 200 {
            var body = Data()
            for try await byte in bytes.prefix(64_000) { body.append(byte) }
            try check(response, body: body)
            return false
        }
        var parser = EventStreamParser()
        for try await byte in bytes {
            if let event = parser.feed(byte), try onEvent(event) { return true }
        }
        return false
    }

    private func check(_ response: URLResponse, body: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw HTTPProblem(status: -1) }
        guard !(200..<300).contains(http.statusCode) else { return }
        let id = http.value(forHTTPHeaderField: "x-request-id")
            ?? http.value(forHTTPHeaderField: "request-id")
        let problem = HTTPProblem(status: http.statusCode, body: body, requestID: id)
        // Enough to look a failure up with the provider, and nothing private.
        Self.log.error("""
            status \(problem.status) code \(problem.code ?? "none", privacy: .public) \
            request \(id ?? "none", privacy: .public)
            """)
        throw problem
    }

    static func form(_ url: URL, _ fields: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(encode(fields).utf8)
        return request
    }

    static func encode(_ fields: [(String, String)]) -> String {
        fields.map { "\(escape($0))=\(escape($1))" }.joined(separator: "&")
    }

    private static func escape(_ text: String) -> String {
        let safe = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: safe) ?? ""
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

extension Error {
    /// The reader moved on, so there is nothing to report.
    var isCancellation: Bool {
        self is CancellationError || (self as? URLError)?.code == .cancelled
    }
}
