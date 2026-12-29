import SwiftUI

/// Choosing and connecting an AI. Shown in onboarding and in Settings, so it
/// brings no background, title or navigation of its own.
struct AIConnectView: View {
    @ObservedObject var account: AIAccount = .shared

    var body: some View { EmptyView() }
}
