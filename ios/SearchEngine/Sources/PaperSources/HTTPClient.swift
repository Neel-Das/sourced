import Foundation

public enum PaperSourceError: Error, Equatable {
    /// The database answered, but not with a success.
    case status(Int)
    /// The answer wasn't the JSON or XML it should have been.
    case unreadable
}

extension URLSession {
    /// Keeps nothing on disk: the addresses it visits contain health questions.
    public static let paperSources = URLSession(configuration: .ephemeral)
}

struct HTTPClient: Sendable {
    let session: URLSession
    let timeout: TimeInterval

    func get(_ address: String, _ query: [(String, String)] = []) async throws -> (Data, HTTPURLResponse) {
        try await send(request(address, query))
    }

    func request(_ address: String, _ query: [(String, String)] = []) throws -> URLRequest {
        let fields = query.map { "\(percentEncoded($0.0))=\(percentEncoded($0.1))" }
        let suffix = fields.isEmpty ? "" : "?" + fields.joined(separator: "&")
        guard let url = URL(string: address + suffix) else { throw URLError(.badURL) }
        return request(url)
    }

    func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        // Left alone, URLSession gives the app's own name and version.
        request.setValue("PaperSearch/1.0", forHTTPHeaderField: "User-Agent")
        return request
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }
}

extension HTTPURLResponse {
    func requireSuccess() throws {
        guard (200..<300).contains(statusCode) else { throw PaperSourceError.status(statusCode) }
    }
}

/// `URLComponents` leaves "+" alone, and servers read that as a space, which
/// would quietly change a search for "Ca2+". So everything unusual is escaped.
func percentEncoded(_ text: String, keeping extra: String = "") -> String {
    var allowed = CharacterSet(charactersIn: "a"..."z")
    allowed.insert(charactersIn: "A"..."Z")
    allowed.insert(charactersIn: "0"..."9")
    allowed.insert(charactersIn: "-._~" + extra)
    return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
}
