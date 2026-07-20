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
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
        }
    }
}
