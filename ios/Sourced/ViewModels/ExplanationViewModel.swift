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

    private let api: APIClient
    init(api: APIClient = APIClient()) { self.api = api }

    func load(paper: Paper) async {
        // Guard against the repeated `.task` fires SwiftUI can issue when a
        // detail view is re-identified during a push animation.
        if case .idle = state {} else { return }

        guard let abstract = paper.abstract,
              !abstract.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            state = .unavailable
            return
        }

        state = .loading
        do {
            state = .loaded(try await api.explain(paperID: paper.id))
        } catch let error as APIError {
            state = .failed(error.errorDescription ?? "Couldn't read this paper.")
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
