import SwiftUI

/// What to do when the reader's own AI couldn't answer. Another they have
/// connected is offered, never used by itself: which AI reads their question,
/// and what that costs them, is the reader's choice.
struct AIFailureActions: View {
    let failure: AIFailure
    let onRetry: () -> Void
    let onSwitch: (AIProvider) -> Void

    @ObservedObject private var account: AIAccount = .shared
    @State private var connects = false
    @Environment(\.openURL) private var openURL

    private var other: AIProvider? {
        AIProvider.allCases.first { $0 != failure.provider && account.isConnected($0) }
    }

    var body: some View {
        FlowRow(spacing: 10) {
            if let page = failure.usagePage {
                Button("Manage usage") { openURL(page) }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityHint("Opens ChatGPT settings")
                    .accessibilityIdentifier("ai.failure.usage")
            }
            if failure.needsConnecting {
                Button("Connect an AI") { connects = true }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityIdentifier("ai.failure.connect")
            }
            if failure.isRetryable {
                Button("Try again", action: onRetry)
                    .buttonStyle(PillButtonStyle())
                    .accessibilityIdentifier("ai.failure.retry")
            }
            if let other {
                Button("Use \(account.name(of: other)) instead") { onSwitch(other) }
                    .buttonStyle(GlassPillStyle())
                    .accessibilityIdentifier("ai.failure.other")
            }
        }
        .sheet(isPresented: $connects) {
            AIConnectSheet { if account.provider != nil { onRetry() } }
        }
    }
}

/// The same failure as a page of its own.
struct AIFailureView: View {
    let failure: AIFailure
    let onRetry: () -> Void
    let onSwitch: (AIProvider) -> Void

    var body: some View {
        // Centred, until large text needs the room; then it starts at the top.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content.padding(.vertical, 20) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 22) {
            Headline(primary: failure.usagePage == nil ? "That didn't work." : "Usage limit reached.",
                     secondary: failure.localizedDescription)
            AIFailureActions(failure: failure, onRetry: onRetry, onSwitch: onSwitch)
        }
        .padding(.horizontal, Theme.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Choosing an AI without leaving the page that needs one.
struct AIConnectSheet: View {
    /// Runs once it is closed, whatever was chosen.
    let onClose: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsPage(title: "AI") { AIConnectView() }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        CloseButton { dismiss() }
                            .accessibilityIdentifier("ai.connect.close")
                    }
                }
        }
        .presentationCornerRadius(30)
        .onDisappear(perform: onClose)
    }
}

/// The quieter of two choices, the same size as the solid pill.
struct GlassPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 20)
            .frame(minHeight: 48)
            .contentShape(Capsule())
            .floatingGlass(in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.press(configuration.isPressed), value: configuration.isPressed)
    }
}
