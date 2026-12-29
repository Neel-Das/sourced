import SwiftUI

/// First launch. Also reachable from Settings, to see again.
struct OnboardingView: View {
    let onFinish: () -> Void

    var body: some View { Color.clear.onAppear(perform: onFinish) }
}
