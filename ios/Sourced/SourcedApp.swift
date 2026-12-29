import SwiftUI
import SwiftData

@main
struct SourcedApp: App {
    @StateObject private var preferences = Preferences.shared

    var body: some Scene {
        WindowGroup {
            ZStack {
                if preferences.hasOnboarded {
                    // Already in place when the introduction fades, under the
                    // same sky, so only the search panel seems to move.
                    BrowseScreen()
                        .transition(.identity)
                } else {
                    OnboardingView {
                        withAnimation(Motion.panel) { preferences.hasOnboarded = true }
                    }
                    .transition(.opacity)
                    .zIndex(1)
                }
            }
            .tint(Theme.link)
        }
        .modelContainer(for: SearchHistoryItem.self)
    }
}
