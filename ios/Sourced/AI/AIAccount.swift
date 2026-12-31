import Foundation
import PaperSources
import PaperWriting
import SearchModels

/// Which AI writes syntheses and paper breakdowns.
enum AIProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    /// The reader's ChatGPT plan, through Sign in with ChatGPT.
    case chatGPT
    /// The reader's own API key, from any company.
    case key

    var id: String { rawValue }
}

/// A company about to get someone's question, as the permission page names it.
struct AIRecipient: Identifiable, Equatable, Sendable {
    let provider: AIProvider
    /// What permission is remembered by: another company needs its own.
    let id: String
    /// The AI, as the reader knows it.
    let name: String
    let owner: String
    let privacyPage: URL?
    var warning: String?
}

/// Thrown instead of sending anything before the reader has agreed to it.
struct PermissionNeeded: Error { let recipient: AIRecipient }

/// The reader's AI connections. Credentials live in the Keychain and go only
/// to the provider they belong to.
@MainActor
final class AIAccount: ObservableObject {
    static let shared: AIAccount = {
        #if DEBUG
        if let stub = AIStub.account() { return stub }
        #endif
        return AIAccount()
    }()

    /// The one in use. Nil until the reader connects one and after they
    /// disconnect it: another that is connected isn't used without asking.
    @Published private(set) var provider: AIProvider?
    @Published private(set) var chatGPTEmail: String?
    @Published private(set) var savedKey: SavedKey?
    /// ChatGPT accounts that can be signed in to again without registering anew.
    @Published private(set) var knownChatGPTAccounts: [ChatGPTRecord] = []
    /// True the first time a ChatGPT plan is put to use, until acknowledged.
    @Published private(set) var showsPlanNotice = false

    private let store: CredentialStore
    private let defaults: UserDefaults
    private let chatGPT: ChatGPTSession
    private let chatGPTWriter: ChatGPTWriter
    private let keyWriter: KeyWriter
    private let makeBrowser: @MainActor () -> SignInBrowser
    private let findFullText: FullTextFinder

    private static let providerKey = "ai.provider"
    private static let permittedKey = "ai.permitted"
    private static let noticeKey = "ai.sawPlanNotice"

    init(store: CredentialStore = Keychain(), defaults: UserDefaults = .standard,
         http: ProviderHTTP = ProviderHTTP(),
         findFullText: @escaping FullTextFinder = AIAccount.freeFullText,
         makeBrowser: @escaping @MainActor () -> SignInBrowser = { SystemBrowser() }) {
        self.store = store
        self.defaults = defaults
        self.makeBrowser = makeBrowser
        self.findFullText = findFullText
        chatGPT = ChatGPTSession(store: store, http: http)
        chatGPTWriter = ChatGPTWriter(session: chatGPT, http: http)
        keyWriter = KeyWriter(store: store, http: http)
        store.clearIfFreshInstall(defaults)
        reload()
        // Called "claude" when only Claude's keys worked.
        provider = defaults.string(forKey: Self.providerKey).flatMap { $0 == "claude" ? .key : AIProvider(rawValue: $0) }
        stopIfDisconnected()
    }

    func isConnected(_ provider: AIProvider) -> Bool {
        switch provider {
        case .chatGPT: return chatGPTEmail != nil
        case .key: return savedKey != nil
        }
    }

    func name(of provider: AIProvider) -> String {
        provider == .chatGPT ? "ChatGPT" : savedKey?.company?.name ?? "Your AI"
    }

    // MARK: Permission

    /// Who would get what is sent. Nil if it isn't connected.
    func recipient(for provider: AIProvider) -> AIRecipient? {
        switch provider {
        case .chatGPT:
            guard isConnected(.chatGPT) else { return nil }
            return AIRecipient(provider: .chatGPT, id: "chatGPT", name: "ChatGPT", owner: "OpenAI",
                               privacyPage: URL(string: "https://openai.com/policies/privacy-policy/"))
        case .key:
            guard let company = savedKey?.company else { return nil }
            let isOther = company.id == KeyCompany.otherID
            return AIRecipient(provider: .key, id: isOther ? "other:\(company.owner)" : company.id, name: company.name,
                               owner: company.owner, privacyPage: isOther ? nil : URL(string: company.privacyPage), warning: company.warning)
        }
    }

