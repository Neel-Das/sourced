#if DEBUG
import EvidenceMap
import SwiftUI

/// Invented trials, arriving slowly, to see the page without a network or a
/// model. Launch with `-evidenceDemo YES`.
struct EvidenceDemo: View {
    static var isOn: Bool { UserDefaults.standard.bool(forKey: "evidenceDemo") }

    @StateObject private var model = EvidenceMapModel(
        topic: topic,
        find: { _ in
            try await Task.sleep(for: .milliseconds(800))
            return (samples.map(\.trial), true)
        },
        reader: Reader(),
        pin: { _, trial, _ in
            let sample = samples.first { $0.trial.id == trial.id }
            return (sample?.pValue, trial.sentences.last)
        })

    var body: some View {
        EvidenceMapView(model: model, headline: "Magnesium and sleep.",
                        detail: "Sample data. These trials are made up.")
    }

    static let topic = EvidenceTopic(treatment: "magnesium", outcome: "sleep", treatmentWords: ["magnesium"],
                                     outcomeWords: ["sleep"], higherIsBetter: true)

    private struct Reader: TrialReader {
        func read(_ trial: Trial, topic: EvidenceTopic) async throws -> TrialReading {
            try await Task.sleep(for: .milliseconds(80))
            return samples.first { $0.trial.id == trial.id }?.reading ?? TrialReading(result: .notReported, confidence: 1)
        }
    }

    struct Sample: Sendable {
        let trial: Trial
        let reading: TrialReading
        let pValue: PValue?
    }

    static let samples: [Sample] = rows.enumerated().map { index, row in
        let (who, people, year, result, pValue) = row
        let printed = pValue.map { " (\($0.words))" } ?? ""
        let quote: String? = switch result {
        case .raised: "Sleep quality improved more with magnesium than with placebo\(printed)."
        case .lowered: "Total sleep time was shorter with magnesium than with placebo\(printed)."
        case .noDifference: "Sleep quality did not differ significantly between groups\(printed)."
        case .unclear: "Sleep scores changed in some subgroups but not in others\(printed)."
        case .notReported: nil
        }
        let journal = ["Journal of Made-Up Sleep", "Imaginary Nutrition", "Pretend Medicine Letters"][index % 3]
        return Sample(
            trial: Trial(id: "sample-\(index + 1)", title: "Invented trial \(index + 1): magnesium in \(who)",
                         journal: journal, year: year, sentences: quote.map { [$0] } ?? [], participants: people),
            // Unsure, so the model marks it unclear itself.
            reading: TrialReading(result: result == .unclear ? .raised : result,
                                  confidence: result == .unclear ? 0.6 : 0.96),
            pValue: pValue)
    }

    private static let rows: [(String, Int?, Int, TrialResult, PValue?)] = [
        ("older adults with insomnia", 46, 2012, .raised, PValue(.equal, 0.002)),
        ("night-shift nurses", 88, 2019, .raised, PValue(.below, 0.05)),
        ("adults with restless legs", 75, 2022, .noDifference, PValue(.equal, 0.41)),
        ("women after menopause", 120, 2020, .raised, PValue(.equal, 0.03)),
        ("long-distance lorry drivers", 64, 2017, .noDifference, nil),
        ("people with type 2 diabetes", 210, 2021, .raised, PValue(.below, 0.001)),
        ("university students before exams", 52, 2018, .noDifference, PValue(.equal, 0.27)),
        ("adults with mild anxiety", 264, 2017, .raised, PValue(.equal, 0.012)),
        ("pregnant women with leg cramps", 86, 2015, .notReported, nil),
        ("retired footballers", 31, 2023, .noDifference, PValue(.above, 0.05)),
        ("people with high blood pressure", 480, 2016, .noDifference, PValue(.equal, 0.62)),
        ("adults recovering from heart surgery", 302, 2014, .unclear, PValue(.equal, 0.048)),
        ("teenagers with migraine", 97, 2013, .notReported, nil),
        ("adults over 70 in care homes", 43, 2011, .raised, PValue(.equal, 0.0004)),
        ("healthy office workers", 100, 2024, .noDifference, PValue(.equal, 0.08)),
        ("people with chronic fatigue", 58, 2010, .raised, nil),
        ("endurance cyclists", 24, 2019, .noDifference, PValue(.equal, 0.55)),
        ("people with depression", 126, 2017, .raised, PValue(.below, 0.01)),
        ("hospital patients over 60", 1_150, 2022, .noDifference, PValue(.equal, 0.33)),
        ("people who wake early", 80, 2024, .raised, PValue(.equal, 0.021)),
        ("adults with fibromyalgia", 60, 2013, .unclear, nil),
        ("people giving up caffeine", 39, 2021, .lowered, PValue(.equal, 0.04)),
        ("new parents", 72, 2020, .noDifference, nil),
        ("adults with low magnesium", 154, 2018, .raised, PValue(.equal, 0.0061)),
        ("people on water tablets", 190, 2009, .noDifference, PValue(.equal, 0.19)),
        ("military recruits", 340, 2016, .lowered, PValue(.below, 0.05)),
        ("adults with snoring", nil, 2015, .noDifference, PValue(.equal, 0.71)),
        ("people with kidney stones", 145, 2008, .notReported, nil),
        ("yoga teachers", 18, 2022, .raised, PValue(.equal, 0.045)),
        ("adults with jet lag", nil, 2019, .raised, PValue(.equal, 0.009)),
        ("women with period pain", 110, 2012, .raised, PValue(.below, 0.05)),
        ("adults with obesity", 620, 2023, .raised, PValue(.equal, 0.017)),
        ("people with Parkinson's disease", 55, 2014, .noDifference, PValue(.equal, 0.48)),
        ("call-centre staff", 91, 2021, .noDifference, PValue(.equal, 0.12)),
        ("adults who eat little fibre", nil, 2018, .raised, PValue(.below, 0.05)),
        ("people with tinnitus", 76, 2011, .unclear, PValue(.equal, 0.051)),
        ("swimmers in heavy training", 28, 2020, .noDifference, nil),
        ("adults with irritable bowels", 132, 2016, .noDifference, PValue(.above, 0.05)),
        ("people taking sleeping pills", 205, 2024, .lowered, PValue(.equal, 0.006)),
        ("adults in a cold-weather village", 2_400, 2023, .noDifference, PValue(.equal, 0.09)),
    ]
}
#endif
