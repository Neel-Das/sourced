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
        // The engine's answer has the same JSON as the server's, so the app
        // keeps one kind of paper however it was found.
        let answer = try await JSONEncoder().encode(engine.search(question))
        return try JSONDecoder().decode(SearchResponse.self, from: answer)
    }
}

enum AppSearch {
    /// One for the life of the app, since the engine remembers recent answers.
    static let shared: any PaperSearch = {
        #if DEBUG
        // UI tests need the same papers every time, and mustn't use up the
        // databases' daily limits: `-SOURCED_SERVER_SEARCH YES` asks the (mock)
        // server instead. Unit tests run inside the app, which may reopen a tab
        // and search again, so they do too. A release build has no such code.
        if UserDefaults.standard.bool(forKey: "SOURCED_SERVER_SEARCH")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return APIClient()
        }
        #endif
        // The project's own address, for Unpaywall alone, which requires one.
        let databases = LiveDatabases(contact: SourceContact(email: "sourcedhelper@gmail.com"))
        return PhoneSearch(engine: SearchEngine(databases: databases, termWriter: APIClient()))
    }()
}
