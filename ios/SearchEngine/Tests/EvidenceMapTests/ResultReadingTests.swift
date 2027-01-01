import Testing
@testable import EvidenceMap

private func pin(_ result: TrialResult, _ sentences: String..., topic: EvidenceTopic = magnesiumSleep) -> (pValue: PValue?, quote: String?) {
    pinned(result, in: Trial(id: "1", title: "Magnesium and sleep", sentences: sentences), topic: topic)
}

@Test func readsAPValue() {
    let text = "Magnesium increased sleep time compared with placebo (P = .03; 95% CI 2 to 9)."
    let found = pin(.raised, "The aim of this trial was to test magnesium for sleep.", text)
    #expect(found.quote == text)
    #expect(found.pValue == PValue(.equal, 0.03))
}

@Test func readsNoDifference() {
    #expect(pin(.noDifference, "Sleep did not differ between groups (P = .06).").pValue == PValue(.equal, 0.06))
    #expect(pin(.noDifference, "Sleep time was 6.1 h with magnesium and 6.0 h with placebo (p > 0.05).").pValue == PValue(.above, 0.05))
    let wordsOnly = pin(.noDifference, "Sleep did not differ between groups (95% CI -2 to 3).")
    #expect(wordsOnly.quote != nil && wordsOnly.pValue == nil)
}

@Test func neverContradictsTheResult() {
    #expect(pin(.raised, "Sleep improved with magnesium versus placebo (P = .06).").quote == nil)
    #expect(pin(.raised, "Sleep did not differ between groups (p = 0.4).").quote == nil)
    #expect(pin(.noDifference, "Magnesium increased sleep time versus placebo (p = 0.01).").quote == nil)
    #expect(pin(.lowered, "Magnesium increased sleep time versus placebo (p = 0.01).").quote == nil)
    #expect(pin(.raised, "Magnesium changed sleep versus placebo, which was greater (p < 0.1).").pValue == nil)
}

@Test func separatesOutcomesInOneSentence() {
    let text = "Compared with placebo, magnesium improved sleep quality (p = 0.02) but not anxiety (p = 0.30), and cortisol fell (p < 0.001)."
    #expect(pin(.raised, text).pValue == PValue(.equal, 0.02))
    let anxiety = EvidenceTopic(treatment: "magnesium", outcome: "anxiety", treatmentWords: ["magnesium"], outcomeWords: ["anxiety"], higherIsBetter: false)
    #expect(pin(.noDifference, text, topic: anxiety).pValue == PValue(.equal, 0.30))
    #expect(pin(.raised, "Magnesium improved sleep and anxiety versus placebo (p = 0.02 and p = 0.04, respectively).").pValue == nil)
    #expect(pin(.raised, "Magnesium improved sleep and anxiety versus placebo (p = 0.02).").pValue == nil)
    #expect(pin(.raised, "Versus placebo, magnesium improved scores, with p = 0.02 for sleep and p = 0.3 for pain.").pValue == PValue(.equal, 0.02))
}

@Test func prefersAComparisonWithTheOtherGroup() {
    let before = "Sleep improved from baseline with magnesium (p < 0.001)."
    let between = "Magnesium improved sleep more than placebo (p = 0.04)."
    #expect(pin(.raised, before, between).quote == between)
    // The comparison found nothing, so the change since the start can't stand in for it.
    #expect(pin(.raised, before, "Sleep did not differ between magnesium and placebo (p = 0.5).").quote == nil)
    // Quoted when it is all there is, but its p-value isn't for a comparison.
    #expect(pin(.raised, before).quote == before)
    #expect(pin(.raised, before).pValue == nil)
}

@Test func leavesOutWhatIsNotAResult() {
    #expect(pin(.raised, "Previous studies showed magnesium increased sleep versus placebo (p = 0.01).").quote == nil)
    #expect(pin(.noDifference, "At baseline, sleep did not differ between groups (p = 0.8).").quote == nil)
    #expect(pin(.raised, "Melatonin increased sleep versus placebo (p = 0.01).").quote == nil)
    #expect(pin(.unclear, "Magnesium increased sleep versus placebo (p = 0.01).").quote == nil)
}

@Test func lowerScoresCanMeanBetterSleep() {
    let text = "Magnesium reduced insomnia severity versus placebo (p≤0.01)."
    #expect(pin(.raised, text).pValue == PValue(.below, 0.01))
    let two = "Magnesium reduced sleep onset latency and increased sleep time versus placebo (p = 0.01)."
    #expect(pin(.raised, two).quote == two)
    #expect(pin(.lowered, two).quote == nil)
}

@Test func leavesOutWordingSeenInRealAbstracts() {
    // Improved whichever they took.
    #expect(pin(.raised, "Sleep scores improved in both the magnesium and placebo groups (p = 0.03), with no difference between groups (p = 0.9).").quote == nil)
    #expect(pin(.raised, "PSQI scores improved (10.4 to 6.6, p < 0.0001) regardless of magnesium or placebo.").pValue == nil)
    #expect(pin(.noDifference, "Baseline sleep scores were not different between the two groups (p = .4).").quote == nil)
    // Only how the comparison group did.
    #expect(pin(.lowered, "Control patients showed an increase in insomnia (P<0.002).").quote == nil)
    // A change, but not which way.
    #expect(pin(.raised, "Magnesium had a significant effect on sleep versus placebo (p = 0.01).").quote == nil)
    // A hope, and a background line before the methods.
    #expect(pin(.raised, "Magnesium might improve sleep.").quote == nil)
    #expect(pin(.lowered, "Stress reduces sleep.", "Adults were randomized to magnesium.", "They took it daily.").quote == nil)
    #expect(pin(.raised, "There was no indication that magnesium improved sleep.").quote == nil)
    let difference = "Sleep improved more with magnesium than in those who did not take it (P for difference = .02)."
    #expect(pin(.raised, difference).pValue == PValue(.equal, 0.02))
    #expect(pin(.noDifference, difference).quote == nil)
}

@Test func aColdSoreIsNotACold() {
    #expect("zinc for a cold".has(matcher(["cold", "colds"])))
    #expect(!"zinc for cold sores".has(matcher(["cold", "colds"])))
}
