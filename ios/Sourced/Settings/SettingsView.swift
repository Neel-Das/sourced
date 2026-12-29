import SwiftUI

/// Presented as a sheet from the home screen and from the tab overview.
struct SettingsView: View {
    @ObservedObject private var account: AIAccount = .shared
    @ObservedObject private var preferences: Preferences = .shared
    @Environment(\.dismiss) private var dismiss

    @State private var usage: Library.Usage?
    @State private var showIntroduction = false

    private enum Page: Hashable { case ai, topics, storage, method, privacy, credits }

    var body: some View {
        NavigationStack {
            SettingsPage(title: "Settings") {
                VStack(spacing: 0) {
                    row("AI", value: account.provider.settingsName, page: .ai, id: "ai")
                    Rule()
                    row("Topics", value: topics, page: .topics, id: "topics")
                    Rule()
                    row("Saved on this phone", value: saved, page: .storage, id: "storage")
                }

                VStack(spacing: 0) {
                    row("How Sourced works", page: .method, id: "method")
                    Rule()
                    row("Privacy", page: .privacy, id: "privacy")
                    Rule()
                    row("Credits", page: .credits, id: "credits")
                    Rule()
                    Button { showIntroduction = true } label: {
                        SettingsRow(title: "See the introduction again")
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("settings.introduction")
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Sourced is not medical advice. Talk to a doctor before making decisions about your health.")
                        .accessibilityIdentifier("settings.disclaimer")
                    Text(Self.version)
                        .accessibilityIdentifier("settings.version")
                }
                .metaText()
                .foregroundStyle(Theme.muted)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton { dismiss() }
                        .accessibilityIdentifier("settings.close")
                }
            }
            .navigationDestination(for: Page.self, destination: destination)
            // Also runs on the way back from a page that may have cleared some.
            .onAppear(perform: measure)
        }
        .presentationCornerRadius(30)
        // Seeing it again is only a look: finishing changes nothing.
        .fullScreenCover(isPresented: $showIntroduction) {
            OnboardingView { showIntroduction = false }
        }
    }

    @ViewBuilder
    private func destination(_ page: Page) -> some View {
        switch page {
        case .ai: SettingsPage(title: "AI") { AIConnectView() }
        case .topics: TopicsView()
        case .storage: StorageView()
        case .method: MethodView()
        case .privacy: PrivacyView()
        case .credits: CreditsView()
        }
    }

    private func row(_ title: String, value: String = "", page: Page, id: String) -> some View {
        NavigationLink(value: page) { SettingsRow(title: title, value: value) }
            .buttonStyle(RowPressStyle())
            .accessibilityIdentifier("settings.\(id)")
    }

    private var topics: String {
        let chosen = Interest.allCases.filter(preferences.interests.contains)
        switch chosen.count {
        case 0, Interest.allCases.count: return "All"
        case 1, 2: return chosen.map(\.title).joined(separator: ", ")
        default: return "\(chosen.count) chosen"
        }
    }

    private var saved: String {
        guard let usage else { return "" }
        return usage.isEmpty ? "Nothing yet" : usage.sizeLabel
    }

    private func measure() {
        Task { usage = await Task.detached { Library.shared.usage() }.value }
    }

    private static let version: String = {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "Version \(version) (\(build))"
    }()
}

private extension AIProvider {
    var settingsName: String {
        switch self {
        case .included: return "Sourced's AI"
        case .chatGPT: return "ChatGPT"
        case .claude: return "Claude"
        }
    }
}

extension Library.Usage {
    var sizeLabel: String {
        bytes.formatted(.byteCount(style: .file, spellsOutZero: false))
    }
}

// MARK: Shared pieces

/// A dark gray page that scrolls at any text size.
struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.margin)
                .padding(.top, 12)
                .padding(.bottom, 32)
        }
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One line of settings: what it is, how it stands, and that it opens.
struct SettingsRow: View {
    let title: String
    var value = ""
    var opens = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Side by side, two long values squeeze each other once text is large.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 12))
        HStack(spacing: 10) {
            layout {
                Text(title)
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !value.isEmpty {
                    Text(value)
                        .foregroundStyle(Theme.muted)
                        .monospacedDigit()
                }
            }
            .metaText(17)
            .multilineTextAlignment(.leading)
            if opens {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.faint)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 14)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
