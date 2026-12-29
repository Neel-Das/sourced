import SwiftUI

struct RetryStateView: View {
    let message: String
    let retryable: Bool
    let onRetry: () -> Void

    var body: some View {
        // Centred, until large text needs the room to scroll.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content.padding(.vertical, 20) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 22) {
            Headline(primary: "That didn't work.", secondary: message)
            if retryable {
                Button("Try again", action: onRetry)
                    .buttonStyle(PillButtonStyle())
                    .accessibilityIdentifier("retry")
            }
        }
        .padding(.horizontal, Theme.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
