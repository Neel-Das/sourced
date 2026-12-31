import Foundation
import PaperSources
import SearchPipeline

/// Answers a question with ranked papers.
protocol PaperSearch: Sendable {
    func search(_ question: String) async throws -> SearchResponse
}

/// Searches and ranks on this phone, asking the research databases directly.
struct PhoneSearch: PaperSearch {
    let engine: SearchEngine

    func search(_ question: String) async throws -> SearchResponse {
        // Both kinds of answer have the same JSON, so the app keeps one kind
        // of paper however it was found.
        let answer = try await JSONEncoder().encode(engine.search(question))
        return try JSONDecoder().decode(SearchResponse.self, from: answer)
    }
}

enum AppSearch {
    /// One for the life of the app, since the engine remembers recent answers.
    static let shared: any PaperSearch = {
        #if DEBUG
        // UI tests need the same papers every time, and mustn't use up the
        // databases' daily limits: `-SOURCED_SERVER_SEARCH YES` asks the mock
        // server instead. Unit tests run inside the app, which may reopen a tab
        // and search again, so they do too.
        if UserDefaults.standard.bool(forKey: "SOURCED_SERVER_SEARCH")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return MockSearch()
        }
        #endif
        return PhoneSearch(engine: SearchEngine(databases: LiveDatabases(contact: .sourced)))
    }()
}

#if DEBUG
/// The backend in mock mode on this Mac, which answers the same way every
/// time. Only for tests: a release build has no server to talk to.
struct MockSearch: PaperSearch {
    func search(_ question: String) async throws -> SearchResponse {
        let url = URL(string: "http://localhost:8077/search")!.appending(queryItems: [URLQueryItem(name: "q", value: question)])
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONDecoder().decode(SearchResponse.self, from: data)
    }
}
#endif
