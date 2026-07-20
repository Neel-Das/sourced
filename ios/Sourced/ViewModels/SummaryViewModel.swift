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

    private let api: APIClient
    init(api: APIClient = APIClient()) { self.api = api }

    /// Lazy: only called on the "Summarize findings" tap, never automatically.
    func summarize(query: String, papers: [Paper]) async {
        state = .loading
        do {
            let response = try await api.summarize(query: query, paperIDs: papers.map(\.id))
            if response.isSufficient {
                state = .summary(response)
            } else {
                state = .insufficient(response.message ??
                    "Not enough peer-reviewed evidence to summarize.")
            }
        } catch let error as APIError {
            state = .failed(error.errorDescription ?? "Couldn't generate a summary.",
                            retryable: error.isRetryable)
        } catch {
            state = .failed(error.localizedDescription, retryable: true)
        }
    }
}
