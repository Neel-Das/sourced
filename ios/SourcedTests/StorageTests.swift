import XCTest
@testable import Sourced

/// Keeping, counting and clearing saved research.
final class StorageTests: XCTestCase {
    private var library: Library!

    override func setUp() {
        library = Library(folder: .temporaryDirectory.appending(path: UUID().uuidString), starter: nil)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: library.folder)
    }

    @discardableResult
    private func save(_ question: String, title: String = "Caffeine and sleep", id: String = "1") -> SearchResponse {
        let response = SearchResponse(status: "ok", query: question, papers: [Paper(id: id, title: title)])
        library.save(response, for: question)
        return response
    }

    private func files(_ folder: String) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: library.folder.appending(path: folder),
                                                    includingPropertiesForKeys: nil)
    }

    // MARK: Usage and clearing

    func testUsageCountsEachKind() {
        XCTAssertEqual(library.usage(), Library.Usage())
        XCTAssertTrue(library.usage().isEmpty)
        let response = save("does caffeine affect sleep")
        save("does magnesium help")
        library.save(SummaryResponse(status: "ok", query: response.query),
                     for: response.query, papers: response.papers)
        library.save(PaperExplanation(paperID: "1", verdict: "It delays sleep."))
        let usage = library.usage()
        XCTAssertEqual(usage.searches, 2)
        XCTAssertEqual(usage.syntheses, 1)
        XCTAssertEqual(usage.breakdowns, 1)
        XCTAssertGreaterThan(usage.bytes, 0)
    }

    func testClearingKeepsTheStarterSet() throws {
        let starter = try XCTUnwrap(Library.shared.starter)
        library = Library(folder: library.folder, starter: starter)
        let shipped = try XCTUnwrap(starter.searches.first)
        save("something only this reader asked")
        library.save(shipped, for: shipped.query)

        try library.removeAll()

        XCTAssertTrue(library.usage().isEmpty)
        XCTAssertNil(library.search(for: "something only this reader asked"))
        XCTAssertNotNil(library.search(for: shipped.query))
        XCTAssertNotNil(library.summary(for: shipped.query, papers: shipped.papers))
        // Clearing twice, or with nothing saved, is not an error.
        XCTAssertNoThrow(try library.removeAll())
        save("does caffeine affect sleep")
        XCTAssertEqual(library.usage().searches, 1)
    }

    func testClearingHistoryLeavesOtherQuestions() {
        ["one question", "two question", "three question"].forEach { save($0) }
        library.remove(questions: ["One question?", "two question"])
        XCTAssertNil(library.search(for: "one question"))
        XCTAssertNil(library.search(for: "two question"))
        XCTAssertNotNil(library.search(for: "three question"))
    }

    // MARK: Damage

    func testDamagedCopyIsDroppedAndCanBeSavedAgain() throws {
        save("does caffeine affect sleep")
        let file = try XCTUnwrap(try files("searches").first)
        let whole = try Data(contentsOf: file)
        try whole.prefix(whole.count / 2).write(to: file)

        XCTAssertNil(library.papers(matching: "caffeine sleep"))
        XCTAssertNil(library.search(for: "does caffeine affect sleep"))
        XCTAssertEqual(library.usage().searches, 0)
        save("does caffeine affect sleep")
        XCTAssertNotNil(library.search(for: "does caffeine affect sleep"))
    }

    func testLeftoverTemporaryFileIsNotCounted() throws {
        save("does caffeine affect sleep")
        try Data("{".utf8).write(to: library.folder.appending(path: "searches/half.tmp"))
        XCTAssertEqual(library.usage().searches, 1)
        try library.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: library.folder.appending(path: "searches/half.tmp").path))
    }

    func testWritingFromManyThreadsAtOnce() {
        let library = library!
        DispatchQueue.concurrentPerform(iterations: 120) { i in
            let question = "question \(i % 12)"
            library.save(SearchResponse(status: "ok", query: question,
                                        papers: [Paper(id: "\(i)", title: "Caffeine and sleep")]),
                         for: question)
            _ = library.search(for: question)
            _ = library.papers(matching: "caffeine sleep")
        }
        XCTAssertEqual(library.usage().searches, 12)
        for i in 0..<12 { XCTAssertNotNil(library.search(for: "question \(i)")) }
    }

    func testOldestSearchesArePruned() throws {
        save("the very first")
        let first = try XCTUnwrap(try files("searches").first)
        try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: first.path)
        for i in 1...200 { save("question number \(i)") }
        XCTAssertEqual(library.usage().searches, 200)
        XCTAssertNil(library.search(for: "the very first"))
        XCTAssertNotNil(library.search(for: "question number 200"))
    }

    func testSavedResearchStaysOutOfBackups() throws {
        save("does caffeine affect sleep")
        let values = try library.folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    // MARK: Telling questions apart

    func testQuestionsOfOnlySymbolsStayApart() {
        save("💊💊💊", id: "pill")
        XCTAssertEqual(library.search(for: " 💊💊💊 ")?.papers.first?.id, "pill")
        XCTAssertNil(library.search(for: "???"))
        XCTAssertNil(library.search(for: "🧠🧠🧠"))
    }

    func testAccentsTypedEitherWayAreTheSameQuestion() {
        save("caf\u{E9} et sommeil")
        XCTAssertNotNil(library.search(for: "cafe\u{301} et sommeil"))
    }

    func testQuestionsWithoutSpacesStillMatch() {
        XCTAssertFalse(Library.terms("咖啡影响睡眠吗").isEmpty)
        XCTAssertFalse(Library.terms("수면").isEmpty)
        XCTAssertFalse(Library.terms("コーヒーと睡眠").isEmpty)
        save("咖啡影响睡眠吗", id: "zh")
        XCTAssertEqual(library.papers(matching: "咖啡 睡眠")?.papers.first?.id, "zh")
        XCTAssertFalse(Library.terms("влияет ли кофеин на сон").isEmpty)
    }

    func testVitaminsAreToldApart() {
        save("vitamin c and colds", title: "Vitamin C for the common cold")
        XCTAssertNil(library.papers(matching: "vitamin d"))
        XCTAssertNotNil(library.papers(matching: "vitamin c"))
        XCTAssertEqual(Library.terms("is D3 good"), ["d3"])
        // Its number names it alone as well, so "b12" by itself still matches.
        XCTAssertEqual(Library.terms("vitamin b12"), ["vitamin b12", "b12"])
    }

    /// A paper saved under two questions is ranked by the one that fits.
    func testPaperUnderTwoQuestionsTakesItsBetterScore() {
        let shared = Paper(id: "shared", title: "Caffeine trial", abstract: "sleep")
        let rival = Paper(id: "rival", title: "Caffeine trial", abstract: "sleep", score: 0.5)
        library.save(SearchResponse(status: "ok", query: "caffeine", papers: [shared, rival]), for: "caffeine")
        library.save(SearchResponse(status: "ok", query: "insomnia timing", papers: [shared]), for: "insomnia timing")
        let found = library.papers(matching: "caffeine sleep insomnia timing")
        XCTAssertEqual(found?.papers.first?.id, "shared")
    }
}
