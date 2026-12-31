import SwiftUI

/// Choosing and connecting an AI. Shown in onboarding and in Settings, so it
/// brings no background, title or navigation of its own.
struct AIConnectView: View {
    @ObservedObject var account: AIAccount = .shared

    @State private var signIn: Task<Void, Never>?
    @State private var isEndingChatGPT = false
    @State private var problem: String?
    @State private var addsKey = false
    @State private var picksAccount = false
    @State private var removing: AIProvider?
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Lines up with the rows' text, which gives up its icon at the largest sizes.
    private var textInset: CGFloat { typeSize.isAccessibilitySize ? 0 : 38 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AIRow(symbol: "person.crop.circle", title: "Your ChatGPT plan",
                  detail: chatGPTDetail,
                  action: chatGPTAction,
                  isActive: account.provider == .chatGPT, isWorking: isChatGPTBusy, id: "chatGPT",
                  onTap: tapChatGPT) {
                if account.isConnected(.chatGPT), !isChatGPTBusy { menu(.chatGPT) }
            }
            .confirmationDialog("Continue with ChatGPT", isPresented: $picksAccount, titleVisibility: .visible) {
                ForEach(account.knownChatGPTAccounts) { record in
                    Button(record.label) { connect(record) }
                }
                Button("Use a different account") { connect(nil) }
                Button("Forget saved accounts", role: .destructive) { account.forgetChatGPTAccounts() }
            }
            if account.provider == .chatGPT {
                Button("Manage usage") { openURL(ChatGPT.usagePage) }
                    .metaText(15, weight: .medium)
                    .foregroundStyle(.tint)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .buttonStyle(RowPressStyle())
                    .padding(.leading, textInset)
                    .padding(.top, -12)
                    .padding(.bottom, 6)
                    .accessibilityHint("Opens ChatGPT settings")
                    .accessibilityIdentifier("ai.manageUsage")
            }
            if let problem {
                Text(problem)
                    .metaText(15)
                    .foregroundStyle(Theme.score(0))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, textInset)
                    .padding(.bottom, 16)
                    .transition(.opacity)
                    .accessibilityIdentifier("ai.problem")
            }
            Rule()
            AIRow(symbol: "key", title: "Your own API key",
                  detail: keyDetail,
                  action: account.savedKey == nil ? "Add a key" : nil,
                  isActive: account.provider == .key, id: "key",
                  onTap: { account.savedKey == nil ? (addsKey = true) : account.use(.key) }) {
                if account.savedKey != nil { menu(.key) }
            }
            Rule()
            Text(OnDeviceReader.shared.isReady
                 ? "The AI built into this device sums up papers, free and without sending anything. Connect one here for syntheses. "
                    + "It takes over papers too. Your question and the papers' text go straight from this device to that company."
                 : "Your AI writes the syntheses and paper breakdowns. Your question and the papers' text "
                    + "go straight from this phone to that company. Searching works without one.")
                .metaText()
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 16)
        }
        .animation(Motion.state, value: account.provider)
        .animation(Motion.state, value: problem)
        .sensoryFeedback(.selection, trigger: account.provider)
        .onChange(of: problem) { _, new in
            if let new { AccessibilityNotification.Announcement(new).post() }
        }
        .sheet(isPresented: $addsKey) { KeySheet(account: account) }
        .alert(removing == .key ? "Remove your \(account.name(of: .key)) API key?" : "Disconnect ChatGPT?",
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { provider in
            Button(provider == .key ? "Remove" : "Disconnect", role: .destructive) { disconnect(provider) }
            Button("Cancel", role: .cancel) {}
        } message: { provider in
            Text(provider == .key
                 ? "It will be deleted from this phone. The key itself keeps working until you delete it at \(account.savedKey?.company?.owner ?? "its company")."
                 : "Sourced will be signed out. Searching and everything saved on this phone keep working.")
        }
        .alert("You're using your ChatGPT plan",
               isPresented: Binding(get: { account.showsPlanNotice },
                                    set: { if !$0 { account.acknowledgePlanNotice() } })) {
            Button("Got it") { account.acknowledgePlanNotice() }
        } message: {
            Text("Syntheses and paper breakdowns in Sourced now use your plan. You can manage usage in ChatGPT settings.")
        }
        .onDisappear { signIn?.cancel() }
    }

    // MARK: ChatGPT

    private var isChatGPTBusy: Bool { signIn != nil || isEndingChatGPT }

    private var chatGPTDetail: String {
        guard let email = account.chatGPTEmail else {
            return "Use the AI usage your plan already includes."
        }
        return account.provider == .chatGPT ? "Using ChatGPT plan\n\(email)" : email
    }

    private var keyDetail: String {
        guard let saved = account.savedKey, let company = saved.company else {
            return "From Claude, Gemini, Groq, OpenAI or any other AI company. They bill you, though some have free plans."
        }
        let biller = company.name == company.owner ? "billed to your account" : "billed by \(company.owner)"
        return "\(company.name), \(biller)\n\(saved.model)"
    }

    private var chatGPTAction: String? {
        if signIn != nil { return "Signing in" }
        return account.isConnected(.chatGPT) || isEndingChatGPT ? nil : "Continue with ChatGPT"
    }

    private func tapChatGPT() {
        problem = nil
        if account.isConnected(.chatGPT) {
            account.use(.chatGPT)
        } else if account.knownChatGPTAccounts.isEmpty {
            connect(nil)
        } else {
            picksAccount = true
        }
    }

    private func connect(_ record: ChatGPTRecord?) {
        guard signIn == nil else { return }
        problem = nil
        signIn = Task {
            defer { signIn = nil }
            do { try await account.connectChatGPT(record) }
            catch where error.isCancellation {}
            // Closing the browser has no description: they know what they did.
            catch { problem = (error as? LocalizedError)?.errorDescription }
        }
    }

    private func disconnect(_ provider: AIProvider) {
        problem = nil
        isEndingChatGPT = provider == .chatGPT
        Task {
            let isConfirmed = await account.disconnect(provider)
            isEndingChatGPT = false
            if !isConfirmed {
                problem = "Signed out on this phone, but ChatGPT couldn't be told. "
                    + "You can also disconnect Sourced in ChatGPT settings."
            }
        }
    }

    private func menu(_ provider: AIProvider) -> some View {
        Menu {
            if provider == .key { Button("Use a different key", systemImage: "key") { addsKey = true } }
            Button(provider == .key ? "Remove key" : "Disconnect",
                   systemImage: "minus.circle", role: .destructive) { removing = provider }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.muted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(provider == .key ? "API key options" : "ChatGPT options")
        .accessibilityIdentifier("ai.\(provider.rawValue).options")
    }
}

