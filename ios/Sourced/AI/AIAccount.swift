import Foundation

/// Which AI writes syntheses and paper breakdowns.
enum AIProvider: String, CaseIterable, Identifiable {
    /// Sourced's own server-side model. No account needed.
    case included
    /// The reader's ChatGPT plan, through Sign in with ChatGPT.
    case chatGPT
    /// The reader's own Anthropic API key.
    case claude

    var id: String { rawValue }
}

/// The reader's AI connections. Credentials live in the Keychain and go only
/// to the provider they belong to, never to Sourced's server.
@MainActor
final class AIAccount: ObservableObject {
    static let shared = AIAccount()

    /// The one in use. Always one that is connected.
    @Published private(set) var provider: AIProvider = .included
    @Published private(set) var chatGPTEmail: String?
    @Published private(set) var hasClaudeKey = false

    func isConnected(_ provider: AIProvider) -> Bool {
        switch provider {
        case .included: return true
        case .chatGPT: return chatGPTEmail != nil
        case .claude: return hasClaudeKey
        }
    }

    func use(_ provider: AIProvider) {
        guard isConnected(provider) else { return }
        self.provider = provider
    }
}
