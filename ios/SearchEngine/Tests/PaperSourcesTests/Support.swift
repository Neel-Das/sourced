import XCTest
@testable import PaperSources

func fixture(_ name: String) throws -> Data {
    let folder = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
    return try Data(contentsOf: folder.appendingPathComponent(name))
}

struct Reply {
    var status = 200
    var headers: [String: String] = [:]
    var body = Data()

    static func json(_ text: String) -> Reply { Reply(body: Data(text.utf8)) }
}

/// Answers requests in place of the network, and remembers them.
final class StubServer: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var answer: ((URLRequest) throws -> Reply)?
    nonisolated(unsafe) private static var seen: [URLRequest] = []

    static var requests: [URLRequest] { lock.withLock { seen } }

    static func session(_ answer: @escaping (URLRequest) throws -> Reply) -> URLSession {
        lock.withLock { (self.answer, seen) = (answer, []) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let answer = Self.lock.withLock { Self.seen.append(request); return Self.answer }
            guard let answer else { throw URLError(.cannotConnectToHost) }
            let reply = try answer(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: reply.status,
                                           httpVersion: "HTTP/1.1", headerFields: reply.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

func databases(contact: SourceContact = SourceContact(),
               _ answer: @escaping (URLRequest) throws -> Reply) -> LiveDatabases {
    LiveDatabases(session: StubServer.session(answer), contact: contact,
                  pubMedPacer: RequestPacer(interval: .milliseconds(1)))
}

func assertThrows(_ expected: PaperSourceError, _ work: () async throws -> Void,
                  file: StaticString = #filePath, line: UInt = #line) async {
    do {
        try await work()
        XCTFail("Expected \(expected)", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? PaperSourceError, expected, file: file, line: line)
    }
}
