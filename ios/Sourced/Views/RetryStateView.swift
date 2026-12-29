import SwiftUI

struct RetryStateView: View {
    let message: String
    let retryable: Bool
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Headline(primary: "That didn't work.", secondary: message)
            if retryable {
                Button("Try again", action: onRetry)
                    .buttonStyle(PillButtonStyle())
            }
        }
        .padding(.horizontal, Theme.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
