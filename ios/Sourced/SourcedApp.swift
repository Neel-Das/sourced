import SwiftUI
import SwiftData

@main
struct SourcedApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: SearchHistoryItem.self)
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            SearchScreen()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
            HistoryScreen()
                .tabItem { Label("History", systemImage: "clock") }
        }
        // One restrained accent across the app; no system blue.
        .tint(Theme.link)
    }
}
