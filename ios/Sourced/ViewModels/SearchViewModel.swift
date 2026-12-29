import Foundation
import SwiftData

@MainActor
final class SearchViewModel: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case results(SearchResponse)
        case noResults(SearchResponse)
        case failed(String, retryable: Bool)

        static func == (lhs: State, rhs: State) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle), (.loading, .loading): return true
            case let (.results(a), .results(b)): return a.query == b.query
            case let (.noResults(a), .noResults(b)): return a.query == b.query
            case let (.failed(a, _), .failed(b, _)): return a == b
            default: return false
            }
        }
    }

    @Published var query: String = ""
    @Published private(set) var state: State = .idle

    private let api: APIClient
    private var lastAttemptedQuery: String = ""
    /// Search stays reachable while one is running, so only the latest may
    /// write its answer.
    private var latestRun = 0

    init(api: APIClient = APIClient()) {
        self.api = api
    }

    func runSearch(context: ModelContext?) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return }
        lastAttemptedQuery = trimmed
        latestRun += 1
        let run = latestRun
        state = .loading
        do {
            let response = try await api.search(query: trimmed)
            guard run == latestRun else { return }
            if response.isNoResults {
                state = .noResults(response)
                record(context, query: trimmed, count: 0, hadResults: false)
            } else {
                state = .results(response)
                record(context, query: trimmed, count: response.papers.count, hadResults: true)
            }
        } catch let error as APIError {
            guard run == latestRun else { return }
            state = .failed(error.errorDescription ?? "Something went wrong.",
                            retryable: error.isRetryable)
        } catch {
            guard run == latestRun else { return }
            state = .failed(error.localizedDescription, retryable: true)
        }
    }

    func retry(context: ModelContext?) async {
        query = lastAttemptedQuery
        await runSearch(context: context)
    }

    func rerun(_ historyQuery: String, context: ModelContext?) async {
        query = historyQuery
        await runSearch(context: context)
    }

    private func record(_ context: ModelContext?, query: String, count: Int, hadResults: Bool) {
        guard let context else { return }
        let descriptor = FetchDescriptor<SearchHistoryItem>(
            predicate: #Predicate { $0.query == query }
        )
        if let existing = try? context.fetch(descriptor).first {
            existing.lastRun = .now
            existing.resultCount = count
            existing.hadResults = hadResults
        } else {
            context.insert(SearchHistoryItem(query: query, resultCount: count, hadResults: hadResults))
        }
        try? context.save()
    }
}
