#if DEBUG
import Foundation
import PaperSources

/// Made-up papers for UI tests, the same every time and never from PubMed.
/// `-SOURCED_LATEST` picks how it behaves: papers, offline, failed or slow.
/// Anything using the mock server gets papers. A release build has no such code.
struct LatestStub: LatestSource {
    enum Mode: String { case papers, offline, failed, slow }
    let mode: Mode

    static var asked: LatestStub? {
        let defaults = UserDefaults.standard
        if let mode = defaults.string(forKey: "SOURCED_LATEST").flatMap(Mode.init) { return LatestStub(mode: mode) }
        return defaults.bool(forKey: "SOURCED_SERVER_SEARCH") ? LatestStub(mode: .papers) : nil
    }

    private struct Sample {
        let topic: LatestTopic
        let title: String
        let journal: String
        let type: StudyType
        var isPreprint = false
        var isFree = false
    }

    private static let samples = [
        Sample(topic: .lifting, title: "Sample: weekly resistance training sets and strength in trained adults",
               journal: "Sample Journal of Strength", type: .rct),
        Sample(topic: .sleep, title: "Sample: evening light and insomnia in shift workers",
               journal: "Sample Sleep Reports", type: .cohort, isPreprint: true, isFree: true),
        Sample(topic: .nutrition, title: "Sample: Mediterranean diet and long-term health",
               journal: "Sample Nutrition Reviews : official journal of samples", type: .systematicReview, isFree: true),
        Sample(topic: .supplements, title: "Sample: creatine supplementation in older adults",
               journal: "Sample Supplement Science", type: .metaAnalysis),
        Sample(topic: .heart, title: "Sample: daily walking and blood pressure",
               journal: "Sample Heart Journal", type: .crossSectional),
        Sample(topic: .weightLoss, title: "Sample: weight loss maintenance after two years",
               journal: "Sample Obesity Letters", type: .cohort),
        Sample(topic: .mentalHealth, title: "Sample: exercise and depressive symptoms in students",
               journal: "Sample Psychology", type: .unknown),
    ]

    private static let all: [LatestItem] = (0..<63).map { number in
        let sample = samples[number % samples.count]
        let paper = Paper(id: "pmid:sample\(number)", title: sample.title + (number < samples.count ? "." : ", part \(number / samples.count + 1)."),
                          authors: ["Sam Sample", "Alex Example"], journal: sample.journal, year: 2026,
                          doi: "10.0000/sample.\(number)", url: "https://pubmed.ncbi.nlm.nih.gov/",
                          abstract: "A sample abstract for testing the app.", studyType: sample.type,
                          isPreprint: sample.isPreprint, openAccess: sample.isFree,
                          openAccessURL: sample.isFree ? "https://pmc.ncbi.nlm.nih.gov/" : nil,
                          rankingExplanations: ["New papers aren't ranked. They are listed by the day PubMed added them."])
        return LatestItem(paper: paper, added: .now.addingTimeInterval(Double(-number / 3) * 86_400))
    }

    func find(_ query: LatestQuery) async throws -> [String] {
        switch mode {
        case .papers: break
        case .slow: try await Task.sleep(for: .seconds(60))
        case .offline: throw URLError(.notConnectedToInternet)
        case .failed: throw PaperSourceError.status(500)
        }
        return Self.all.enumerated().filter { number, item in
            let title = item.paper.title.lowercased()
            return (query.topic == .all || Self.samples[number % Self.samples.count].topic == query.topic)
                && query.concepts.allSatisfy { $0.contains(where: title.contains) }
        }.map(\.element.id)
    }

    func papers(_ ids: [String]) async throws -> [LatestItem] {
        Self.all.filter { ids.contains($0.id) }
    }
}
#endif
