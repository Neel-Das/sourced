import PaperSources
import Testing
@testable import EvidenceMap

let magnesiumSleep = EvidenceTopic(treatment: "magnesium", outcome: "sleep", treatmentWords: ["magnesium"],
                                   outcomeWords: ["sleep", "insomnia", "psqi"], higherIsBetter: true)

@Test func splitsSentences() {
    #expect(sentences(in: "Sleep rose vs. Placebo (p = .05). It was 6.5 h, e.g. Longer. Was it? Yes.")
        == ["Sleep rose vs. Placebo (p = .05).", "It was 6.5 h, e.g. Longer.", "Was it?", "Yes."])
    #expect(sentences(in: "Scores fell (P < . 05). We gave vitamin D. Subjects slept (n = 4.) Then left.")
        == ["Scores fell (P < . 05).", "We gave vitamin D.", "Subjects slept (n = 4.)", "Then left."])
    #expect(sentences(in: "") == [])
}

@Test(arguments: [
    ("Forty-six older adults were randomized to magnesium or placebo.", 46),
    ("A total of 720 participants were enrolled.", 720),
    ("Healthy volunteers (n = 46) were randomly assigned to two groups.", 46),
    ("We randomized 25,871 healthy US men and women.", 25_871),
    ("One hundred and twenty patients were recruited.", 120),
    ("Of 300 patients screened, 84 patients were randomized.", 84),
    ("In this double-blind trial, 31 healthy, sedentary men aged 18 to 30 years received zinc.", 31),
    ("46 patients were randomized to magnesium (n = 23) or placebo (n = 23).", 46),
    ("In total, 32 women and 8 men who received magnesium were included.", 40),
    ("The trial was performed with 100 adults with poor sleep.", 100),
    ("A total of 610 patients underwent initial screening, and 100 patients participated in the trial.", 100),
    ("Overall, 1 200 participants took part.", 1200),
])
func countsParticipants(sentence: String, count: Int) {
    #expect(participants(in: [sentence]) == count)
}

@Test(arguments: [
    "Of those enrolled, 45% patients were women.",
    "Participants aged 65 adults or over were recruited.",
    "Patients were randomized to 500 mg magnesium or placebo for 8 weeks.",
    "The trial was conducted in 2019 in adults.",
    "Patients were randomized to magnesium (n = 23) or placebo (n = 23).",
    "Twelve patients withdrew from the study.",
    "There were 23 patients in the placebo group of the study.",
    "Adults aged 18-65 years were randomized.",
    "Patients were randomized into three groups (n=40 each).",
    "In this study, 16 magnesium and 17 placebo subjects were included.",
    "Insomnia affects 1000 people.",
])
func doesNotGuessParticipants(sentence: String) {
    #expect(participants(in: [sentence]) == nil)
}

@Test func numbersInWords() {
    #expect(printedNumber( "one hundred and twenty-three") == 123)
    #expect(printedNumber( "two thousand five hundred") == 2500)
    #expect(printedNumber( "twenty thirty") == nil)
}

private func article(_ id: String, _ title: String = "Magnesium for insomnia: a randomized trial",
                     types: [String] = ["Randomized Controlled Trial"],
                     _ text: String = "Forty-six adults were randomized.", animals: Bool = false) -> TrialArticle {
    TrialArticle(pmid: id, title: title, publicationTypes: types, sections: [.init(label: "METHODS", text: text)], isOnlyAnimals: animals)
}

@Test func keepsOnlyTrialsOnTopic() {
    func isKept(_ article: TrialArticle) -> Bool { TrialFinder.trial(article, on: magnesiumSleep) != nil }
    #expect(isKept(article("1")))
    #expect(isKept(article("1", "Magnesium in older adults", types: ["Journal Article"], "A placebo study of sleep.")))
    #expect(!isKept(article("1", "Zinc for insomnia", "Magnesium was also given.")))
    #expect(!isKept(article("1", "Magnesium and bone")))
    #expect(!isKept(article("1", "Magnesium for sleep: a systematic review")))
    #expect(!isKept(article("1", "Magnesium for sleep: study protocol")))
    #expect(!isKept(article("1", types: ["Randomized Controlled Trial", "Retracted Publication"])))
    #expect(!isKept(article("1", "Magnesium and sleep", types: ["Journal Article"], "We asked people about sleep.")))
    #expect(!isKept(article("1", animals: true)))
}

@Test func readsSectionsIntoSentences() throws {
    let article = TrialArticle(pmid: "1", title: "Magnesium and sleep", publicationTypes: ["Randomized Controlled Trial"], sections: [
        .init(label: "BACKGROUND", text: "In one study 900 patients were enrolled."),
        .init(text: "METHODS: Fifty adults were randomized. RESULTS: Sleep improved."),
    ])
    let trial = try #require(TrialFinder.trial(article, on: magnesiumSleep))
    #expect(trial.sentences == ["In one study 900 patients were enrolled.", "Fifty adults were randomized.", "Sleep improved."])
    #expect(trial.participants == 50)
}

private struct StubLibrary: TrialLibrary {
    var total = 2
    var referencesFail = false
    func pubMedIDs(_ query: String, limit: Int) async throws -> (ids: [String], total: Int) {
        query.contains("meta-analysis") ? (["90"], 1) : (["1", "2"], total)
    }
    func pubMedReferences(of pmids: [String]) async throws -> [String] {
        if referencesFail { throw PaperSourceError.unreadable }
        return ["2", "3", "3"]
    }
    func trialArticles(_ pmids: [String]) async throws -> [TrialArticle] { pmids.map { article($0) } }
}

@Test func addsWhatReviewsCite() async throws {
    let found = try await TrialFinder(library: StubLibrary()).find(magnesiumSleep)
    #expect(found.trials.map(\.id) == ["1", "2", "3"])
    #expect(!found.isPartial)
}

@Test func saysWhenSomethingIsMissing() async throws {
    #expect(try await TrialFinder(library: StubLibrary(total: 400)).find(magnesiumSleep).isPartial)
    let found = try await TrialFinder(library: StubLibrary(referencesFail: true)).find(magnesiumSleep)
    #expect(found.trials.count == 2 && found.isPartial)
}

/// Turns the first few requests away, as PubMed does when it is busy.
private actor BusyLibrary: TrialLibrary {
    private var refusals: Int
    init(refusals: Int) { self.refusals = refusals }

    func pubMedIDs(_ query: String, limit: Int) async throws -> (ids: [String], total: Int) {
        if refusals > 0 {
            refusals -= 1
            throw PaperSourceError.unreadable
        }
        return ([], 0)
    }
    func pubMedReferences(of pmids: [String]) async throws -> [String] { [] }
    func trialArticles(_ pmids: [String]) async throws -> [TrialArticle] { [] }
}

@Test func triesAgainWhenPubMedIsBusyButNeverCallsThatNothing() async throws {
    let topic = EvidenceTopic(treatment: "zinc", outcome: "colds", treatmentWords: ["zinc"], outcomeWords: ["cold"], higherIsBetter: false)
    var finder = TrialFinder(library: BusyLibrary(refusals: 2))
    finder.retryPause = .zero
    #expect(try await finder.find(topic).isPartial == false)
    finder = TrialFinder(library: BusyLibrary(refusals: 50))
    finder.retryPause = .zero
    await #expect(throws: (any Error).self) { try await finder.find(topic) }
}
