import Foundation
import Testing
@testable import EvidenceMap

private func summary(_ results: [(TrialResult, Int?)], higherIsBetter: Bool? = true, isPartial: Bool = false) -> EvidenceSummary {
    var topic = magnesiumSleep
    topic.higherIsBetter = higherIsBetter
    return EvidenceSummary(EvidenceMap(topic: topic, findings: results.enumerated().map { index, result in
        TrialFinding(trial: Trial(id: "\(index)", title: "", participants: result.1), reading: TrialReading(result: result.0, confidence: 0.9))
    }, isPartial: isPartial))
}

private let mixed: [(TrialResult, Int?)] = [
    (.raised, 40), (.raised, 30), (.raised, nil), (.lowered, 20), (.noDifference, 1720), (.noDifference, 50),
    (.unclear, 9000), (.notReported, nil),
]

@Test func countsResults() throws {
    let found = summary(mixed)
    #expect(found.counts == [.raised: 3, .lowered: 1, .noDifference: 2, .unclear: 1, .notReported: 1])
    #expect(found.read == 6 && found.unread == 2)
    #expect(found.better == 3 && found.worse == 1)
    #expect(found.largest.map(\.trial.participants) == [1720, 50, 40])
    #expect(abs(try #require(found.signTest) - 0.625) < 1e-9)
}

@Test func lessCanBeBetter() {
    #expect(summary(mixed, higherIsBetter: false).better == 1)
    #expect(summary(mixed, higherIsBetter: nil).better == nil)
    #expect(summary(mixed, higherIsBetter: nil).detail.contains("3 found an increase in sleep"))
}

@Test func writesWhatTrialsFound() {
    let found = summary(mixed, isPartial: true)
    #expect(found.headline == "6 trials compared sleep with and without magnesium")
    #expect(found.detail == "3 found an improvement in sleep, 1 found a worsening in sleep and 2 found no clear difference. "
        + "The largest, with 1,720 people, found no clear difference. "
        + "Of the three largest, 1 found an improvement in sleep and 2 found no clear difference. "
        + "No clear difference can also mean a trial was too small to tell. 2 more could not be read. "
        + "There may be more trials than were found here.")
}

@Test func saysWhenThereIsTooLittle() {
    let few = summary([(.raised, 10), (.raised, 20), (.unclear, nil)])
    #expect(few.headline == "Too little to summarize on magnesium and sleep")
    #expect(few.detail == "3 trials were found, and only 2 could be read.")
    #expect(summary([]).detail == "No trials were found.")
    #expect(summary([]).signTest == nil)
}

@Test func neverGivesAVerdict() {
    for result in TrialResult.allCases {
        let found = summary(Array(repeating: (result, 100), count: 8))
        #expect(!(found.headline + found.detail).lowercased().contains("work"))
        #expect(!found.detail.lowercased().contains("no effect"))
    }
}

@Test func signTestHoldsForLargeNumbers() throws {
    #expect(abs(try #require(EvidenceSummary.signTest(10, 0)) - 0.001953125) < 1e-9)
    #expect(EvidenceSummary.signTest(7, 7) == 1)
    #expect(try #require(EvidenceSummary.signTest(2000, 1900)).isFinite)
}
