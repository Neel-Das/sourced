import SwiftUI

/// Adding an API key from any AI company.
struct KeySheet: View {
    let account: AIAccount

    @State private var key = ""
    /// The company picked by hand. How a key starts can settle it instead.
    @State private var picked: String?
    @State private var address = ""
    @State private var model = ""
    @State private var problem: String?
    @State private var check: Task<Void, Never>?
    /// What the problem on screen is about.
    @State private var checked = ""
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isTyping: Bool

    private var recognized: KeyCompany? {
        picked == KeyCompany.otherID ? nil : KeyCompany.recognizing(key.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    private var isOther: Bool { picked == KeyCompany.otherID }
    private var company: KeyCompany? {
        recognized ?? picked.flatMap { KeyCompany.with(id: $0, address: address) }
    }
    private var companyLabel: String {
        isOther ? "Another company" : company?.name ?? "Choose the company"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Headline(primary: "Add your API key.",
                             secondary: "From any AI company. They bill you for what you use.")

                    HStack(spacing: 10) {
                        SecureField("Paste or type your key", text: $key)
                            .submitLabel(.done)
                            .focused($isTyping)
                            .onSubmit(add)
                            .modifier(KeyFieldStyle())
                            .accessibilityLabel("API key")
                            .accessibilityIdentifier("ai.key.field")
                        // The system's own button, so pasting needs no permission alert.
                        PasteButton(payloadType: String.self) { found in
                            guard let text = found.first else { return }
                            Task { @MainActor in
                                key = text
                                // Otherwise the company is still to be chosen.
                                if company != nil { add() }
                            }
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.capsule)
                        .tint(Color.white.opacity(0.16))
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("ai.key.paste")
                    }

                    companyMenu

                    if isOther {
                        // Verbatim, or the address is drawn as a link.
                        TextField(text: $address, prompt: Text(verbatim: "Address, like https://api.example.com/v1")) { Text("Address") }
                            .keyboardType(.URL)
                            .modifier(KeyFieldStyle())
                            .accessibilityLabel("Address")
                            .accessibilityIdentifier("ai.key.address")
                        TextField("Model, if you know it", text: $model)
                            .modifier(KeyFieldStyle())
                            .accessibilityLabel("Model")
                            .accessibilityIdentifier("ai.key.model")
                    }

                    if let problem {
                        Text(problem)
                            .metaText(15)
                            .foregroundStyle(Theme.score(0))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ai.key.problem")
                    }

                    HStack(spacing: 14) {
                        Button("Add key", action: add)
                            .buttonStyle(PillButtonStyle())
                            .disabled(key.isBlank || check != nil)
                            .opacity(key.isBlank ? 0.4 : 1)
                            .accessibilityIdentifier("ai.key.add")
                        if check != nil { ProgressView().accessibilityLabel("Checking the key") }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(note)
                            .metaText()
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if let company, !isOther, let page = URL(string: company.keysPage) {
                            Link(destination: page) {
                                Text("Create a key at \(page.host() ?? company.name)")
                                    .metaText(15, weight: .medium)
                                    .foregroundStyle(.tint)
                                    .multilineTextAlignment(.leading)
                                    .frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("ai.key.create")
                        }
                    }
                }
                .padding(.horizontal, Theme.margin)
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Theme.paper.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton { dismiss() }
                        .accessibilityIdentifier("ai.key.close")
                }
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(30)
        .presentationBackground(Theme.paper)
        .animation(Motion.state, value: problem)
        .animation(Motion.state, value: picked)
        .onChange(of: key) { if key != checked { problem = nil } }
        .onChange(of: picked) { problem = nil }
        .onChange(of: address) { problem = nil }
        .onAppear { isTyping = true }
        .onDisappear {
            check?.cancel()
            key = ""
            checked = ""
        }
    }

    private var companyMenu: some View {
        Menu {
            Picker("Company", selection: Binding(get: { recognized?.id ?? picked }, set: { picked = $0 })) {
                ForEach(KeyCompany.listed) { Text($0.name).tag(Optional($0.id)) }
                Text("Another company").tag(Optional(KeyCompany.otherID))
            }
        } label: {
            HStack(spacing: 8) {
                Text(companyLabel)
                    .metaText(17)
                    .foregroundStyle(company == nil && !isOther ? Theme.muted : Theme.ink)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Theme.tile, in: Capsule())
            .contentShape(Capsule())
        }
        .accessibilityLabel("Company")
        .accessibilityValue(companyLabel)
        .accessibilityIdentifier("ai.key.company")
    }

    private var note: String {
        if isOther {
            return "Works with any service that uses OpenAI's chat format. The key is kept on this phone and sent only to that address."
        }
        guard let company else { return "The key is kept on this phone and sent only to the company it's from." }
        let kept = "The key is kept on this phone and sent only to \(company.owner)."
        return company == .anthropic ? "Anthropic doesn't let other apps use a Claude subscription, so this needs a key. \(kept)" : kept
    }

    private func add() {
        guard check == nil, !key.isBlank else { return }
        checked = key
        guard let company else {
            return show(isOther ? KeyWriter.KeyError.notAnAddress : .whose)
        }
        check = Task {
            defer { check = nil }
            do {
                try await account.addKey(key, company: company, model: isOther ? model : "")
                dismiss()
            } catch where error.isCancellation {
            } catch {
                show(error)
            }
        }
    }

    private func show(_ error: Error) {
        problem = error.localizedDescription
        AccessibilityNotification.Announcement(error.localizedDescription).post()
    }
}

private struct KeyFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .metaText(17)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(Theme.tile, in: Capsule())
    }
}
