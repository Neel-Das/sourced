import PaperSources
import XCTest
@testable import Sourced

/// Answers from memory, and remembers what it was asked.
private actor ScriptedSource: LatestSource {
    var ids: [String] = []
    var error: URLError.Code?
    var failsPapers = false
    private(set) var queries: [LatestQuery] = []
    private(set) var pages: [[String]] = []

    init(count: Int = 60) { ids = (0..<count).map { "p\($0)" } }

    func set(ids: [String]) { self.ids = ids }
    func fail(_ code: URLError.Code?) { error = code }
    func failPapers(_ fails: Bool) { failsPapers = fails }

    func find(_ query: LatestQuery) async throws -> [String] {
        queries.append(query)
        if let error { throw URLError(error) }
        return ids
    }

    func papers(_ ids: [String]) async throws -> [LatestItem] {
        pages.append(ids)
        if failsPapers { throw URLError(.timedOut) }
        // "notice" stands for something that turned out not to be a paper.
        return ids.filter { !$0.hasPrefix("notice") }.map { item($0) }
    }
}

private func item(_ id: String, added: Date = .now) -> LatestItem {
    LatestItem(paper: Paper(id: id, title: "Title \(id)"), added: added)
}

@MainActor
final class LatestTests: XCTestCase {
    private var file: URL!
    private var cache: LatestCache!

    override func setUp() async throws {
        file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString)/latest.json")
        cache = LatestCache(file: file)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private func model(_ source: ScriptedSource) -> LatestModel {
        LatestModel(source: source, cache: cache, pause: .milliseconds(60))
    }

    private func wait(_ message: String = "", for condition: () async -> Bool,
                      file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Never happened: \(message)", file: file, line: line)
    }

    // MARK: Dates

