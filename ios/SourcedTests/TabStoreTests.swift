import SwiftData
import XCTest
@testable import Sourced

@MainActor
final class TabStoreTests: XCTestCase {
    private var folder: URL!
    private var library: Library!

    override func setUp() async throws {
        folder = .temporaryDirectory.appending(path: UUID().uuidString)
        library = Library(folder: folder.appending(path: "Library"), starter: nil)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// With no server there, only what the phone holds can appear.
    private func store() -> TabStore {
        let library = library!
        let api = APIClient(baseURL: URL(string: "http://127.0.0.1:9")!)
        return TabStore(folder: folder.appending(path: "Tabs")) {
            SearchViewModel(api: api, library: library)
        }
    }

    private let protein = "how much protein is enough"
    private let caffeine = "how does caffeine affect sleep"
    private let creatine = "is creatine safe for kidneys"

    private func paper(_ id: String) -> Paper { Paper(id: id, title: "Paper \(id)") }

    private func save(_ question: String) {
        library.save(SearchResponse(status: "ok", query: question,
                                    papers: [paper("1"), paper("2")]), for: question)
    }

    func testStartsAtHomeWithNothingOpen() {
        let store = store()
        XCTAssertTrue(store.tabs.isEmpty)
        XCTAssertNil(store.active)
    }

    func testAskingFromHomeOpensATabAndFromATabReplacesIt() {
        let store = store()
        store.ask(protein)
        let first = store.active
        XCTAssertEqual(first?.question, protein)
        XCTAssertEqual(first?.model?.state, .loading)
        first?.path = [paper("1")]

        store.ask(caffeine)
        XCTAssertEqual(store.tabs.count, 1)
        XCTAssertEqual(store.active?.id, first?.id)
        XCTAssertEqual(store.active?.question, caffeine)
        XCTAssertEqual(store.active?.path, [])

        store.goHome()
        store.ask(creatine)
        XCTAssertEqual(store.tabs.map(\.question), [creatine, caffeine])
    }

    func testNothingTooShortOrTooLongIsAsked() {
        let store = store()
        store.ask(" ab ")
        store.ask(String(repeating: "a", count: 301))
        XCTAssertTrue(store.tabs.isEmpty)
        store.ask(String(repeating: "a", count: 300))
        XCTAssertEqual(store.tabs.count, 1)
    }

    func testAQuestionAlreadyOpenIsSwitchedTo() {
        let store = store()
        store.ask(protein)
        let first = store.active
        first?.path = [paper("1")]
        store.ask(caffeine, inNewTab: true)
        store.ask("How much  protein is enough?")
        XCTAssertEqual(store.tabs.count, 2)
        XCTAssertEqual(store.active?.id, first?.id)
        XCTAssertEqual(first?.path, [paper("1")], "switching keeps the open paper")
        store.ask(protein)
        XCTAssertEqual(first?.path, [], "asking again goes back to the results")
    }

    func testComesBackAsItWasLeft() throws {
        save(protein)
        save(caffeine)
        let before = store()
        before.ask(protein)
        before.ask(caffeine, inNewTab: true)
        before.active?.path = [paper("2")]
        before.active?.topPaper = "2"
        before.save()

        let after = store()
        XCTAssertEqual(after.tabs.map(\.question), [caffeine, protein])
        XCTAssertEqual(after.tabs.map(\.id), before.tabs.map(\.id))
        XCTAssertEqual(after.active?.question, caffeine)
        XCTAssertEqual(after.active?.path.map(\.id), ["2"])
        XCTAssertEqual(after.active?.topPaper, "2")
        XCTAssertTrue(after.tabs.allSatisfy { $0.model == nil }, "nothing loads until looked at")

        after.resume()
        // At once, from the phone: no loading, no server, no word of being offline.
        XCTAssertEqual(after.active?.model?.results?.papers.count, 2)
        XCTAssertEqual(after.active?.model?.isOffline, false)
        XCTAssertNil(after.tabs[1].model)
    }

    func testLeavingFromHomeComesBackToHome() {
        let before = store()
        before.ask(protein)
        before.goHome()
        let after = store()
        XCTAssertEqual(after.tabs.count, 1)
        XCTAssertNil(after.active)
    }

    func testClosing() {
        let store = store()
        store.ask(protein)
        store.ask(caffeine, inNewTab: true)
        store.ask(creatine, inNewTab: true)
        let (last, middle) = (store.tabs[0], store.tabs[1])

        store.close(middle)
        XCTAssertEqual(store.active?.id, last.id, "closing another tab changes nothing here")
        store.close(last)
        XCTAssertEqual(store.active?.question, protein, "falls to the most recent one left")
        store.close(store.tabs[0])
        XCTAssertNil(store.active)
        XCTAssertTrue(self.store().tabs.isEmpty)
    }

    func testCloseAll() {
        let store = store()
        store.ask(protein)
        store.ask(caffeine, inNewTab: true)
        store.closeAll()
        XCTAssertTrue(store.tabs.isEmpty)
        XCTAssertNil(store.active)
        XCTAssertTrue(self.store().tabs.isEmpty)
    }

    func testOrderOnlyChangesWhenAsked() {
        let store = store()
        store.ask(protein)
        store.ask(caffeine, inNewTab: true)
        store.open(store.tabs[1])
        XCTAssertEqual(store.tabs.map(\.question), [caffeine, protein])
        XCTAssertEqual(store.neighbour(-1)?.question, caffeine)
        XCTAssertNil(store.neighbour(1))
        store.putInOrder()
        XCTAssertEqual(store.tabs.map(\.question), [protein, caffeine])
    }

    func testOnlyAFewPagesStayInMemory() async {
        let questions = (0..<8).map { "question number \($0)" }
        questions.forEach(save)
        let store = store()
        for question in questions {
            store.ask(question, inNewTab: true)
            while store.active?.model?.state == .loading {
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        store.open(store.tabs[0])
        XCTAssertEqual(store.tabs.filter { $0.model != nil }.count, TabStore.maxAwake)
        XCTAssertNotNil(store.active?.model)
    }

    func testCorruptFile() throws {
        let tabs = folder.appending(path: "Tabs")
        try FileManager.default.createDirectory(at: tabs, withIntermediateDirectories: true)
        let file = tabs.appending(path: "tabs.json")
        try Data("not json {".utf8).write(to: file)
        let store = store()
        XCTAssertTrue(store.tabs.isEmpty)
        store.ask(protein)
        XCTAssertEqual(self.store().tabs.count, 1, "the next change replaces it")
    }

    func testOneUnreadableTabDoesNotCostTheOthers() throws {
        let before = store()
        before.ask(protein)
        before.ask(caffeine, inNewTab: true)
        let file = folder.appending(path: "Tabs/tabs.json")
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file))
            as? [String: Any])
        var tabs = try XCTUnwrap(saved["tabs"] as? [[String: Any]])
        tabs[0]["question"] = 7
        saved["tabs"] = tabs
        try JSONSerialization.data(withJSONObject: saved).write(to: file)
        let after = store()
        XCTAssertEqual(after.tabs.map(\.question), [protein])
        XCTAssertNil(after.active, "the one it was on is gone")
    }

