import XCTest
@testable import Sourced

/// What the phone does with a correction the AI proposes.
@MainActor
final class ProofreaderTests: XCTestCase {
    private func offered(_ typed: String, _ proposed: String) -> String? {
        SpellingCorrection(of: typed, to: proposed)?.question
    }

    func testCorrectionsAreOffered() {
        for (typed, right) in SpellingSamples.pairs("""
            foes magnesium help sleep > does magnesium help with sleep
            side effects if argan oil > side effects of argan oil
            dies coffee raise blood pressure > does coffee raise blood pressure
            how many protein should i eat > how much protein should i eat
            do vitamin d helps depression > does vitamin d help with depression
            can stress cause hair lose > can stress cause hair loss
            is creatine bad four kidneys > is creatine bad for kidneys
            dose finasteride effect libido > does finasteride affect libido
            does ashwaganda lower cortisole > does ashwagandha lower cortisol
            does walking helps lose wait > does walking help lose weight
            exercise good for hart health > exercise good for heart health
            is ti safe to take melatonin every night > is it safe to take melatonin every night
            symptoms of irom deficiency > symptoms of iron deficiency
            can you over dose on vitamin d > can you overdose on vitamin d
            why do i feel tried all the time > why do i feel tired all the time
            does fish oil helps with inflamation > does fish oil help with inflammation
            is red meet bad for you > is red meat bad for you
            benefits of of zinc > benefits of zinc
            is it safe to nto sleep > is it safe to not sleep
            what vitamins helps with energy > what vitamins help with energy
            """) { XCTAssertEqual(offered(typed, right), right, typed) }
    }

    func testAnotherQuestionIsNeverOffered() {
        for (typed, wrong) in SpellingSamples.pairs("""
            finasteride side effects > dutasteride side effects
            is finastride safe > is dutasteride safe
            does creatine raise creatinine > does creatine raise creatine
            creatinine and sleep > creatine and sleep
            prednisone dose > prednisolone dose
            is hypertension dangerous > is hypotension dangerous
            is 500 mg safe > is 5000 mg safe
            is zinc safe > is zinc not safe
            is it safe without food > is it safe with food
            does zinc help acne > does zinc help eczema
            can zinc help > can zinc and magnesium help
            foes zinc work > yes zinc has been shown to work well
            """) { XCTAssertNil(offered(typed, wrong), "\(typed) became \(wrong)") }
    }

    func testCapitalsAccentsAndQuestionMarksAreLeftAsTyped() {
        XCTAssertNil(offered("does vitamin d help", "Does vitamin D help?"))
        XCTAssertNil(offered("que comer antes de entrenar", "qué comer antes de entrenar"))
        XCTAssertNil(offered("whats a normal bmi", "what's a normal BMI"))
        XCTAssertNil(offered("x ray safety", "X-ray safety"))
        XCTAssertEqual(offered("what happen if i stop", "What happens if I stop?"), "what happens if i stop")
        XCTAssertEqual(offered("Foes Vitamin D help?", "does vitamin d help"), "Does Vitamin D help?")
    }

    func testOnlyWhatChangedStandsOut() {
        XCTAssertEqual(SpellingCorrection(of: "foes magnesium help sleep", to: "does magnesium help with sleep")?.pieces, [
            .init(text: "does", isChanged: true), .init(text: " magnesium help "),
            .init(text: "with", isChanged: true), .init(text: " sleep"),
        ])
        XCTAssertEqual(SpellingCorrection(of: "benefits of of zinc", to: "benefits of zinc")?.pieces, [
            .init(text: "benefits "), .init(text: "of", isChanged: true), .init(text: " zinc"),
        ])
    }

    func testOddAnswersAreIgnored() {
        for odd in ["", " ", "?", "magnesium"] { XCTAssertNil(offered("foes magnesium help sleep", odd)) }
    }
}
