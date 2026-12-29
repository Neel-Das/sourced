import Foundation
import Observation
import SwiftData
import UIKit

/// One open question: what was asked, and where the reader is in it.
@MainActor
@Observable
final class BrowserTab: Identifiable {
    let id: UUID
    /// Empty only for the page kept ready behind the home screen.
    fileprivate(set) var question: String
    /// The paper open on top of the results, if any.
    var path: [Paper]
    fileprivate(set) var lastUsed: Date
    /// The answer. Nil while the tab is asleep.
    fileprivate(set) var model: SearchViewModel?
    /// The first paper in view, so a tab reopens where it was left. Not
    /// observed: it changes all through a scroll and nothing redraws for it.
    @ObservationIgnored var topPaper: String?
    /// The page on screen, for taking its picture.
    @ObservationIgnored weak var pageView: UIView?

    init(id: UUID = UUID(), question: String = "", path: [Paper] = [], lastUsed: Date = .now) {
        self.id = id
        self.question = question
        self.path = path
        self.lastUsed = lastUsed
    }
}

/// The open tabs. With none active, the reader is on the home screen; asking
/// something there is what opens a tab, so there is never an empty one.
@MainActor
@Observable
final class TabStore {
    static let shared = TabStore(folder: .applicationSupportDirectory.appending(path: "Tabs"))

    /// Newest used first, as of the last time they were put in order.
    private(set) var tabs: [BrowserTab] = []
    private(set) var activeID: UUID?
    /// Built ahead of the first question asked from home: making a page then
    /// would hold up the very animation that reveals it.
    private(set) var blank = BrowserTab()

    @ObservationIgnored var context: ModelContext?
    @ObservationIgnored let pictures: TabPictures
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let makeModel: @MainActor () -> SearchViewModel

    /// Pages kept in memory. The rest are read back from the phone when opened.
    nonisolated static let maxAwake = 4