    private var permitted: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.permittedKey) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: Self.permittedKey) }
    }

    func allow(_ recipient: AIRecipient) { permitted.insert(recipient.id) }

    private func checkPermission(_ provider: AIProvider) throws {
        if let recipient = recipient(for: provider), !permitted.contains(recipient.id) { throw PermissionNeeded(recipient: recipient) }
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

    func addKey(_ key: String, company: KeyCompany, model: String = "") async throws {
        try await keyWriter.add(key, company: company, model: model)
        reload()
        use(.key)
    }

    /// Forgets a connection. False if ChatGPT couldn't be told about it.
    @discardableResult
    func disconnect(_ provider: AIProvider) async -> Bool {
        // Connecting it again asks again.
        if let recipient = recipient(for: provider) { permitted.remove(recipient.id) }
        if self.provider == provider { stop() }
        var isConfirmed = true
        switch provider {
        case .key: store.delete(.apiKey)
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
        savedKey = keyWriter.saved
    }

    private func stopIfDisconnected() {
        if let provider, !isConnected(provider) { stop() }
    }

    private func stop() {
        provider = nil
        defaults.removeObject(forKey: Self.providerKey)
    }

    // MARK: Writing

    private func warmUp(_ provider: AIProvider) async {
        if provider == .chatGPT { await chatGPTWriter.warmUp() }
    }

    private func write(_ prompt: AIPrompt, with provider: AIProvider) async throws -> Data {
        // The key may have become another company's while a paper was fetched.
        try checkPermission(provider)
        do {
            return try await provider == .key ? keyWriter.write(prompt) : chatGPTWriter.write(prompt)
        } catch let failure as AIFailure {
            if failure.reason == .disconnected {
                reload()
                stopIfDisconnected()
            }
            throw failure
        }
    }

    /// Has the chosen AI write a synthesis. The phone writes the prompt and
    /// checks the answer.
    func summarize(query: String, papers: [Paper], with provider: AIProvider) async throws -> SummaryResponse {
        try checkPermission(provider)
        let name = name(of: provider)
        let (prompt, records) = try await Self.synthesisPrompt(query, papers)
        let answer = try await write(prompt, with: provider)
        var response = await Self.checked(answer, query: query, papers: papers, records: records)
        response.writer = provider == .chatGPT ? "chatGPT" : "key:\(name)"
        return response
    }

    /// Nil when the paper has no text to read.
    func explain(_ paper: Paper, with provider: AIProvider) async throws -> PaperExplanation? {
        try checkPermission(provider)
        async let ready: Void = warmUp(provider)
        let record = try PaperRecord(paper)
        let fullText = await findFullText(record)
        await ready
        try Task.checkCancellation()
        guard let prompt = breakdownPrompt(for: record, fullText: fullText) else { return nil }
        let found = checkedBreakdown(try await write(AIPrompt(prompt), with: provider))
        return PaperExplanation(paperID: paper.id, verdict: found.verdict, design: found.design,
                                purpose: found.purpose, readFullText: fullText != nil)
    }

    // Neither has any business on the main thread.

    private nonisolated static func synthesisPrompt(_ query: String, _ papers: [Paper]) async throws -> (AIPrompt, [PaperRecord]) {
        let records = try papers.map(PaperRecord.init)
        return (AIPrompt(PaperWriting.synthesisPrompt(question: query, papers: records)), records)
    }

    private nonisolated static func checked(_ answer: Data, query: String, papers: [Paper],
                                            records: [PaperRecord]) async -> SummaryResponse {
        let found = checkedSynthesis(answer, papers: records)
        guard !found.claims.isEmpty else {
            return SummaryResponse(status: "insufficient_evidence", query: query, message:
                "These papers don't have enough directly relevant evidence to answer this question.")
        }
        return SummaryResponse(status: "ok", query: query, claims: found.claims.map(SummaryClaim.init),
                               conflictsNoted: found.hasConflicts, caveats: found.caveats, citedPapers: papers)
    }

    /// The best free copy of a paper, or nil when only the abstract can be read.
    typealias FullTextFinder = @Sendable (PaperRecord) async -> String?
    nonisolated static let freeFullText: FullTextFinder = {
        await PaperTextReader(contact: .sourced).fullText(for: $0)
    }
}

extension SourceContact {
    /// The project's own address, for Unpaywall alone, which requires one.
    static let sourced = SourceContact(email: "sourcedhelper@gmail.com")
}

private extension PaperRecord {
    /// Both have the same JSON.
    init(_ paper: Paper) throws {
        self = try JSONDecoder().decode(PaperRecord.self, from: JSONEncoder().encode(paper))
    }
}

private extension SummaryClaim {
    init(_ claim: Claim) {
        self.init(text: claim.text, citationIndexes: claim.citations,
                  significance: Significance(rawValue: claim.significance.rawValue) ?? .notReported)
    }
}
