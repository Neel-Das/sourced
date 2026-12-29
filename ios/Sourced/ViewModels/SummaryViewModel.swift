import Foundation

@MainActor
final class SummaryViewModel: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case summary(SummaryResponse)
        case insufficient(String)
        case failed(String, retryable: Bool)

        static func == (lhs: State, rhs: State) -> Bool {
            switch (lhs, rhs) {
            case (.idle, .idle), (.loading, .loading): return true
            case let (.summary(a), .summary(b)): return a.query == b.query && a.claims == b.claims
            case let (.insufficient(a), .insufficient(b)): return a == b
            case let (.failed(a, _), .failed(b, _)): return a == b
            default: return false
            }
        }
    }

    @Published private(set) var state: State = .idle
    /// Set alongside `.failed` when it was the reader's own AI that failed, so
    /// the page can offer Sourced's instead.
    @Published private(set) var aiFailure: AIFailure?

    private let api: APIClient
    private let library: Library
    private let account: AIAccount
    init(api: APIClient = APIClient(), library: Library = .shared, account: AIAccount? = nil) {
        self.api = api
        self.library = library
        self.account = account ?? .shared
    }

    /// Lazy: only called on the "Summarize findings" tap, never automatically.
    /// Pass a provider to use it for this one synthesis only.
    func summarize(query: String, papers: [Paper], with choice: AIProvider? = nil) async {
        // Same question, same papers: the answer already written still stands.
        if let saved = library.summary(for: query, papers: papers) {
            state = .summary(saved)
            return
        }
        state = .loading
        aiFailure = nil
        let provider = choice ?? account.provider
        do {
            var response = try await account.summarize(query: query, papers: papers,
                                                       with: provider, api: api)
            if response.isSufficient {
                response.writtenBy = provider
                // The server doesn't know which papers came with a licence.
                for i in response.citedPapers.indices {
                    response.citedPapers[i].license =
                        papers.first { $0.id == response.citedPapers[i].id }?.license
                }
                library.save(response, for: query, papers: papers)
                state = .summary(response)
            } else {
                state = .insufficient(response.message ??
                    "Not enough peer-reviewed evidence to summarize.")
            }
        } catch let failure as AIFailure {
            aiFailure = failure
            state = .failed(failure.localizedDescription, retryable: failure.isRetryable)
        } catch where Task.isCancelled || error.isCancellation {
            state = .idle
        } catch let error as APIError {
            state = .failed(error.errorDescription ?? "Couldn't generate a summary.",
                            retryable: error.isRetryable)
        } catch {
            state = .failed(error.localizedDescription, retryable: true)
        }
    }
}