    func testDaysReadPlainly() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        calendar.locale = Locale(identifier: "en_US")
        let zulu = ISO8601DateFormatter()
        let now = try XCTUnwrap(zulu.date(from: "2026-12-30T20:00:00Z"))
        func day(_ added: String) -> String {
            item("a", added: zulu.date(from: added)!).day(now: now, calendar: calendar)
        }
        XCTAssertEqual(day("2026-12-30T09:00:00Z"), "Today")
        // The evening before in California, though already the 30th in Maryland.
        XCTAssertEqual(day("2026-12-30T06:00:00Z"), "Yesterday")
        XCTAssertEqual(day("2026-12-28T20:00:00Z"), "2 days ago")
        XCTAssertEqual(day("2026-12-24T20:00:00Z"), "6 days ago")
        XCTAssertEqual(day("2026-12-23T20:00:00Z"), "Dec 23")
        XCTAssertEqual(day("2024-12-30T20:00:00Z"), "Dec 30, 2024")
        XCTAssertEqual(day("2027-01-02T20:00:00Z"), "Today", "never in the future")
    }

    // MARK: Words

    func testEverydayWordsBecomeThePapersWords() {
        let lifting = Latest.concepts(in: "lifting")
        XCTAssertEqual(lifting.count, 1)
        XCTAssertTrue(lifting[0].contains("resistance training"))
        XCTAssertEqual(Latest.concepts(in: "the latest lifting paper"), lifting)
        XCTAssertEqual(Latest.concepts(in: "New Lifting Studies!"), lifting)
    }

    func testUnknownWordsAreKeptInBothNumbers() {
        XCTAssertEqual(Latest.concepts(in: "tendons"), [["tendons", "tendon"]])
        XCTAssertEqual(Latest.concepts(in: "ozempic"), [["ozempic", "ozempics"]])
        XCTAssertEqual(Latest.concepts(in: "omega-3"), [["omega-3"]])
        XCTAssertEqual(Latest.concepts(in: "arthritis"), [["arthritis"]])
    }

    func testNothingToLookForIsEveryPaper() {
        for typed in ["", "   ", "latest papers", "?!", "the"] {
            XCTAssertEqual(Latest.concepts(in: typed), [], typed)
        }
        XCTAssertEqual(Latest.concepts(in: "睡眠"), [["睡眠"]])
        XCTAssertLessThanOrEqual(Latest.concepts(in: String(repeating: "zinc iron ", count: 50)).count, 6)
    }

    // MARK: The list

    func testPagesFollowOneAnother() async {
        let source = ScriptedSource()
        let model = model(source)
        model.open()
        await wait(for: { model.items?.count == 25 })
        XCTAssertTrue(model.hasMore)
        model.loadMore()
        model.loadMore()
        await wait(for: { model.items?.count == 50 })
        model.loadMore()
        await wait(for: { model.items?.count == 60 })
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(model.items?.map(\.id), (0..<60).map { "p\($0)" })
        let asked = await (source.queries.count, source.pages.count)
        XCTAssertEqual(asked.0, 1)
        XCTAssertEqual(asked.1, 3)
    }

    func testAPageOfNoticesIsSkipped() async {
        let source = ScriptedSource()
        await source.set(ids: (0..<25).map { "notice\($0)" } + ["real"])
        let model = model(source)
        model.open()
        await wait(for: { model.items?.map(\.id) == ["real"] })
    }

    func testTypingWaitsForAPause() async {
        let source = ScriptedSource()
        let model = model(source)
        model.open()
        await wait(for: { model.items != nil && !model.isLoading })
        for typed in ["s", "sl", "sleep", "sleep apnea"] { model.type(typed) }
        await wait(for: { model.items != nil && !model.isLoading })
        let queries = await source.queries
        XCTAssertEqual(queries.count, 2, "one to open, one for all the typing")
        XCTAssertEqual(queries.last?.concepts.count, 2)
    }

    func testTopicAndWordsCombine() async {
        let source = ScriptedSource()
        let model = model(source)
        model.choose(.lifting)
        model.type("creatine", isDone: true)
        await wait(for: { model.items != nil })
        let last = await source.queries.last
        XCTAssertEqual(last?.topic, .lifting)
        XCTAssertEqual(last?.concepts, [["creatine", "creatines"]])
    }

    func testGoingBackToATopicAsksNothing() async {
        let source = ScriptedSource()
        let model = model(source)
        model.open()
        await wait(for: { model.items != nil && !model.isLoading })
        model.choose(.sleep)
        await wait(for: { model.items != nil && !model.isLoading })
        model.choose(.all)
        XCTAssertEqual(model.items?.count, 25)
        let count = await source.queries.count
        XCTAssertEqual(count, 2)
        await model.refresh()
        let after = await source.queries.count
        XCTAssertEqual(after, 3, "a pull always asks")
    }

    func testNothingFoundIsNotAFailure() async {
        let source = ScriptedSource(count: 0)
        let model = model(source)
        model.open()
        await wait(for: { model.items != nil })
        XCTAssertEqual(model.items, [])
        XCTAssertNil(model.trouble)
    }

    func testAFailedNextPageKeepsTheList() async {
        let source = ScriptedSource()
        let model = model(source)
        model.open()
        await wait(for: { model.items != nil && !model.isLoading })
        await source.failPapers(true)
        model.loadMore()
        await wait(for: { model.moreFailed })
        XCTAssertEqual(model.items?.count, 25)
        await source.failPapers(false)
        model.loadMore()
        await wait(for: { model.items?.count == 50 })
        XCTAssertFalse(model.moreFailed)
    }

    // MARK: Saved

    func testOpensWithTheSavedListWhenOffline() async {
        let source = ScriptedSource()
        let first = model(source)
        first.open()
        await wait(for: { first.items != nil && !first.isLoading })
        await source.fail(.notConnectedToInternet)
        let second = model(source)
        second.open()
        await wait(for: { second.trouble != nil })
        XCTAssertEqual(second.trouble, .offline)
        XCTAssertEqual(second.items?.count, 25)
        XCTAssertNotNil(second.savedOn)
        // Never loaded, so there is nothing to show.
        second.choose(.heart)
        await wait(for: { second.trouble != nil })
        XCTAssertNil(second.items)
        await source.fail(.timedOut)
        await second.refresh()
        XCTAssertEqual(second.trouble, .pubMed)
    }

    func testSavedListsAreBoundedAndCleared() async throws {
        for topic in LatestTopic.allCases { await cache.save((0..<80).map { item("p\($0)") }, for: topic) }
        let saved = await cache.list(for: .sleep)
        XCTAssertEqual(saved?.items.count, LatestCache.most)
        XCTAssertEqual(saved?.items.first?.paper, item("p0").paper)
        try await cache.clear()
        let after = await cache.list(for: .sleep)
        XCTAssertNil(after)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testTypedWordsAreNeverSaved() async {
        let model = model(ScriptedSource())
        model.type("insomnia", isDone: true)
        await wait(for: { model.items != nil && !model.isLoading })
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
