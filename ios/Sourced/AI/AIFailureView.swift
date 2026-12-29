import SwiftUI

/// What to do when the reader's own AI couldn't answer. Never has Sourced's
/// answer in its place: which AI reads their question is the reader's choice.
struct AIFailureActions: View {
    let failure: AIFailure
    let onRetry: () -> Void
    let onUseIncluded: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        FlowRow(spacing: 10) {
            // A limit can be raised, so that comes first. Otherwise getting an
            // answer at all matters most.
            if let page = failure.usagePage {
                Button("Manage usage") { openURL(page) }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityHint("Opens ChatGPT settings")
                    .accessibilityIdentifier("ai.failure.usage")
                useIncluded.buttonStyle(GlassPillStyle())
            } else {
                useIncluded.buttonStyle(PillButtonStyle())
            }
            if failure.isRetryable {
                Button("Try again", action: onRetry)
                    .buttonStyle(GlassPillStyle())
                    .accessibilityIdentifier("ai.failure.retry")
            }
        }
    }

    private var useIncluded: some View {
        Button("Use Sourced's AI instead", action: onUseIncluded)
            .accessibilityIdentifier("ai.failure.included")
    }
}

/// The same failure as a page of its own.
struct AIFailureView: View {
    let failure: AIFailure
    let onRetry: () -> Void
    let onUseIncluded: () -> Void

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
            AIFailureActions(failure: failure, onRetry: onRetry, onUseIncluded: onUseIncluded)
        }
        .padding(.horizontal, Theme.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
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
