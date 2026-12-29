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
    private let library: Library
    init(api: APIClient = APIClient(), library: Library = .shared) {
        self.api = api
        self.library = library
    }

    func load(paper: Paper) async {
        // Guard against the repeated `.task` fires SwiftUI can issue when a
        // detail view is re-identified during a push animation.
        if case .idle = state {} else { return }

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
            let explanation = try await api.explain(paperID: paper.id)
            library.save(explanation)
            state = .loaded(explanation)
        } catch let error as APIError {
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
