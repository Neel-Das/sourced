import Foundation

/// Why the reader's own AI couldn't answer, in words they can act on.
struct AIFailure: LocalizedError, Equatable {
    enum Reason: Equatable {
        /// A plan, app or spending limit. Waiting a moment won't help.
        case limitReached
        /// The sign-in or key no longer works and has been removed.
        case disconnected
        /// Refused this time, though the sign-in is still on the phone.
        case notAccepted
        /// The account, workspace or region can't be used this way.
        case notAllowed
        case needsCredit
        case busy
        case offline
        case declined
        /// The answer was cut off or couldn't be read.
        case unfinished
        case unexpected
    }

    let provider: AIProvider
    let reason: Reason

    private var name: String { provider == .chatGPT ? "ChatGPT" : "Claude" }

    var errorDescription: String? {
        switch (reason, provider) {
        case (.limitReached, .chatGPT):
            return "You've reached the usage limit on your ChatGPT plan or for this app."
        case (.limitReached, _): return "Your Claude API account has reached its spending limit."
        case (.disconnected, .chatGPT): return "ChatGPT has signed you out. Until you connect it again in Settings, Sourced uses its own AI."
        case (.disconnected, _): return "Claude no longer accepts your API key. Until you add a new one in Settings, Sourced uses its own AI."
        case (.notAccepted, _): return "\(name) didn't accept your sign-in. Try connecting it again in Settings."
        case (.notAllowed, .chatGPT): return "Your ChatGPT account can't be used in this app right now."
        case (.notAllowed, _): return "Your Claude API key isn't allowed to do this."
        case (.needsCredit, _): return "Your \(name) account is out of credit."
        case (.busy, _): return "\(name) is busy right now."
        case (.offline, _): return "Can't reach \(name). Check your connection."
        case (.declined, _): return "\(name) declined to answer this one."
        case (.unfinished, _): return "\(name)'s answer was cut off."
        case (.unexpected, _): return "\(name) couldn't answer this."
        }
    }

    /// Whether the same request could work if simply sent again.
    var isRetryable: Bool {
        switch reason {
        case .busy, .offline, .unfinished, .unexpected: return true
        default: return false
        }
    }

    /// Limits are raised in ChatGPT's own settings, so that is where to send people.
    var usagePage: URL? {
        provider == .chatGPT && reason == .limitReached ? ChatGPT.usagePage : nil
    }
}
