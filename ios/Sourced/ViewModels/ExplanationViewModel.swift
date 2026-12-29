import Foundation

/// Fetches the plain-language verdict and experimental design for one paper.
///
/// Loads once per detail view, on appear, and holds the result for the life of
/// that view. The backend caches by paper id, so revisiting a paper within the
/// cache TTL costs a round trip rather than another model call.
@MainActor
final class ExplanationViewModel: ObservableObject {
    enum State {
        case idle
        case loading
        case loaded(PaperExplanation)
        /// The paper has no abstract, so there is nothing to restate.
        case unavailable
        case failed(String)

        /// Whether the wait is over, whatever the outcome. Drives the
        /// placeholder-to-prose animation.
        var isSettled: Bool {
            switch self {
            case .idle, .loading: return false
            case .loaded, .unavailable, .failed: return true
            }
        }
    }

    @Published private(set) var state: State = .idle
    /// Set alongside `.failed` when it was the reader's own AI that failed, so
    /// the page can offer Sourced's instead.
    @Published private(set) var aiFailure: AIFailure?
    /// Whether a failure on Sourced's side is worth another try.
    @Published private(set) var isRetryable = false

    private let api: APIClient
    private let library: Library
    private let account: AIAccount
    init(api: APIClient = APIClient(), library: Library = .shared, account: AIAccount? = nil) {
        self.api = api
        self.library = library
        self.account = account ?? .shared
    }

    /// Reads the paper again after a failure, with one AI for this time only.
    func retry(paper: Paper, with provider: AIProvider? = nil) async {
        guard case .failed = state else { return }
        state = .idle
        await load(paper: paper, with: provider)
    }

    func load(paper: Paper, with choice: AIProvider? = nil) async {
        // Guard against the repeated `.task` fires SwiftUI can issue when a
        // detail view is re-identified during a push animation.
        if case .idle = state {} else { return }
        aiFailure = nil
        isRetryable = false

        if let saved = library.explanation(for: paper.id) {
            state = .loaded(saved)
            return
        }

        guard let abstract = paper.abstract,
              !abstract.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            state = .unavailable
            return
        }

        state = .loading
        do {
            guard let explanation = try await account.explain(
                paper, with: choice ?? account.provider, api: api) else {
                state = .unavailable
                return
            }
            library.save(explanation)
            state = .loaded(explanation)
        } catch let failure as AIFailure {
            aiFailure = failure
            state = .failed(failure.localizedDescription)
        } catch where Task.isCancelled || error.isCancellation {
            // Left before it finished. Coming back starts it again.
            state = .idle
        } catch let error as APIError {
            isRetryable = error.isRetryable
            if case .transport = error {
                state = .failed(error.localizedDescription + " The abstract is saved below.")
                return
            }
            state = .failed(error.errorDescription ?? "Couldn't read this paper.")
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
