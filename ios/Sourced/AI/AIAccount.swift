import Foundation

/// Which AI writes syntheses and paper breakdowns.
enum AIProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Sourced's own server-side model. No account needed.
    case included
    /// The reader's ChatGPT plan, through Sign in with ChatGPT.
    case chatGPT
    /// The reader's own Anthropic API key.
    case claude

    var id: String { rawValue }

    /// The line under a finished synthesis.
    var credit: String {
        switch self {
        case .included: return "Written with Sourced's AI."
        case .chatGPT: return "Written with your ChatGPT plan."
        case .claude: return "Written with your Claude API key."
        }
    }
}

/// The reader's AI connections. Credentials live in the Keychain and go only
/// to the provider they belong to, never to Sourced's server.
@MainActor
final class AIAccount: ObservableObject {
    static let shared: AIAccount = {
        #if DEBUG
        if let stub = AIStub.account() { return stub }
        #endif
        return AIAccount()
    }()

    /// The one in use. Always one that is connected.
    @Published private(set) var provider: AIProvider = .included
    @Published private(set) var chatGPTEmail: String?
    @Published private(set) var hasClaudeKey = false
    /// ChatGPT accounts that can be signed in to again without registering anew.
    @Published private(set) var knownChatGPTAccounts: [ChatGPTRecord] = []
    /// True the first time a ChatGPT plan is put to use, until acknowledged.
    @Published private(set) var showsPlanNotice = false

    private let store: CredentialStore
    private let defaults: UserDefaults
    private let chatGPT: ChatGPTSession
    private let chatGPTWriter: ChatGPTWriter
    private let claude: ClaudeWriter
    private let makeBrowser: @MainActor () -> SignInBrowser

    private static let providerKey = "ai.provider"
    private static let noticeKey = "ai.sawPlanNotice"

    init(store: CredentialStore = Keychain(), defaults: UserDefaults = .standard,
         http: ProviderHTTP = ProviderHTTP(),
         makeBrowser: @escaping @MainActor () -> SignInBrowser = { SystemBrowser() }) {
        self.store = store
        self.defaults = defaults
        self.makeBrowser = makeBrowser
        chatGPT = ChatGPTSession(store: store, http: http)
        chatGPTWriter = ChatGPTWriter(session: chatGPT, http: http)
        claude = ClaudeWriter(store: store, http: http)
        store.clearIfFreshInstall(defaults)
        reload()
        provider = defaults.string(forKey: Self.providerKey).flatMap(AIProvider.init) ?? .included
        fallBackIfNeeded()
    }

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
        defaults.set(provider.rawValue, forKey: Self.providerKey)
    }

    // MARK: Connecting

    /// Opens the browser to sign in, to a saved account or a new one.
    func connectChatGPT(_ record: ChatGPTRecord? = nil) async throws {
        defer { reload() }
        _ = try await ChatGPTSignIn(session: chatGPT, browser: makeBrowser()).run(record)
        await chatGPTWriter.reset()
        reload()
        use(.chatGPT)
        showsPlanNotice = !defaults.bool(forKey: Self.noticeKey)
        // Choose a model now, so the first synthesis doesn't have to.
        Task { await chatGPTWriter.warmUp() }
    }

    func acknowledgePlanNotice() {
        defaults.set(true, forKey: Self.noticeKey)
        showsPlanNotice = false
    }

    func addClaudeKey(_ key: String) async throws {
        try await claude.add(key)
        reload()
        use(.claude)
    }

    /// Forgets a connection. False if ChatGPT couldn't be told about it.
    @discardableResult
    func disconnect(_ provider: AIProvider) async -> Bool {
        if self.provider == provider { use(.included) }
        var isConfirmed = true
        switch provider {
        case .included: break
        case .claude: store.delete(.claudeKey)
        case .chatGPT:
            // Telling OpenAI can take a while, and it is no longer connected.
            chatGPTEmail = nil
            isConfirmed = await chatGPT.signOut()
            await chatGPTWriter.reset()
        }
        reload()
        return isConfirmed
    }

    /// Drops the accounts remembered for signing in again.
    func forgetChatGPTAccounts() {
        guard !isConnected(.chatGPT) else { return }
        store.delete(.chatGPT)
        reload()
    }

    /// Matches what is shown to what is stored.
    private func reload() {
        var records = ChatGPTSession.records(in: store)
        for i in records.indices {
            records[i].needsSuffix = records.filter { $0.email == records[i].email }.count > 1
        }
        chatGPTEmail = records.first { $0.tokens != nil }?.label
        knownChatGPTAccounts = records
        hasClaudeKey = store.read(.claudeKey) != nil
    }

    private func fallBackIfNeeded() {
        if !isConnected(provider) { use(.included) }
    }

    // MARK: Writing

    private func warmUp(_ provider: AIProvider) async {
        if provider == .chatGPT { await chatGPTWriter.warmUp() }
    }

    private func write(_ prompt: AIPrompt, with provider: AIProvider) async throws -> Data {
        do {
            return try await provider == .claude ? claude.write(prompt) : chatGPTWriter.write(prompt)
        } catch let failure as AIFailure {
            if failure.reason == .disconnected {
                reload()
                fallBackIfNeeded()
            }
            throw failure
        }
    }

    /// Has the chosen AI write a synthesis. Sourced's server writes the prompt
    /// and checks the answer either way.
    func summarize(query: String, papers: [Paper], with provider: AIProvider,
                   api: APIClient) async throws -> SummaryResponse {
        guard provider != .included else { return try await api.summarize(query: query, papers: papers) }
        async let ready: Void = warmUp(provider)
        let prepared = try await api.prepareSummary(query: query, papers: papers)
        await ready
        guard let prompt = prepared.prompt else {
            return SummaryResponse(status: "insufficient_evidence", query: query, message: prepared.message)
        }
        let answer = try await write(prompt, with: provider)
        // The answer cites papers by their place in the list the server chose.
        let used = prepared.paperIDs.map { ids in ids.compactMap { id in papers.first { $0.id == id } } }
        return try await api.finishSummary(query: query, papers: used ?? papers, output: answer)
    }

    /// Nil when the paper has no text to read.
    func explain(_ paper: Paper, with provider: AIProvider, api: APIClient) async throws -> PaperExplanation? {
        guard provider != .included else { return try await api.explain(paper) }
        async let ready: Void = warmUp(provider)
        let prepared = try await api.prepareExplanation(paper)
        await ready
        guard let prompt = prepared.prompt else { return nil }
        let answer = try await write(prompt, with: provider)
        return try await api.finishExplanation(paper, output: answer,
                                               readFullText: prepared.readFullText ?? false)
    }
}
