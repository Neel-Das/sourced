import Foundation
import SearchModels
import Testing
@testable import PaperWriting

private func paper(_ abstract: String, title: String = "A trial") -> PaperRecord {
    let json: [String: Any] = ["id": "1", "title": title, "abstract": abstract, "authors": ["A"], "url": "", "score": 0,
                               "study_type": "rct", "is_preprint": false, "open_access": false,
                               "score_components": [String: Double](), "ranking_explanations": [String]()]
    return try! JSONDecoder().decode(PaperRecord.self, from: JSONSerialization.data(withJSONObject: json))
}

@Test func labelsListsAndLoopsAreRemoved() {
    #expect(sentences(in: "The main result: magnesium vs. Placebo helped (p = 0.04). Sleep was") == ["Magnesium vs. Placebo helped (p = 0.04)."])
    #expect(sentences(in: "Here's what the study found:\n\n* **Stiffness**: No change.\n* Same.") == ["Stiffness: No change.", "Same."])
    #expect(sentences(in: "One. One. One. Two.") == ["One.", "Two."])
}

@Test func oneBadSentenceSinksAVerdict() {
    let trial = paper("Twenty-six men took part. Muscle gain tended to be greater with breakfast (P = 0.06).")
    #expect(checkedShortVerdict("Breakfast was better. This was significant (p = 0.06).", paper: trial) == nil)
    #expect(checkedShortVerdict("There was a trend toward more muscle.", paper: trial) == nil)
    #expect(checkedShortVerdict("There was a trend toward more muscle, but it was not significant (p = 0.06).", paper: trial) != nil)
    let first = "Breakfast led to greater muscle growth, p-value 0.06."
    #expect(checkedShortVerdict(first, paper: trial) == nil)
    #expect(checkedShortVerdict("Breakfast led to greater muscle growth.", paper: trial, firstTry: first) == nil, "worse without its p-value")
    #expect(checkedShortDesign("26 men took part. They were 1,115 in all. They ate breakfast.", paper: trial) == "26 men took part. They ate breakfast.")
}

/// All of these were written by the phone's model about papers that say otherwise.
@Test func madeUpFiguresAreCaught() {
    let review = paper("Creatine was generally well tolerated, with no consistent safety signals in renal function.")
    #expect(!isSupported("Creatine did not significantly affect kidney function (p=0.12).", by: review))
    #expect(!isSupported("Creatine did not significantly affect kidney function.", by: review), "no test was reported")
    #expect(isSupported("Creatine was well tolerated, with no signs of kidney harm.", by: review))

    let meta = paper("A total of 65 studies were included. Systolic BP fell (ES = -0.56, p < 0.05).")
    #expect(!isSupported("Sixty-five participants were studied; exercise significantly lowered systolic BP.", by: meta))
    #expect(!isSupported("In 65 healthy adults, exercise significantly lowered systolic BP.", by: meta))
    #expect(isSupported("Across 65 studies, exercise significantly lowered systolic BP (p < 0.05).", by: meta))
}

@Test func theSameFigureWrittenAnotherWayIsFine() {
    let trial = paper("Sixty adults took 1,500 mg for eight weeks. HAM-A fell (P = .040), a difference of \u{2212}1\u{B7}20.")
    #expect(isSupported("In 60 adults, 1500 mg a day for 8 weeks significantly lowered anxiety (p = 0.04), by 1.2 points.", by: trial))
    #expect(!isSupported("In 60 adults, anxiety significantly fell (p = 0.4).", by: trial))
}

@Test func aWrongReadingOfThePValueIsCaught() {
    let trial = paper("Depression did not differ between groups (P = 0.27) after 12 weeks.")
    #expect(!isSupported("Fish oil significantly lowered depression (P = 0.27).", by: trial))
    #expect(isSupported("Fish oil made no significant difference to depression (P = 0.27).", by: trial))
}

@Test func nothingToReadMeansNothingIsAsked() {
    #expect(shortVerdictPrompt(for: paper(" ")) == nil)
    #expect(shortDesignPrompt(for: paper("Adults."))?.user.contains("Adults.") == true)
}

@Test func aNullResultHasToBeInThePaper() {
    let trial = paper("""
        One hundred ninety one volunteers took part. UC-II significantly reduced WOMAC compared to placebo (p = 0.002) and \
        glucosamine (p = 0.04). Safety outcomes did not differ among the groups.
        """)
    #expect(!isSupported("There was no significant difference between UC-II and glucosamine.", by: trial))
    #expect(isSupported("There was no significant difference in safety.", by: trial))
    #expect(!isSupported("Ninety-one volunteers took part.", by: trial))
    #expect(isSupported("191 volunteers took part.", by: trial))
}
