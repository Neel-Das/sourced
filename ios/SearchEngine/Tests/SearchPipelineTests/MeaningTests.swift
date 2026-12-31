import SearchModels
import XCTest
@testable import SearchPipeline

/// Papers are judged on what they are about, not on sharing words.
final class MeaningTests: XCTestCase {
    private let creatine = WordMeaning(words: "creatine", names: ["creatine"], headings: ["creatine"])
    private let teenagers = WordMeaning(words: "teenagers", names: ["teenagers", "adolescent", "teenage"], headings: ["adolescent"])
    private let usage = WordMeaning(words: "usage", names: ["usage", "usages"], headings: [])
    private let question = "creatine usage on teenagers"

    private func paper(_ id: String, _ title: String, _ abstract: String = "", about: [String] = [],
                       mainly: [String] = [], kind: StudyKind = .unknown) -> PaperRecord {
        var paper = PaperRecord(id: id, title: title, year: 2024, pmid: id, abstract: abstract, studyType: kind, citationCount: 5)
        paper.subjects = about + mainly
        paper.mainSubjects = mainly
        return paper
    }

    private func read(_ question: String, _ meanings: [WordMeaning]) -> [Topic] {
        topics(of: question, words: topicWords(in: question), meanings: meanings,
               concepts: lexiconTerms(for: question).concepts)
    }

    private func relevance(_ paper: PaperRecord) -> Relevance {
        Relevance(of: PaperReading(paper), to: read(question, [creatine, teenagers]))
    }

    /// The search that prompted this: the surgery came second.
    func testAPaperThatOnlySharesWordsIsLeftOut() async throws {
        let databases = MeaningfulDatabases(meanings: [creatine, usage, teenagers], papers: [
            paper("1", "Nerve cryoablation or epidural for chest surgery",
                  "Opioid usage was significantly lower in teenagers.", about: ["Adolescent"], kind: .rct),
            paper("2", "Creatine Supplementation in Children and Adolescents", mainly: ["Creatine"], kind: .narrativeReview),
            paper("3", "Safety of creatine in adolescent athletes", kind: .systematicReview),
            paper("4", "Dietary habits", "Some teenagers take creatine."),
        ])
        let result = try await SearchEngine(databases: databases).search(question)
        XCTAssertEqual(Set(result.papers.map(\.id)), ["2", "3"])
    }

    func testMainTopicBeatsAFindingBeatsAMention() {
        let main = relevance(paper("1", "Creatine in adolescents"))
        let finding = relevance(paper("2", "Supplements in adolescents", "We looked at many. Creatine improved strength. More. Work. Needed."))
        let mention = relevance(paper("3", "Supplements in adolescents", "Some took creatine that day. Next. More. Work. Needed."))
        XCTAssertGreaterThan(main.share, finding.share)
        XCTAssertGreaterThan(finding.share, mention.share)
        XCTAssert(main.isAbout && finding.isAbout)
        XCTAssertFalse(mention.isAbout || mention.isNear)
    }

    func testWhatWasOnlyAllowedForIsNotAFinding() {
        let topic = read("ssris", [WordMeaning(words: "ssri", names: ["ssri"], headings: [])])
        let reading = PaperReading(paper("1", "Anorexia", "One. Results remained significant after controlling for SSRI use. Two. Three. Four."))
        XCTAssertEqual(reading.says(about: topic[0]), Say.mentioned)
    }

    func testAnEnzymeNamedAfterItIsSomethingElse() {
        XCTAssertFalse(relevance(paper("1", "Creatine kinase in adolescents")).isNear)
        let asked = read("creatine kinase", [creatine])
        XCTAssert(asked[0].isMentioned(in: "creatine kinase"))
    }

    func testTakingPartIsNotBeingStudied() {
        let topic = read("teenagers", [teenagers])[0]
        XCTAssertEqual(PaperReading(paper("1", "Sprints", about: ["Adolescent"])).says(about: topic), Say.tookPart)
    }

    func testPhrasesStayWhole() {
        let meat = WordMeaning(words: "red meat", names: ["red meat"], headings: ["red meat"])
        XCTAssertEqual(read("is red meat bad", [meat]).map(\.names), [["red meat"]])
        XCTAssert(read("protein powder", [WordMeaning(words: "powder", names: ["powder"], headings: ["powders"])])
            .allSatisfy { $0.names.contains("whey protein") })
    }

