import Foundation
import Observation
import PaperSources

/// The latest page's list: which papers, how far down it goes, and what went
/// wrong if something did.
@MainActor
@Observable
final class LatestModel {
    enum Trouble: Equatable { case offline, pubMed }

    /// Nil until there is something to show, even if that is no papers at all.
    private(set) var items: [LatestItem]?
    /// When these were loaded, if they are a saved copy.
    private(set) var savedOn: Date?
    /// Why the last load failed. Any papers shown are older ones.
    private(set) var trouble: Trouble?
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var moreFailed = false
    /// Whether the list stops at the page's limit rather than PubMed's.
    private(set) var isCutShort = false
    var hasMore: Bool { !waiting.isEmpty }

    private(set) var topic: LatestTopic = .all
    private(set) var concepts: [[String]] = []

    /// Found but not fetched yet.
    private var waiting: [String] = []
    private var loading: Task<Void, Never>?
    private var loadingMore: Task<Void, Never>?
    /// Lists already loaded, so going back to a topic asks nothing.
    private var recent: [LatestQuery: Loaded] = [:]

    private struct Loaded {
        var items: [LatestItem]
        var waiting: [String]
        var isCutShort: Bool
        var date: Date
    }

    private static let pageSize = 25
    private static let freshFor: TimeInterval = 10 * 60

    private let source: any LatestSource
    private let cache: LatestCache
    private let pause: Duration

    init(source: any LatestSource = Latest.source, cache: LatestCache = .shared,
         pause: Duration = .milliseconds(600)) {
        self.source = source
        self.cache = cache
        self.pause = pause
    }

    private var query: LatestQuery { LatestQuery(topic: topic, concepts: concepts) }

    func open() {
        if items == nil, loading == nil { load() }
    }

    func choose(_ topic: LatestTopic) {
        guard topic != self.topic else { return }
        self.topic = topic
        load()
    }

    /// Waits for a pause in the typing, unless Return was pressed.
    func type(_ words: String, isDone: Bool = false) {
        let concepts = Latest.concepts(in: words)
        if concepts != self.concepts {
            self.concepts = concepts
            load(after: isDone ? .zero : pause)
        } else if isDone, isLoading {
            load()
        }
    }

    func refresh() async {
        load(isRefresh: true)
        await loading?.value
    }

    func retry() { load(isRefresh: true) }

    /// Leaving stops whatever is on its way.
    func close() {
        loading?.cancel()
        loadingMore?.cancel()
        loading = nil
        isLoading = false
        isLoadingMore = false
    }

    private func load(after pause: Duration = .zero, isRefresh: Bool = false) {
        close()
        let query = query
        if !isRefresh {
            if let known = recent[query], Date.now.timeIntervalSince(known.date) < Self.freshFor {
                return show(known)
            }
            // The old list goes at once: under a new heading it would be wrong.
            items = nil
            savedOn = nil
            waiting = []
        }
        trouble = nil
        moreFailed = false
        isLoading = true
        loading = Task {
            await fetch(query, after: pause)
            if !Task.isCancelled {
                isLoading = false
                loading = nil
            }
        }
    }

    private func fetch(_ query: LatestQuery, after pause: Duration) async {
        if items == nil, query.concepts.isEmpty, let saved = await cache.list(for: query.topic), !Task.isCancelled {
            items = saved.items
            savedOn = saved.date
        }
        do {
            if pause > .zero { try await Task.sleep(for: pause) }
            // Already replaced: don't spend a request on it.
            try Task.checkCancellation()
            let ids = try await source.find(query)
            var list = Loaded(items: [], waiting: ids, isCutShort: ids.count >= LatestPapers.most, date: .now)
            try await fill(&list)
            try Task.checkCancellation()
            remember(list, for: query)
            show(list)
            if query.concepts.isEmpty, !list.items.isEmpty { await cache.save(list.items, for: query.topic) }
        } catch {
            guard !Task.isCancelled else { return }
            trouble = Self.trouble(error)
        }
    }

    /// Adds the next page. One can come back empty, when all of it was notices.
    private func fill(_ list: inout Loaded) async throws {
        let count = list.items.count
        while list.items.count == count, !list.waiting.isEmpty {
            let new = try await source.papers(Array(list.waiting.prefix(Self.pageSize)))
            list.waiting.removeFirst(min(Self.pageSize, list.waiting.count))
            let known = Set(list.items.map(\.id))
            list.items += new.filter { !known.contains($0.id) }
        }
    }

    func loadMore() {
        guard hasMore, !isLoading, !isLoadingMore, let items else { return }
        isLoadingMore = true
        moreFailed = false
        let query = query
        var list = Loaded(items: items, waiting: waiting, isCutShort: isCutShort,
                          date: recent[query]?.date ?? .now)
        loadingMore = Task {
            do {
                try await fill(&list)
                try Task.checkCancellation()
                remember(list, for: query)
                show(list)
            } catch {
                guard !Task.isCancelled else { return }
                moreFailed = true
            }
            isLoadingMore = false
        }
    }

    private func show(_ list: Loaded) {
        items = list.items
        waiting = list.waiting
        isCutShort = list.isCutShort
        savedOn = nil
        trouble = nil
        moreFailed = false
    }

    private func remember(_ list: Loaded, for query: LatestQuery) {
        recent[query] = list
        if recent.count > 12, let oldest = recent.min(by: { $0.value.date < $1.value.date })?.key {
            recent[oldest] = nil
        }
    }

    private static func trouble(_ error: any Error) -> Trouble {
        let offline: [URLError.Code] = [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff,
                                        .networkConnectionLost]
        return (error as? URLError).map { offline.contains($0.code) } == true ? .offline : .pubMed
    }
}