/// One AI: what it is, how it stands, and a check if it is the one in use.
private struct AIRow<Accessory: View>: View {
    let symbol: String
    let title: String
    let detail: String
    /// What tapping does, when that isn't simply choosing it.
    var action: String?
    let isActive: Bool
    var isWorking = false
    let id: String
    let onTap: () -> Void
    @ViewBuilder var accessory: () -> Accessory

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Button(action: onTap) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: symbol)
                            .font(.system(size: 17))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 26)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .metaText(17, weight: .medium)
                            .foregroundStyle(Theme.ink)
                        Text(detail)
                            .metaText(15)
                            .foregroundStyle(Theme.muted)
                        if let action {
                            Text(action)
                                .metaText(15, weight: .medium)
                                .foregroundStyle(.tint)
                                .padding(.top, 5)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .disabled(isWorking)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            .accessibilityIdentifier("ai.\(id)")
            accessory()
            // Its own column, so the check stands in the same place on every row.
            ZStack {
                if isWorking {
                    ProgressView()
                } else {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .opacity(isActive ? 1 : 0)
                }
            }
            .frame(width: 24)
            .contentShape(Rectangle())
            .onTapGesture { if !isWorking { onTap() } }
            .accessibilityHidden(true)
        }
    }
}

extension AIRow where Accessory == EmptyView {
    init(symbol: String, title: String, detail: String, isActive: Bool, id: String,
         onTap: @escaping () -> Void) {
        self.init(symbol: symbol, title: title, detail: detail, isActive: isActive, id: id,
                  onTap: onTap) { EmptyView() }
    }
}
