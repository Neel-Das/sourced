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
    let name: String
    let reason: Reason

    init(provider: AIProvider, name: String? = nil, reason: Reason) {
        self.provider = provider
        self.name = provider == .chatGPT ? "ChatGPT" : name ?? "Your AI"
        self.reason = reason
    }

    var errorDescription: String? {
        switch (reason, provider) {
        case (.limitReached, .chatGPT):
            return "You've reached the usage limit on your ChatGPT plan or for this app."
        case (.limitReached, _): return "Your \(name) account has reached its limit."
        case (.disconnected, .chatGPT): return "ChatGPT has signed you out. Connect it again to carry on."
        case (.disconnected, _): return "\(name) no longer accepts your API key. Add a new one to carry on."
        case (.notAccepted, _): return "\(name) didn't accept your sign-in. Try connecting it again."
        case (.notAllowed, .chatGPT): return "Your ChatGPT account can't be used in this app right now."
        case (.notAllowed, _): return "Your \(name) API key isn't allowed to do this."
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

    /// Whether connecting an AI, this one again or another, is the way on.
    var needsConnecting: Bool {
        switch reason {
        case .disconnected, .notAccepted, .notAllowed, .needsCredit: return true
        default: return false
        }
    }

    /// Limits are raised in ChatGPT's own settings, so that is where to send people.
    var usagePage: URL? {
        provider == .chatGPT && reason == .limitReached ? ChatGPT.usagePage : nil
    }
}
