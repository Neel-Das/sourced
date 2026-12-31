import XCTest
@testable import Sourced

@MainActor
final class GrammarTests: XCTestCase {
    private let check = SpellingCheck(languages: ["en-US"])

    private func corrected(_ question: String) -> String? { check.correction(for: question)?.question }

    func testSlipsAreCorrected() {
        for (typed, right) in SpellingSamples.pairs("""
            side effects if argan oil > side effects of argan oil
            Side effects if Argan oil? > Side effects of Argan oil?
            side effects if creatine > side effects of creatine
            what are the benefits if magnesium > what are the benefits of magnesium
            health benefits if olive oil > health benefits of olive oil
            benefits fo zinc > benefits of zinc
            side effects off melatonin > side effects of melatonin
            side effects or melatonin > side effects of melatonin
            side efects if argan oil > side effects of argan oil
            what happens of i stop creatine > what happens if i stop creatine
            is creatine safe of you have kidney disease > is creatine safe if you have kidney disease
            magnesium fir sleep > magnesium for sleep
            is creatine better then protein > is creatine better than protein
            is more then 5 eggs a day bad > is more than 5 eggs a day bad
            can to much caffeine cause anxiety > can too much caffeine cause anxiety
            how to loose weight fast > how to lose weight fast
            is ibuprofen safe if your pregnant > is ibuprofen safe if you're pregnant
            side affects of creatine > side effects of creatine
            does creatine effect sleep > does creatine affect sleep
            dose creatine cause hair loss > does creatine cause hair loss
            do creatine cause hair loss > does creatine cause hair loss
            does eggs raise cholesterol > do eggs raise cholesterol
            does creatine causes hair loss > does creatine cause hair loss
            is eggs bad for you > are eggs bad for you
            are creatine safe > is creatine safe
            what is the side effects of zinc > what are the side effects of zinc
            benefits of of zinc > benefits of zinc
            should of taken creatine sooner > should have taken creatine sooner
            """) { XCTAssertEqual(corrected(typed), right, typed) }
    }

    func testRightGrammarIsLeftAlone() {
        for question in SpellingSamples.lines("""
            side effects of argan oil
            side effects argan oil
            side effects if i stop taking creatine
            side effects if taken with food
            side effects if you miss a dose
            side effects if pregnant
            side effects if the dose is too high
            side effects if stopped suddenly
            side effects if mixed with alcohol
            side effects if overdose
            side effects if breastfeeding
            does creatine cause side effects or hair loss
            benefits or risks of creatine
            side effects or benefits of zinc
            do creatine and protein work together
            do magnesium supplements help sleep
            does diabetes cause fatigue
            does caffeine effect last long
            what is the effect of creatine on sleep
            does creatine have an effect on sleep
            can i feel better then worse on antidepressants
            is it better then to wait
            how to fix loose skin after weight loss
            is fir needle oil safe
            what dose creatine should i take
            is creatine or protein better
            are creatine and caffeine safe together
            does vitamin a affect skin
            what is the best form of magnesium
            how many eggs is too many
            is too much protein bad
            """) { XCTAssertNil(corrected(question), "\(question) became \(corrected(question) ?? "")") }
    }

    /// Written after the rules were, and not used to tune them.
    func testUnseenRightGrammarIsLeftAlone() {
        for question in SpellingSamples.lines("""
            benefits if any of cold plunges
            risk if untreated high blood pressure
            symptoms if low iron
            causes of hair loss in women
            effects on or off creatine
            dose if kidney disease
            signs if dehydrated
            what happens if you stop ozempic
            can stress cause weight gain
            does sleep affect testosterone
            do statins cause muscle pain
            does fasting slow metabolism
            how does alcohol affect sleep
            what effect does coffee have on blood pressure
            does the placebo effect work
            can creatine effects be reversed
            does exercise effect size matter
            is it ok to take magnesium then melatonin
            eat more then sleep better
            should i take more or less
            is your heart rate too high
            what to do if your blood pressure is low
            does protein help build muscle
            do coffee and tea dehydrate you
            does smoking weed cause anxiety
            are fish and eggs healthy
            is fish oil good for you
            are fish oil supplements safe
            how much sleep do teenagers need
            does zinc increase testosterone
            risks of or alternatives to statins
            what is the benefit of sauna
            symptoms off medication
            amount if vegan
            side effects if kidney disease
            benefits if vegetarian
            risks if asthma
            effects if high blood pressure
            does anything work better then stop working
            is it better to stretch first then run
            is it safer then
            effects off caffeine withdrawal
            does caffeine increase heart rate
            do vitamin increases help
            can magnesium help you sleep
            is sugar bad or good
            what causes hair loss
            why does alcohol cause headaches
            how do antidepressants work
            will creatine make me gain weight
            """) { XCTAssertNil(corrected(question), "\(question) became \(corrected(question) ?? "")") }
    }

    func testTheChangedWordStandsOut() {
        XCTAssertEqual(check.correction(for: "side effects if argan oil")?.pieces,
                       [.init(text: "side effects "), .init(text: "of", isChanged: true), .init(text: " argan oil")])
    }
}