    func testWordsPapersUseTogetherAreJoined() throws {
        let words = ["energy", "drinks"]
        let apart = words.map { Topic($0, names: [$0], headings: [], kind: .subject) }
        let papers = (1...4).map { paper("\($0)", "Energy drinks and sleep \($0)") }
        XCTAssertEqual(try XCTUnwrap(joined(apart, words: words, in: papers)).map(\.words), ["energy drinks"])
        XCTAssertNil(joined(apart, words: words, in: (1...4).map { paper("\($0)", "Drinks that give energy \($0)") }))
    }

    func testEverydayWords() {
        XCTAssertEqual(topicWords(in: "is melatonin safe for kids?"), ["melatonin", "children"])
        XCTAssertEqual(topicWords(in: "Lion's mane benefits"), ["hericium", "erinaceus"])
        XCTAssertEqual(topicWords(in: "does vitamin a help skin"), ["vitamin", "a", "skin"])
        XCTAssertEqual(topicWords(in: "creatine usage on teenagers"), ["creatine", "teenagers"])
        XCTAssertEqual(topicWords(in: "is it ok to take ibuprofen while pregnant"), ["ibuprofen", "pregnancy"])
    }

    /// The trial on this says "males", and PubMed has nothing with all four words.
    func testMenAreMales() {
        let men = WordMeaning(words: "men", names: ["men"], headings: ["men"])
        let topics = read("creatine in men", [creatine, men])
        let trial = paper("1", "Does creatine cause hair loss?", "Resistance-trained males took creatine.")
        XCTAssertTrue(Relevance(of: PaperReading(trial), to: topics).isNear)
    }

    func testAWordIsLeftOutWhenLittleIsFound() async throws {
        XCTAssertEqual(looserQueries(["a", "b", "c"]), ["b c", "a c", "a b"])
        XCTAssertEqual(looserQueries(["a", "b"]), [], "one word would find anything")
        let recovery = WordMeaning(words: "recovery", names: ["recovery"], headings: [])
        let found = [paper("1", "Safety of creatine in adolescent athletes"), paper("2", "Creatine in adolescents")]
        var databases = MeaningfulDatabases(meanings: [creatine, teenagers, recovery], papers: found)
        databases.answersOnly = "creatine teenagers"
        let result = try await SearchEngine(databases: databases).search("creatine recovery teenagers")
        XCTAssertEqual(result.papers.count, 2)
    }

    func testCloseOnesFillInOnlyWhenFewAreOnTopic() async throws {
        let near = paper("near", "Creatine and sprinting", "Some players were teenagers.")
        func ids(_ count: Int) async throws -> [String] {
            let papers = (1...count).map { paper("\($0)", "Creatine in teenagers \($0)") } + [near]
            return try await SearchEngine(databases: MeaningfulDatabases(meanings: [creatine, teenagers], papers: papers))
                .search(question).papers.map(\.id)
        }
        let few = try await ids(2), many = try await ids(5)
        XCTAssertEqual(few.last, "near")
        XCTAssertFalse(many.contains("near"))
    }
}

private struct MeaningfulDatabases: PaperDatabases {
    let meanings: [WordMeaning]
    let papers: [PaperRecord]
    /// The one query that finds anything, or nil for all of them.
    var answersOnly: String?

    func meanings(of words: String) -> [WordMeaning] { meanings }
    func pubMed(_ query: String, limit: Int) -> [PaperRecord] { answersOnly.map { $0 == query } ?? true ? papers : [] }
    func pubMed(pmids: [String]) -> [PaperRecord] { [] }
    func openAlex(_ query: String, limit: Int) -> [PaperRecord] { [] }
    func openAlexCitations(dois: [String]) -> [String: CitationInfo] { [:] }
    func semanticScholar(_ query: String, limit: Int) -> [PaperRecord] { [] }
    func semanticScholarAbstracts(dois: [String]) -> [String: AbstractInfo] { [:] }
    func unpaywall(doi: String) -> OpenAccessInfo? { nil }
}
