import SwiftUI
import SwiftData

@main
struct SourcedApp: App {
    var body: some Scene {
        WindowGroup {
            BrowseScreen()
                .tint(Theme.link)
        }
        .modelContainer(for: SearchHistoryItem.self)
    }
}