    func testRefreshKeepsPapersWhenTheServerIsAway() async {
        save(protein)
        let store = store()
        store.ask(protein)
        while store.active?.model?.state == .loading { try? await Task.sleep(for: .milliseconds(5)) }
        let model = store.active?.model
        XCTAssertEqual(model?.isOffline, true)
        await model?.refresh(context: nil)
        XCTAssertEqual(model?.results?.papers.count, 2)
        XCTAssertEqual(model?.isRefreshing, false)
    }

    func testReopeningATabDoesNotBringBackDeletedHistory() async throws {
        let container = try ModelContainer(for: SearchHistoryItem.self,
                                           configurations: .init(isStoredInMemoryOnly: true))
        save("does caffeine affect sleep in adults")
        let model = SearchViewModel(api: APIClient(baseURL: URL(string: "http://127.0.0.1:9")!),
                                    library: library)
        XCTAssertTrue(model.begin(caffeine))
        await model.fetch(context: container.mainContext)
        XCTAssertNotNil(model.results)
        let items = FetchDescriptor<SearchHistoryItem>()
        XCTAssertEqual(try container.mainContext.fetch(items).count, 0)
        await model.refresh(context: container.mainContext)
        XCTAssertEqual(try container.mainContext.fetch(items).count, 0, "nor does refreshing it")
        await model.rerun(caffeine, context: container.mainContext)
        XCTAssertEqual(try container.mainContext.fetch(items).count, 1)
    }

    func testAQuestionLeftBeforeItsAnswerIsInHistory() async throws {
        let container = try ModelContainer(for: SearchHistoryItem.self,
                                           configurations: .init(isStoredInMemoryOnly: true))
        let store = store()
        store.context = container.mainContext
        store.ask(protein)
        store.ask(caffeine)
        store.closeAll()
        let items = FetchDescriptor<SearchHistoryItem>()
        XCTAssertEqual(Set(try container.mainContext.fetch(items).map(\.query)), [protein, caffeine])
    }

    func testAskingAgainFromElsewhereTriesAgain() async {
        let store = store()
        store.ask(protein)
        let tab = store.active
        while tab?.model?.state == .loading { try? await Task.sleep(for: .milliseconds(5)) }
        guard case .failed = tab?.model?.state else { return XCTFail("nothing here to answer it") }
        store.goHome()
        store.ask(protein)
        XCTAssertEqual(store.active?.id, tab?.id)
        XCTAssertEqual(tab?.model?.state, .loading)
    }
}