    init(folder: URL, makeModel: @escaping @MainActor () -> SearchViewModel = { SearchViewModel() }) {
        file = folder.appending(path: "tabs.json")
        pictures = TabPictures(folder: folder.appending(path: "pictures"))
        self.makeModel = makeModel
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "SOURCED_FRESH_TABS") {
            try? FileManager.default.removeItem(at: folder)
        }
        #endif
        blank.model = makeModel()
        load()
    }

    var active: BrowserTab? { tabs.first { $0.id == activeID } }

    /// The page in front: the active tab, or the one waiting behind home.
    var current: BrowserTab { active ?? blank }

    /// Pages that exist right now, shown or not.
    var mounted: [BrowserTab] { tabs.filter { $0.model != nil } + [blank] }

    func tab(asking question: String) -> BrowserTab? {
        let wanted = Library.normalized(question)
        return tabs.first { Library.normalized($0.question) == wanted }
    }

    // MARK: Asking and opening

    static func canAsk(_ question: String) -> Bool {
        let length = question.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
        return (SearchViewModel.shortest...SearchViewModel.longest).contains(length)
    }

    /// Takes a question to its tab: the one already showing it, the current
    /// one, or a new one.
    func ask(_ question: String, inNewTab: Bool = false) {
        guard Self.canAsk(question) else { return }
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)

        if let open = tab(asking: question) {
            let wasActive = open.id == activeID
            self.open(open)
            if wasActive {
                // Asked again where it is already showing: back to its results.
                open.path = []
                save()
            }
            // Asking again is another try, if the last one came to nothing.
            guard let model = open.model else { return }
            if model.results == nil, model.state != .loading { fetch(for: open, isNew: true) }
            return
        }

        let tab: BrowserTab
        if let active, !inNewTab {
            tab = active
        } else {
            tab = blank
            blank = BrowserTab()
            blank.model = makeModel()
            tabs.insert(tab, at: 0)
            activeID = tab.id
        }
        tab.question = question
        tab.path = []
        tab.topPaper = nil
        tab.lastUsed = .now
        pictures.remove(tab.id)
        if tab.model == nil { tab.model = makeModel() }
        fetch(for: tab, isNew: true)
        letOthersSleep()
        save()
    }

    func open(_ tab: BrowserTab) {
        activeID = tab.id
        tab.lastUsed = .now
        wake(tab)
        letOthersSleep()
        save()
    }

    /// Readies a tab the reader is only passing: what the phone has, no network.
    func peek(_ tab: BrowserTab) {
        guard tab.model == nil else { return }
        let model = makeModel()
        model.restore(tab.question)
        tab.model = model
    }

    /// At launch: only the tab being looked at is loaded.
    func resume() {
        if let active { wake(active) }
    }

    func goHome() {
        activeID = nil
        save()
    }

    /// The tab beside the active one. Positive is towards older ones.
    func neighbour(_ step: Int) -> BrowserTab? {
        guard let index = tabs.firstIndex(where: { $0.id == activeID }),
              tabs.indices.contains(index + step) else { return nil }
        return tabs[index + step]
    }

    /// Done as the overview opens and never while it is up, so cards don't
    /// trade places under the reader's finger.
    func putInOrder() {
        tabs.sort { $0.lastUsed > $1.lastUsed }
        save()
    }

    // MARK: Closing

    func close(_ tab: BrowserTab) {
        tab.model?.abandon()
        tabs.removeAll { $0.id == tab.id }
        pictures.remove(tab.id)
        // From the overview, Done then leads to the most recent one left.
        if activeID == tab.id { activeID = tabs.max { $0.lastUsed < $1.lastUsed }?.id }
        save()
    }

    func closeAll() {
        for tab in tabs {
            tab.model?.abandon()
            pictures.remove(tab.id)
        }
        tabs = []
        activeID = nil
        save()
    }

    // MARK: Memory

    private func wake(_ tab: BrowserTab) {
        peek(tab)
        if tab.model?.state == .idle { fetch(for: tab, isNew: false) }
    }

    /// Lets go of the pages used longest ago. One still searching is kept, so
    /// its answer isn't lost.
    func letOthersSleep(keeping limit: Int = maxAwake) {
        let awake = tabs.filter { $0.model != nil && $0.id != activeID }
            .sorted { $0.lastUsed > $1.lastUsed }
        for tab in awake.dropFirst(limit - 1) where tab.model?.state != .loading {
            tab.model = nil
        }
    }

    private func fetch(for tab: BrowserTab, isNew: Bool) {
        guard let model = tab.model, model.begin(tab.question) else { return }
        // Reopening a tab doesn't bring back a question deleted from history.
        if isNew { model.remember(in: context) }
        Task { [context] in await model.fetch(context: context) }
    }

    // MARK: On disk

    private struct Saved: Codable {
        var active: UUID?
        var tabs: [Entry]

        struct Entry: Codable {
            var id: UUID
            var question: String
            var path: [Paper]
            var lastUsed: Date
            var topPaper: String?
        }

        init(active: UUID?, tabs: [Entry]) {
            self.active = active
            self.tabs = tabs
        }

        /// One tab that can't be read doesn't cost the others.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            active = try? values.decodeIfPresent(UUID.self, forKey: .active)
            tabs = try values.decode([Readable].self, forKey: .tabs).compactMap(\.entry)
        }

        private struct Readable: Decodable {
            let entry: Entry?
            init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
        }
    }

    /// Written on every change: small, and the app may be ended at any time.
    func save() {
        let saved = Saved(active: activeID, tabs: tabs.map {
            Saved.Entry(id: $0.id, question: $0.question, path: $0.path,
                        lastUsed: $0.lastUsed, topPaper: $0.topPaper)
        })
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private func load() {
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        var seen: Set<UUID> = []
        tabs = saved.tabs.filter { Self.canAsk($0.question) && seen.insert($0.id).inserted }.map {
            let tab = BrowserTab(id: $0.id, question: $0.question, path: $0.path, lastUsed: $0.lastUsed)
            tab.topPaper = $0.topPaper
            return tab
        }
        activeID = tabs.contains { $0.id == saved.active } ? saved.active : nil
        pictures.keepOnly(Set(tabs.map(\.id)))
    }
}
