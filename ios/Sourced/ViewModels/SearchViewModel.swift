import Foundation
import Observation
import SwiftData

/// One question and its answer. Each tab has its own.
@MainActor
@Observable
final class SearchViewModel {
    enum State: Equatable {
        case idle
        case loading
        case results(SearchResponse)
        case noResults(SearchResponse)
        case failed(String, retryable: Bool)

        static func == (lhs: State, rhs: State) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle), (.loading, .loading): return true
            // Refreshing can bring other papers for the same question.
            case let (.results(a), .results(b)):
                return a.query == b.query && a.origin == b.origin && a.papers == b.papers
            case let (.noResults(a), .noResults(b)): return a.query == b.query
            case let (.failed(a, _), .failed(b, _)): return a == b
            default: return false
            }
        }
    }

    private(set) var query = ""
    private(set) var state: State = .idle
    /// Asking again while the last answer stays on the page.
    private(set) var isRefreshing = false
    /// The server couldn't be reached last time. A copy read back from the
    /// phone on purpose is not a sign of that.
    private(set) var isOffline = false

    /// What the server accepts.
    static let shortest = 3
    static let longest = 300

    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let library: Library
    /// Search stays reachable while one is running, so only the latest may
    /// write its answer.
    @ObservationIgnored private var latestRun = 0

    init(api: APIClient = APIClient(), library: Library = .shared) {
        self.api = api
        self.library = library
    }

    var results: SearchResponse? {
        if case .results(let response) = state { return response }
        return nil
    }

    /// Asks the server, starting the page over.
    func rerun(_ question: String, context: ModelContext?) async {
        guard begin(question) else { return }
        remember(in: context)
        await fetch(context: context)
    }

    /// Puts up a question's page at once. `fetch` then answers it.
    func begin(_ question: String) -> Bool {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (Self.shortest...Self.longest).contains(trimmed.unicodeScalars.count) else { return false }
        latestRun += 1
        query = trimmed
        isRefreshing = false
        state = .loading
        return true
    }

    func retry(context: ModelContext?) async {
        guard state != .loading else { return }
        await rerun(query, context: context)
    }

    /// Asks again without taking away the papers being read.
    func refresh(context: ModelContext?) async {
        guard results != nil, !isRefreshing else { return }
        isRefreshing = true
        await fetch(context: context)
    }

    /// Shows a question without asking the server: from the copy on this phone
    /// if there is one. Returns whether there was.
    @discardableResult
    func restore(_ question: String) -> Bool {
        latestRun += 1
        query = question
        guard let saved = library.search(for: question) else { return false }
        isOffline = false
        state = .results(saved)
        return true
    }

    /// Drops any answer still on its way.
    func abandon() { latestRun += 1 }

    func fetch(context: ModelContext?) async {
        latestRun += 1
        let run = latestRun
        let question = query
        do {
            let response = try await api.search(query: question)
            guard run == latestRun else { return }
            settle(offline: false)
            if response.isNoResults {
                state = .noResults(response)
            } else {
                state = .results(response)
                library.save(response, for: question)
            }
            record(context, query: question, count: response.papers.count,
                   hadResults: !response.isNoResults)
        } catch {
            let failure = error as? APIError
            let retryable = failure?.isRetryable ?? true
            let saved = retryable ? await onPhone(question) : nil
            guard run == latestRun else { return }
            let current = results
            settle(offline: true)
            if let saved {
                state = .results(saved)
                record(context, query: question, count: saved.papers.count, hadResults: true)
            } else if let current {
                state = .results(current)
            } else if case .transport = failure {
                state = .failed(error.localizedDescription
                                + " Nothing saved on this phone covers that yet.", retryable: true)
            } else {
                state = .failed(error.localizedDescription, retryable: retryable)
            }
        }
    }

    private func settle(offline: Bool) {
        isRefreshing = false
        isOffline = offline
    }

    /// What this phone already holds on a question: its own past answer, or
    /// failing that, saved papers on the same topic.
    private func onPhone(_ question: String) async -> SearchResponse? {
        let library = library
        return await Task.detached {
            library.search(for: question) ?? library.papers(matching: question)
        }.value
    }

    /// A synthesis needs the model, unless one was already written.
    func canSynthesize(_ response: SearchResponse) -> Bool {
        !isOffline || library.summary(for: response.query, papers: response.papers) != nil
    }

    private func inHistory(_ question: String, _ context: ModelContext) -> SearchHistoryItem? {
        try? context.fetch(FetchDescriptor<SearchHistoryItem>(
            predicate: #Predicate { $0.query == question })).first
    }

    /// Puts the question in history as it is asked, so leaving before the
    /// answer doesn't lose it.
    func remember(in context: ModelContext?) {
        guard let context else { return }
        if let existing = inHistory(query, context) {
            existing.lastRun = .now
        } else {
            context.insert(SearchHistoryItem(query: query))
        }
        try? context.save()
    }

    /// Notes what came of it. Only asking adds a question, so an answer doesn't
    /// bring back one that was deleted.
    private func record(_ context: ModelContext?, query: String, count: Int, hadResults: Bool) {
        guard let context, let item = inHistory(query, context) else { return }
        item.lastRun = .now
        item.resultCount = count
        item.hadResults = hadResults
        try? context.save()
    }
}
