import Foundation

/// Fetches the plain-language verdict and experimental design for one paper.
///
/// Loads once per detail view, on appear, and holds the result for the life of
/// that view. It is saved on the phone, so an AI is asked only once.
///
/// The reader's connected AI reads it, from the full text where it can. Without
/// one, the device's own AI does.
@MainActor
final class ExplanationViewModel: ObservableObject {
    enum State {
        case idle
        case loading
        /// Nothing to read it with yet.
        case needsAI
        /// Not sent yet: the reader has to agree to this company getting it.
        case needsPermission(AIRecipient)
        case loaded(PaperExplanation)
        /// The paper has no abstract, so there is nothing to restate.
        case unavailable
        case failed(String)

        /// Whether the wait is over, whatever the outcome. Drives the
        /// placeholder-to-prose animation.
        var isSettled: Bool {
            switch self {
            case .idle, .loading: return false
            case .needsAI, .needsPermission, .loaded, .unavailable, .failed: return true
            }
        }
    }

    @Published private(set) var state: State = .idle
    /// Set alongside `.failed`, so the page can offer a way on.
    @Published private(set) var aiFailure: AIFailure?
    /// The verdict is up and the design is still being written.
    @Published private(set) var isWritingDesign = false
    /// The device's AI couldn't do this one, so the page offers another.
    @Published private(set) var deviceFailed = false

    private let library: Library
    private let account: AIAccount
    private let device: OnDeviceReader
    init(library: Library = .shared, account: AIAccount? = nil, device: OnDeviceReader? = nil) {
        self.device = device ?? .shared
        self.library = library
        self.account = account ?? .shared
    }

    /// Reads the paper again after a failure or once an AI is connected and allowed. A
    /// provider given here is used for this time only.
    func retry(paper: Paper, with provider: AIProvider? = nil) async {
        switch state {
        case .failed, .needsAI, .needsPermission: state = .idle
        default: return
        }
        await load(paper: paper, with: provider)
    }

    func load(paper: Paper, with choice: AIProvider? = nil) async {
        // Guard against the repeated `.task` fires SwiftUI can issue when a
        // detail view is re-identified during a push animation.
        if case .idle = state {} else { return }
        aiFailure = nil
        deviceFailed = false

        if let saved = library.explanation(for: paper.id) {
            state = .loaded(saved)
            return
        }

        guard let abstract = paper.abstract,
              !abstract.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            state = .unavailable
            return
        }

        if choice == nil, account.provider == nil, device.isReady {
            await readOnDevice(paper)
            return
        }

        guard let provider = choice ?? account.provider else {
            state = .needsAI
            return
        }

        state = .loading
        do {
            guard let explanation = try await account.explain(paper, with: provider) else {
                state = .unavailable
                return
            }
            library.save(explanation)
            state = .loaded(explanation)
        } catch let needed as PermissionNeeded {
            state = .needsPermission(needed.recipient)
        } catch let failure as AIFailure {
            aiFailure = failure
            state = .failed(failure.localizedDescription)
        } catch where Task.isCancelled || error.isCancellation {
            // Left before it finished. Coming back starts it again.
            state = .idle
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Nothing is sent anywhere, so nothing needs allowing. If it can't, no other
    /// AI steps in unless asked.
    private func readOnDevice(_ paper: Paper) async {
        state = .loading
        do {
            guard let verdict = try await device.verdict(for: paper) else { return giveUp() }
            state = .loaded(PaperExplanation(paperID: paper.id, verdict: verdict, isOnDevice: true))
            isWritingDesign = true
            defer { isWritingDesign = false }
            state = .loaded(try await device.finish(paper, verdict: verdict))
        } catch {
            // A verdict that is up stays up, whatever became of the rest.
            if case .loaded = state { return }
            if error.isCancellation || Task.isCancelled { state = .idle } else { giveUp() }
        }
    }

    private func giveUp() {
        deviceFailed = true
        state = .failed("This device's AI couldn't sum this paper up reliably, so nothing is shown. The abstract is below.")
    }
}
