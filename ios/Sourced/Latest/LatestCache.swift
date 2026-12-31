import Foundation
import PaperSources

/// The top of each topic's list as last loaded, so the page opens at once and
/// without a connection. What was typed is never kept.
actor LatestCache {
    static let shared = LatestCache(file: savedFile)
    private static let savedFile = URL.applicationSupportDirectory.appending(path: "Latest/latest.json")

    /// Whether this phone keeps any list.
    static var hasSaved: Bool { FileManager.default.fileExists(atPath: savedFile.path) }

    struct Saved: Codable, Equatable, Sendable {
        var items: [LatestItem]
        var date: Date
    }

    /// Per topic, which bounds the file.
    static let most = 25

    private let file: URL
    init(file: URL) { self.file = file }

    func list(for topic: LatestTopic) -> Saved? { all[topic.rawValue] }

    func save(_ items: [LatestItem], for topic: LatestTopic, date: Date = .now) {
        var lists = all
        lists[topic.rawValue] = Saved(items: Array(items.prefix(Self.most)), date: date)
        // Losing it only costs a wait next time, so it is never an error.
        guard let data = try? JSONEncoder().encode(lists) else { return }
        var folder = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Like other saved research, it can be fetched again.
        var unbacked = URLResourceValues()
        unbacked.isExcludedFromBackup = true
        try? folder.setResourceValues(unbacked)
        try? data.write(to: file, options: .atomic)
    }

    func clear() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }

    private var all: [String: Saved] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Saved].self, from: $0) } ?? [:]
    }
}
