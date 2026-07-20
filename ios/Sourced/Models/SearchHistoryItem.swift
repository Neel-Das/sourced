import Foundation
import SwiftData

/// Local-only cache of past queries (SwiftData). Tapping a row re-runs the
/// search. No accounts, no sync — MVP is local-cache-only beyond this.
@Model
final class SearchHistoryItem {
    @Attribute(.unique) var query: String
    var lastRun: Date
    var resultCount: Int
    var hadResults: Bool

    init(query: String, lastRun: Date = .now, resultCount: Int = 0, hadResults: Bool = true) {
        self.query = query
        self.lastRun = lastRun
        self.resultCount = resultCount
        self.hadResults = hadResults
    }
}
