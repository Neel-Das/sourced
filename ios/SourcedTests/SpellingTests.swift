import XCTest
@testable import Sourced

@MainActor
final class SpellingTests: XCTestCase {
    private let check = SpellingCheck(languages: ["en-US"])

    private func corrected(_ question: String) -> String? { check.correction(for: question)?.question }

    func testCorrectQuestionsAreLeftAlone() {
        let lists = SpellingSamples.correct + SpellingSamples.unseenCorrect + StarterQuestions.all
        XCTAssertGreaterThanOrEqual(lists.count, 150)
        for question in lists { XCTAssertNil(corrected(question), question) }
    }

    func testTyposAreCorrected() {
        XCTAssertGreaterThanOrEqual(SpellingSamples.typos.count, 80)
        for (typed, right) in SpellingSamples.typos { XCTAssertEqual(corrected(typed), right, typed) }
    }

    /// Missing a few is fine. Correcting to the wrong thing is not.
    func testUnseenTyposAreCorrectedOrLeftAlone() {
        var missed: [String] = []
        for (typed, right) in SpellingSamples.unseenTypos {
            guard let found = corrected(typed) else { missed.append(typed); continue }
            XCTAssertEqual(found, right, typed)
        }
        print("SPELLING missed \(missed.count) of \(SpellingSamples.unseenTypos.count): \(missed)")
        XCTAssertLessThanOrEqual(missed.count, 5)
    }

    func testOtherLanguagesAreMostlyLeftAlone() {
        let nagged = SpellingSamples.foreign.filter { corrected($0) != nil }
        print("SPELLING other languages: \(nagged)")
        XCTAssertLessThanOrEqual(nagged.count, 1)
    }

    func testCreatineAndCreatinineAreNeverSwapped() {
        for word in ["creatine", "creatinine", "Creatinine", "creatine creatinine"] { XCTAssertNil(corrected(word)) }
        // Half way between the two.
        for word in ["creatinne", "creatinie", "creatinin", "creatnine", "creatiine"] {
            let found = corrected(word)
            XCTAssert(found == nil || found == (word.filter { $0 == "n" }.count == 2 ? "creatinine" : "creatine"),
                      "\(word) became \(found ?? "")")
        }
    }

    func testNoListedDrugIsDoubted() {
        for drug in HealthWords.bundled.substances {
            XCTAssertNil(corrected(drug))
            // Only the grammar around a plural may change: "are statins safe".
            let found = corrected("is \(drug) safe")
            XCTAssert(found == nil || drug.hasSuffix("s") && found == "are \(drug) safe", found ?? "")
        }
    }

    func testDigitsCapitalsAndAddressesAreSkipped() {
        for text in ["bpc157x", "glp-1 protien1", "CREATIN", "is TESTOSTERON", "protien.com/123", "me@protien.com"] {
            XCTAssertNil(corrected(text), text)
        }
    }

    func testEverythingButTheTypoIsKept() {
        XCTAssertEqual(corrected("  Protien,  or (creatin)?  "), "  Protein,  or (creatine)?  ")
        let pieces = check.correction(for: "is protien good")?.pieces
        XCTAssertEqual(pieces, [.init(text: "is "), .init(text: "protein", isChanged: true), .init(text: " good")])
    }

    /// A phone set to Spanish knows what "ejercicio" is, and so should this.
    func testOtherLanguagesTheReaderUses() {
        let spanish = SpellingCheck(languages: ["es-MX", "en-US"])
        XCTAssertNil(spanish.correction(for: "ejercicio"))
        XCTAssertNil(spanish.correction(for: "proteina para musculo"))
        XCTAssertEqual(spanish.correction(for: "how much protien")?.question, "how much protein")
    }

    func testWithoutAnEnglishDictionaryItStaysQuiet() {
        let none = SpellingCheck(languages: ["fr-FR"], dictionaries: ["fr_FR"])
        XCTAssertNil(none.correction(for: "how much protien"))
    }

    func testLongQuestionsShowWhatChanged() throws {
        let long = "i have been lifting weights for about ten years now and i want to know whether taking protien before "
            + "bed every single night would actually help me to build more muscle or whether that is a myth"
        let excerpt = try XCTUnwrap(check.correction(for: long)).excerpt()
        XCTAssertLessThan(excerpt.map(\.text).joined().count, 80)
        XCTAssertEqual(excerpt.filter(\.isChanged).map(\.text), ["protein"])
        XCTAssertEqual(excerpt.map(\.text).joined(), "… whether taking protein before bed …")
    }

    func testItIsQuick() async {
        await SpellingCheck.warmUp()
        let clock = ContinuousClock()
        for (name, questions) in [("correct", SpellingSamples.correct), ("typos", SpellingSamples.typos.map(\.typed))] {
            let times = questions.map { question in
                clock.measure { _ = SpellingCheck.shared.correction(for: question) }
            }.sorted()
            print("SPELLING \(name): median \(times[times.count / 2]), 95% \(times[times.count * 95 / 100]), slowest \(times.last!)")
            XCTAssertLessThan(times[times.count / 2], .milliseconds(20))
        }
    }
}
